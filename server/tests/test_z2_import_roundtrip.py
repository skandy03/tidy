"""导入事务性：CSV 风格 manifest 单事务创建 + 失败整体回滚 + 导入导出往返幂等。"""
import json
import uuid

from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)
client.__enter__()


def _setup():
    """注册或登录拿 token（test_smoke 可能已注册过 admin）。"""
    r = client.post("/api/auth/register", json={"username": "admin", "password": "pass-123456"})
    if r.status_code != 201:
        r = client.post(
            "/api/auth/login",
            data={"username": "admin", "password": "pass-123456"},
        )
        assert r.status_code == 200, r.text
    tok = r.json()["access_token"]
    h = {"Authorization": f"Bearer {tok}"}
    house = client.post("/api/houses", json={"name": "导入测试家"}, headers=h).json()
    return h, house


def _csv_style_manifest(house_id):
    """模拟 App 端 CSV→manifest 转换产物：空间/分类/属性/物品/绑定一次齐。"""
    rid = uuid.uuid4().hex
    space_id = uuid.uuid4().hex
    cat_id = uuid.uuid4().hex
    attr_id = uuid.uuid4().hex
    item_id = uuid.uuid4().hex
    manifest = {
        "schema_version": 1,
        "exported_at": "2026-12-08T20:00:00",
        "tables": {
            "spaces": [
                {"id": space_id, "house_id": house_id, "name": f"书架{rid}",
                 "type": "room", "created_at": "2026-12-08T20:00:00",
                 "updated_at": "2026-12-08T20:00:00"},
            ],
            "categories": [
                {"id": cat_id, "house_id": house_id, "name": f"图书{rid}",
                 "created_at": "2026-12-08T20:00:00"},
            ],
            "attributes": [
                {"id": attr_id, "house_id": house_id, "name": f"作者{rid}",
                 "type": "text", "created_at": "2026-12-08T20:00:00"},
            ],
            "items": [
                {"id": item_id, "house_id": house_id, "space_id": space_id,
                 "name": "西方经济学", "quantity": 1, "unit": "件",
                 "category_id": cat_id, "creator_id": "user",
                 "created_at": "2026-12-08T20:00:00",
                 "updated_at": "2026-12-08T20:00:00"},
            ],
            "item_attributes": [
                {"item_id": item_id, "attribute_id": attr_id, "value": "高鸿业"},
            ],
            "category_attributes": [
                {"category_id": cat_id, "attribute_id": attr_id},
            ],
        },
    }
    return manifest, item_id, space_id


def test_csv_style_manifest_single_transaction():
    h, house = _setup()
    manifest, item_id, space_id = _csv_style_manifest(house["id"])

    # dry_run 预检：不写入
    r = client.post(
        "/api/import?dry_run=true",
        files={"file": ("m.json", json.dumps(manifest).encode(), "application/json")},
        headers=h,
    )
    assert r.status_code == 200, r.text
    assert r.json()["created"]["items"] == 1
    assert client.get(f"/api/items/{item_id}", headers=h).status_code == 404

    # 正式导入：单事务全建
    r = client.post(
        "/api/import?dry_run=false",
        files={"file": ("m.json", json.dumps(manifest).encode(), "application/json")},
        headers=h,
    )
    assert r.status_code == 200, r.text
    assert r.json()["created"]["items"] == 1
    assert r.json()["created"]["spaces"] == 1

    item = client.get(f"/api/items/{item_id}", headers=h).json()
    assert item["name"] == "西方经济学"
    assert item["space_id"] == space_id
    # 扩展属性随之落库
    attrs = client.get(f"/api/items/{item_id}/attributes", headers=h).json()
    assert any(a.get("value") == "高鸿业" for a in attrs), attrs

    # 幂等：重复导入不翻倍（全部 reused）
    r = client.post(
        "/api/import?dry_run=false",
        files={"file": ("m.json", json.dumps(manifest).encode(), "application/json")},
        headers=h,
    )
    assert r.status_code == 200, r.text
    assert r.json()["created"]["items"] == 0
    assert r.json()["reused"]["items"] == 1


def test_import_rollback_leaves_no_partial_data():
    h, house = _setup()
    manifest, _item_id, space_id = _csv_style_manifest(house["id"])
    # 注入坏行：item 缺必填 name → 服务端校验/写入异常 → 整体回滚
    manifest["tables"]["items"].append(
        {"id": uuid.uuid4().hex, "house_id": house["id"],
         "space_id": manifest["tables"]["spaces"][0]["id"], "quantity": 1}
    )

    r = client.post(
        "/api/import?dry_run=false",
        files={"file": ("bad.json", json.dumps(manifest).encode(), "application/json")},
        headers=h,
    )
    assert r.status_code == 400, r.text
    assert "回滚" in r.json()["detail"]

    # 回滚彻底：好行所在的空间也不应存在（无半截数据）
    spaces = client.get(f"/api/spaces?house_id={house['id']}", headers=h).json()
    assert all(s["id"] != space_id for s in spaces), spaces
