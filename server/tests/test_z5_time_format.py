"""v1.10.0 时间规范化 C2：API 时间点输出 ISO 8601 UTC Z。

覆盖：
- 时间点字段（created_at/updated_at）输出带 Z；
- 日历日期字段（purchase_date 等）不参与时区换算，原样返回；
- CAS：expected_updated_at 的三种输入口径（naive / Z / +08:00）均正确换算后与
  库内 naive UTC 比对——v1.11.7 修复「一律剥时区」导致 +08:00 假 409 的缺陷；
- 回归：把 UTC 时刻误标 +08:00（旧代码靠剥时区假通过）现在必须 409。

注意：文件名以 test_z 开头，确保在 test_smoke 之后执行——
smoke 负责注册首用户，其他测试文件均复用 login。
"""
import uuid
from datetime import timedelta
from urllib.parse import quote

from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)
client.__enter__()

_uniq = uuid.uuid4().hex[:8]


def _headers() -> dict:
    # smoke 先注册首用户；这里 register 会 403，fallback 到 login（与既有 test_z* 一致）
    r = client.post("/api/auth/register", json={"username": "admin", "password": "pass-123456"})
    if r.status_code != 201:
        r = client.post("/api/auth/login", data={"username": "admin", "password": "pass-123456"})
    assert r.status_code in (200, 201), r.text
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


def _iso_z(s: str) -> bool:
    return isinstance(s, str) and s.endswith("Z") and "T" in s


def _make_item(h: dict, item_name: str, house_name: str) -> tuple:
    house = client.post("/api/houses", json={"name": f"{house_name}_{_uniq}"}, headers=h).json()
    room = client.post(
        "/api/spaces",
        json={"house_id": house["id"], "name": "书房", "type": "room"},
        headers=h,
    ).json()
    item = client.post(
        "/api/items",
        json={"house_id": house["id"], "space_id": room["id"], "name": item_name, "quantity": 2},
        headers=h,
    ).json()
    return house, room, item


def _stored_updated_at(item_id: str):
    from app.database import SessionLocal
    from app import models
    with SessionLocal() as db:
        return db.get(models.Item, item_id).updated_at


def _put_with_expected(h: dict, item: dict, house: dict, room: dict, expected: str, name: str):
    return client.put(
        f"/api/items/{item['id']}?expected_updated_at={quote(expected, safe='')}",
        json={"house_id": house["id"], "space_id": room["id"], "name": name, "quantity": 2},
        headers=h,
    )


def test_house_timestamps_are_iso_z():
    h = _headers()
    house = client.post("/api/houses", json={"name": f"时间格式_{_uniq}"}, headers=h).json()
    assert _iso_z(house["created_at"]), house["created_at"]
    assert _iso_z(house["updated_at"]), house["updated_at"]

    spaces = client.get(f"/api/spaces?house_id={house['id']}", headers=h).json()
    for sp in spaces:
        assert _iso_z(sp["created_at"])
        assert _iso_z(sp["updated_at"])


def test_item_instant_z_but_calendar_date_unchanged():
    h = _headers()
    house = client.post("/api/houses", json={"name": f"日历日期_{_uniq}"}, headers=h).json()
    room = client.post(
        "/api/spaces",
        json={"house_id": house["id"], "name": "客厅", "type": "room"},
        headers=h,
    ).json()
    item = client.post(
        "/api/items",
        json={
            "house_id": house["id"],
            "space_id": room["id"],
            "name": "牛奶",
            "quantity": 1,
            "purchase_date": "2026-12-16T00:00:00",
        },
        headers=h,
    ).json()

    assert _iso_z(item["created_at"]), item["created_at"]
    assert _iso_z(item["updated_at"]), item["updated_at"]
    # 日历日期：客户端传什么就回什么，不补 Z、不做时区换算
    assert "Z" not in item["purchase_date"], item["purchase_date"]
    assert item["purchase_date"].startswith("2026-12-16")


def test_cas_with_z_expected_updated_at():
    h = _headers()
    house = client.post("/api/houses", json={"name": f"CAS_Z_{_uniq}"}, headers=h).json()
    room = client.post(
        "/api/spaces",
        json={"house_id": house["id"], "name": "书房", "type": "room"},
        headers=h,
    ).json()
    item = client.post(
        "/api/items",
        json={"house_id": house["id"], "space_id": room["id"], "name": "笔记本", "quantity": 2},
        headers=h,
    ).json()

    fresh = client.get(f"/api/items/{item['id']}", headers=h).json()
    assert _iso_z(fresh["updated_at"])
    r = client.put(
        f"/api/items/{item['id']}?expected_updated_at={fresh['updated_at']}",
        json={"house_id": house["id"], "space_id": room["id"], "name": "笔记本改", "quantity": 2},
        headers=h,
    )
    assert r.status_code == 200, r.text


def test_cas_with_naive_expected_updated_at():
    """口径一：无时区（naive）输入按 UTC 解释，与库内 naive UTC 比对成功。"""
    h = _headers()
    house, room, item = _make_item(h, "水杯", "CAS_naive")
    raw = _stored_updated_at(item["id"])
    r = _put_with_expected(h, item, house, room, raw.isoformat(), "水杯改")
    assert r.status_code == 200, r.text


def test_cas_with_plus0800_wallclock_expected_updated_at():
    """口径二：旧 App 用 toIso8601String() 回传 +08:00 北京墙钟（aware）。

    墙钟 = UTC + 8h，服务端须换算回 UTC 再比对，不得直接剥时区。
    v1.11.7 前一律剥时区，把北京墙钟当 UTC 比对，与库内 naive UTC 差 8 小时 → 假 409。
    """
    h = _headers()
    house, room, item = _make_item(h, "台灯", "CAS_plus0800")
    raw = _stored_updated_at(item["id"])
    expected = (raw + timedelta(hours=8)).isoformat() + "+08:00"
    r = _put_with_expected(h, item, house, room, expected, "台灯改")
    assert r.status_code == 200, r.text


def test_cas_plus0800_mislabeled_utc_is_rejected():
    """回归：把 UTC 时刻误标 +08:00（旧代码靠剥时区假通过）现在必须 409。"""
    h = _headers()
    house, room, item = _make_item(h, "雨伞", "CAS_mislabel")
    raw = _stored_updated_at(item["id"])
    mislabeled = raw.isoformat() + "+08:00"
    r = _put_with_expected(h, item, house, room, mislabeled, "雨伞改")
    assert r.status_code == 409, r.text
