"""数量原子增减（P0-2）与消耗统计时区口径（N1）。"""
from datetime import datetime, timedelta, timezone

from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)
client.__enter__()


def _setup():
    r = client.post("/api/auth/register", json={"username": "admin", "password": "pass-123456"})
    if r.status_code != 201:
        r = client.post("/api/auth/login", data={"username": "admin", "password": "pass-123456"})
    h = {"Authorization": f"Bearer {r.json()['access_token']}"}
    house = client.post("/api/houses", json={"name": "家"}, headers=h).json()
    room = client.post(
        "/api/spaces", json={"house_id": house["id"], "name": "厨房", "type": "room"}, headers=h
    ).json()
    return h, house, room


def _new_item(h, house, room, qty=5):
    return client.post(
        "/api/items",
        json={"house_id": house["id"], "space_id": room["id"], "name": "洗衣液", "quantity": qty},
        headers=h,
    ).json()


def test_delta_chain_no_lost_update():
    """连续增减总和精确：SQL 行级原子下每次 delta 都落在最新值上。"""
    h, house, room = _setup()
    item = _new_item(h, house, room, qty=0)
    deltas = [+3, +5, -2, +1, -4]
    expected = 0
    for d in deltas:
        expected += d
        r = client.post(f"/api/items/{item['id']}/quantity", json={"delta": d}, headers=h)
        assert r.status_code == 200
        assert r.json()["quantity"] == expected, f"delta={d} 后应= {expected}"
    # 流水链连续（新→旧）：before[i] == after[i+1]
    logs = client.get(f"/api/items/{item['id']}/quantity-logs", headers=h).json()
    assert len(logs) == len(deltas)
    for i in range(len(logs) - 1):
        assert logs[i]["before"] == logs[i + 1]["after"]


def test_zero_boundary_goes_to_trash():
    """delta<0 且 quantity+delta 恰好 = 0：进清零分支（>0 条件不满足）。"""
    h, house, room = _setup()
    item = _new_item(h, house, room, qty=5)
    r = client.post(f"/api/items/{item['id']}/quantity", json={"delta": -5}, headers=h)
    assert r.json()["quantity"] == 1
    spaces = client.get(f"/api/spaces?house_id={house['id']}", headers=h).json()
    trash = next(s for s in spaces if s["type"] == "trash")
    assert r.json()["space_id"] == trash["id"]
    # 流水记录清零语义：before=5, after=1
    logs = client.get(f"/api/items/{item['id']}/quantity-logs", headers=h).json()
    assert logs[0]["before"] == 5 and logs[0]["after"] == 1


def test_consumption_respects_tz_offset():
    """同一流水记录，tz=0 按 UTC 日分组，tz=480（东八区）按北京日分组。"""
    h, house, room = _setup()
    item = _new_item(h, house, room)
    # 通过 API 造一条消耗流水（created_at = 服务端 UTC now）
    client.post(f"/api/items/{item['id']}/quantity", json={"delta": -2}, headers=h)

    now_utc = datetime.now(timezone.utc).replace(tzinfo=None)
    day_utc = now_utc.date().isoformat()
    day_bj = (now_utc + timedelta(minutes=480)).date().isoformat()

    cons0 = client.get(
        f"/api/stats/consumption?house_id={house['id']}&days=7&tz_offset_minutes=0", headers=h
    ).json()
    cons480 = client.get(
        f"/api/stats/consumption?house_id={house['id']}&days=7&tz_offset_minutes=480", headers=h
    ).json()

    day0 = [d for d in cons0 if d["date"] == day_utc]
    day480 = [d for d in cons480 if d["date"] == day_bj]
    assert day0 and day0[0]["consumed"] == 2, f"UTC 口径 {day_utc} 应有消耗 2"
    assert day480 and day480[0]["consumed"] == 2, f"东八区口径 {day_bj} 应有消耗 2"

    # 两组口径都各只命中一天，其余日全 0
    assert sum(d["consumed"] for d in cons0) == 2
    assert sum(d["consumed"] for d in cons480) == 2
