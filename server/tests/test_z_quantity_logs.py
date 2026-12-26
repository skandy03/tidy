"""数量流水：记账正确性、清零进垃圾桶语义、消耗聚合口径、物理删除清理。"""
from datetime import datetime, timedelta, timezone

from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)
client.__enter__()

# 消耗聚合按东八区口径校验（CI 以 TZ=Asia/Shanghai 运行）。created_at 存 UTC，
# 若不显式传 tz_offset_minutes，API 默认按 UTC 日界折算，而 date.today() 是进程本地
# 日界 —— 跨 UTC 16:00–24:00（东八区次日 00:00–08:00）时段两者差一天，
# 会撞出「找不到今天的消耗」的假失败。统一用 UTC+8 显式计算，测试不依赖进程时区。
TZ_OFFSET = 480  # 东八区


def _today_client() -> str:
    return (datetime.now(timezone.utc) + timedelta(minutes=TZ_OFFSET)).date().isoformat()


def _setup():
    """注册或登录拿 token（test_smoke 可能已注册过 admin）。"""
    r = client.post("/api/auth/register", json={"username": "admin", "password": "pass-123456"})
    if r.status_code != 201:
        # login 是 OAuth2 表单（form data）
        r = client.post(
            "/api/auth/login",
            data={"username": "admin", "password": "pass-123456"},
        )
        assert r.status_code == 200, r.text
    tok = r.json()["access_token"]
    h = {"Authorization": f"Bearer {tok}"}
    house = client.post("/api/houses", json={"name": "家"}, headers=h).json()
    room = client.post(
        "/api/spaces", json={"house_id": house["id"], "name": "厨房", "type": "room"}, headers=h
    ).json()
    item = client.post(
        "/api/items",
        json={"house_id": house["id"], "space_id": room["id"], "name": "洗衣液", "quantity": 5},
        headers=h,
    ).json()
    return h, house, room, item


def test_quantity_logs_and_consumption():
    h, house, room, item = _setup()

    # delta=0 拒绝
    assert client.post(f"/api/items/{item['id']}/quantity", json={"delta": 0}, headers=h).status_code == 400

    r1 = client.post(f"/api/items/{item['id']}/quantity", json={"delta": -2, "source": "manual"}, headers=h)
    assert r1.status_code == 200 and r1.json()["quantity"] == 3
    r2 = client.post(f"/api/items/{item['id']}/quantity", json={"delta": 1, "source": "barcode"}, headers=h)
    assert r2.json()["quantity"] == 4
    # 未知 source 落回 manual
    r3 = client.post(f"/api/items/{item['id']}/quantity", json={"delta": 1, "source": "hack"}, headers=h)
    assert r3.json()["quantity"] == 5

    logs = client.get(f"/api/items/{item['id']}/quantity-logs", headers=h).json()
    assert len(logs) == 3
    # 新→旧
    assert logs[0]["delta"] == 1 and logs[0]["before"] == 4 and logs[0]["after"] == 5
    assert logs[0]["source"] == "manual"  # hack -> manual
    assert logs[1]["delta"] == 1 and logs[1]["before"] == 3 and logs[1]["after"] == 4
    assert logs[1]["source"] == "barcode"
    assert logs[2]["delta"] == -2 and logs[2]["before"] == 5 and logs[2]["after"] == 3

    # 分页
    paged = client.get(
        f"/api/items/{item['id']}/quantity-logs?limit=1&offset=1", headers=h
    ).json()
    assert len(paged) == 1 and paged[0]["delta"] == 1 and paged[0]["before"] == 3

    # 消耗聚合：今天只消耗了 2（只有 r1 是负 delta）
    cons = client.get(
        f"/api/stats/consumption?house_id={house['id']}&days=30&tz_offset_minutes={TZ_OFFSET}",
        headers=h,
    ).json()
    assert len(cons) == 30
    today = _today_client()
    day = [d for d in cons if d["date"] == today]
    assert len(day) == 1
    assert day[0]["consumed"] == 2 and day[0]["changes"] == 1
    # 其他天都是 0
    zeros = [d for d in cons if d["date"] != today]
    assert all(d["consumed"] == 0 and d["changes"] == 0 for d in zeros)

    # import 来源不产生消耗（delta>0 本来就不算），口径不受 source 影响
    client.post(f"/api/items/{item['id']}/quantity", json={"delta": 10, "source": "import"}, headers=h)
    cons2 = client.get(
        f"/api/stats/consumption?house_id={house['id']}&days=30&tz_offset_minutes={TZ_OFFSET}",
        headers=h,
    ).json()
    day2 = [d for d in cons2 if d["date"] == today][0]
    assert day2["consumed"] == 2 and day2["changes"] == 1


def test_zero_out_moves_to_trash_and_logs():
    h, house, room, item = _setup()
    r = client.post(f"/api/items/{item['id']}/quantity", json={"delta": -99}, headers=h)
    assert r.json()["quantity"] == 1
    spaces = client.get(f"/api/spaces?house_id={house['id']}", headers=h).json()
    trash = next(s for s in spaces if s["type"] == "trash")
    assert r.json()["space_id"] == trash["id"]

    logs = client.get(f"/api/items/{item['id']}/quantity-logs", headers=h).json()
    assert len(logs) == 1
    # v1.13.8 第 9 项 9.2：超额消耗按实际变化量记账，5→1 记 -4（不再记 -99）
    assert logs[0]["delta"] == -4 and logs[0]["before"] == 5 and logs[0]["after"] == 1


def test_permanent_delete_cleans_logs():
    h, house, room, item = _setup()
    client.post(f"/api/items/{item['id']}/quantity", json={"delta": -1}, headers=h)
    assert len(client.get(f"/api/items/{item['id']}/quantity-logs", headers=h).json()) == 1

    r = client.delete(f"/api/items/{item['id']}?permanent=true", headers=h)
    assert r.status_code == 204
    # 物品没了，流水也没了（无孤儿）
    assert client.get(f"/api/items/{item['id']}/quantity-logs", headers=h).status_code == 404
