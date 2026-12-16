"""v1.10.0 时间规范化 C3：导出/导入 v2（时间点 ISO Z，日历日期 YYYY-MM-DD）。

覆盖：
- GET /api/export：schema_version=2 + time_convention + exported_at 带 Z；
- 表内时间点字段带 Z；日历日期字段 YYYY-MM-DD；
- v2 备份导入：Z 时间点归一为库内 naive UTC，日历日期不漂移；
- v1 备份（naive 串）继续兼容，墙钟值不变。
"""
import json
import uuid

from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)
client.__enter__()

_uniq = uuid.uuid4().hex[:8]


def _headers() -> dict:
    r = client.post("/api/auth/register", json={"username": "admin", "password": "pass-123456"})
    if r.status_code != 201:
        r = client.post("/api/auth/login", data={"username": "admin", "password": "pass-123456"})
    assert r.status_code in (200, 201), r.text
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


def _iso_z(s: str) -> bool:
    return isinstance(s, str) and s.endswith("Z") and "T" in s


def test_export_manifest_is_v2():
    h = _headers()
    house = client.post("/api/houses", json={"name": f"导出v2_{_uniq}"}, headers=h).json()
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
            "name": f"日期牛奶_{_uniq}",
            "quantity": 1,
            "purchase_date": "2026-12-16T00:00:00",
        },
        headers=h,
    ).json()

    r = client.get("/api/export", headers=h)
    assert r.status_code == 200, r.text
    manifest = json.loads(r.content)

    # v2 是 C3 时间规范化的起始版本；v8（S2）升到 v3 只加表、不改时间口径。
    # 本用例验的是 C3 口径本身，不钉死具体版本号 → 用 >= 2 的语义下界。
    assert manifest["schema_version"] >= 2, manifest.get("schema_version")
    assert manifest.get("time_convention") == "instant=utc_iso8601_z;civil_date=YYYY-MM-DD"
    assert _iso_z(manifest["exported_at"]), manifest["exported_at"]

    # 找到刚创建的 item，检查时间点带 Z、日历日期为 YYYY-MM-DD
    target = [x for x in manifest["tables"]["items"] if x["id"] == item["id"]]
    assert len(target) == 1
    row = target[0]
    assert _iso_z(row["created_at"]), row["created_at"]
    assert _iso_z(row["updated_at"]), row["updated_at"]
    assert row["purchase_date"] == "2026-12-16", row["purchase_date"]


def test_v2_manifest_import_no_drift():
    h = _headers()
    house_id = uuid.uuid4().hex
    space_id = uuid.uuid4().hex
    item_id = uuid.uuid4().hex
    manifest = {
        "schema_version": 2,
        "time_convention": "instant=utc_iso8601_z;civil_date=YYYY-MM-DD",
        "exported_at": "2026-12-16T08:38:20.123456Z",
        "tables": {
            "houses": [
                {"id": house_id, "name": f"v2导入_{_uniq}",
                 "created_at": "2026-12-16T08:30:00.000000Z",
                 "updated_at": "2026-12-16T08:30:00.000000Z"},
            ],
            "spaces": [
                {"id": space_id, "house_id": house_id, "name": "书房", "type": "room",
                 "created_at": "2026-12-16T08:30:00.000000Z",
                 "updated_at": "2026-12-16T08:30:00.000000Z"},
            ],
            "items": [
                {"id": item_id, "house_id": house_id, "space_id": space_id,
                 "name": "v2物品", "quantity": 1,
                 "purchase_date": "2026-12-16",
                 "created_at": "2026-12-16T08:30:00.000000Z",
                 "updated_at": "2026-12-16T08:30:00.000000Z"},
            ],
        },
    }
    r = client.post(
        "/api/import?dry_run=false",
        files={"file": ("v2.json", json.dumps(manifest).encode(), "application/json")},
        headers=h,
    )
    assert r.status_code == 200, r.text
    assert r.json()["created"]["items"] == 1

    from app.database import SessionLocal
    from app import models
    with SessionLocal() as db:
        obj = db.get(models.Item, item_id)
        assert obj is not None
        # Z 时间点归一为库内 naive UTC（墙钟值即 UTC 值，不漂 8 小时）
        assert obj.created_at.strftime("%Y-%m-%d %H:%M:%S") == "2026-12-16 08:30:00", obj.created_at
        # 日历日期按当日零点存，不变早/变晚一天
        assert obj.purchase_date.strftime("%Y-%m-%d") == "2026-12-16", obj.purchase_date


def test_v1_naive_manifest_still_imports():
    """过渡期兼容：v1 备份的 naive 时间串原样入库，不被误当本地时区换算。"""
    h = _headers()
    house_id = uuid.uuid4().hex
    manifest = {
        "schema_version": 1,
        "exported_at": "2026-12-08T20:00:00",
        "tables": {
            "houses": [
                {"id": house_id, "name": f"v1导入_{_uniq}",
                 "created_at": "2026-12-08 20:00:00",
                 "updated_at": "2026-12-08 20:00:00"},
            ],
        },
    }
    r = client.post(
        "/api/import?dry_run=false",
        files={"file": ("v1.json", json.dumps(manifest).encode(), "application/json")},
        headers=h,
    )
    assert r.status_code == 200, r.text
    assert r.json()["created"]["houses"] == 1

    from app.database import SessionLocal
    from app import models
    with SessionLocal() as db:
        obj = db.get(models.House, house_id)
        assert obj is not None
        assert obj.created_at.strftime("%Y-%m-%d %H:%M:%S") == "2026-12-08 20:00:00", obj.created_at
