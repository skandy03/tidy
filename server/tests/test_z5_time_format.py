"""v1.10.0 时间规范化 C2：API 时间点输出 ISO 8601 UTC Z。

覆盖：
- 时间点字段（created_at/updated_at）输出带 Z；
- 日历日期字段（purchase_date 等）不参与时区换算，原样返回；
- CAS：带 Z 的 expected_updated_at 与库内 naive UTC 比对仍通过；
- 旧 naive expected_updated_at 仍兼容（过渡期）。

注意：文件名以 test_z 开头，确保在 test_smoke 之后执行——
smoke 负责注册首用户，其他测试文件均复用 login。
"""
import uuid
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


def test_cas_with_legacy_naive_expected_updated_at():
    """过渡期：旧 App 回传带 +08:00 的墙钟值，服务端去 tzinfo 后仍比对成功。"""
    h = _headers()
    house = client.post("/api/houses", json={"name": f"CAS_legacy_{_uniq}"}, headers=h).json()
    room = client.post(
        "/api/spaces",
        json={"house_id": house["id"], "name": "卧室", "type": "room"},
        headers=h,
    ).json()
    item = client.post(
        "/api/items",
        json={"house_id": house["id"], "space_id": room["id"], "name": "台灯", "quantity": 1},
        headers=h,
    ).json()

    # 直接读库内 naive UTC 值，模拟旧客户端 toIso8601String() 的 +08:00 回传
    from app.database import SessionLocal
    from app import models
    with SessionLocal() as db:
        raw = db.get(models.Item, item["id"]).updated_at
    legacy_expected = raw.isoformat() + "+08:00"
    # query 中的 '+' 会被当成空格，必须 URL 编码
    r = client.put(
        f"/api/items/{item['id']}?expected_updated_at={quote(legacy_expected, safe='')}",
        json={"house_id": house["id"], "space_id": room["id"], "name": "台灯改", "quantity": 1},
        headers=h,
    )
    assert r.status_code == 200, r.text
