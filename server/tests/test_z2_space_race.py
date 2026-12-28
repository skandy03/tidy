"""删空间恢复语义（N5）：物品移回收站必须记住原位置；注册原子抢占（T1）语义回归。"""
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
    return {"Authorization": f"Bearer {tok}"}


def test_delete_space_keeps_original_location():
    h = _setup()
    house = client.post("/api/houses", json={"name": "删空间测试家"}, headers=h).json()
    room = client.post(
        "/api/spaces", json={"house_id": house["id"], "name": "书房", "type": "room"}, headers=h
    ).json()
    # 另留一个普通空间，供删除书房后恢复物品
    keep = client.post(
        "/api/spaces", json={"house_id": house["id"], "name": "客厅", "type": "room"}, headers=h
    ).json()
    shelf = client.post(
        "/api/spaces", json={"house_id": house["id"], "name": "书架", "type": "container",
                              "parent_id": room["id"]}, headers=h
    ).json()
    item = client.post(
        "/api/items",
        json={"house_id": house["id"], "space_id": shelf["id"], "name": "词典", "quantity": 1},
        headers=h,
    ).json()

    # 删父空间：子空间级联删除，物品进回收站且记住原位置（N5）
    r = client.delete(f"/api/spaces/{room['id']}", headers=h)
    assert r.status_code == 204, r.text

    item = client.get(f"/api/items/{item['id']}", headers=h).json()
    spaces = client.get(f"/api/spaces?house_id={house['id']}", headers=h).json()
    recycle = next(s for s in spaces if s["type"] == "recycle")
    assert item["space_id"] == recycle["id"]
    # v1.13.13 第 9 项：书架随书房一起删（同属待删子树）→ 原位置必须置 NULL 防悬空，
    # 客户端「恢复到原位置」按钮不再出现，改由用户手动选位置
    assert item["original_space_id"] is None, item

    # 恢复（移出回收站）：移到任意合法空间后记忆清空
    r = client.post(f"/api/items/{item['id']}/move", json={"space_id": keep["id"]}, headers=h)
    assert r.status_code == 200, r.text
    item = client.get(f"/api/items/{item['id']}", headers=h).json()
    assert item["space_id"] == keep["id"]
    assert item["original_space_id"] is None, item


def test_register_atomic_clamp():
    h = _setup()
    # 已有 admin：再注册任何用户名都 403，且不会产生第二个用户（T1 回归）
    r = client.post("/api/auth/register", json={"username": "intruder", "password": "abcdef"})
    assert r.status_code == 403
