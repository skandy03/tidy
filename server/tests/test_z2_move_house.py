"""H2 空间跨家庭转移（move-house）：正常迁移含物品 / 特殊空间 400 / 目标家庭 404。"""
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


def test_move_house_transfers_subtree_and_items():
    h = _setup()
    home = client.post("/api/houses", json={"name": "搬家测试家A"}, headers=h).json()
    office = client.post("/api/houses", json={"name": "搬家测试家B"}, headers=h).json()
    room = client.post(
        "/api/spaces", json={"house_id": home["id"], "name": "书房", "type": "room"}, headers=h
    ).json()
    shelf = client.post(
        "/api/spaces",
        json={"house_id": home["id"], "name": "书架", "type": "container", "parent_id": room["id"]},
        headers=h,
    ).json()
    item = client.post(
        "/api/items",
        json={"house_id": home["id"], "space_id": shelf["id"], "name": "词典", "quantity": 1},
        headers=h,
    ).json()

    r = client.post(f"/api/spaces/{room['id']}/move-house", json={"house_id": office["id"]}, headers=h)
    assert r.status_code == 200, r.text
    stats = r.json()
    assert stats["spaces"] == 2, stats  # 书房 + 书架
    assert stats["items"] == 1, stats

    # 空间与物品的 house_id 全部落到目标家庭（space_id 不变）
    spaces = {s["id"]: s for s in client.get("/api/spaces", headers=h).json()}
    moved_room = spaces[room["id"]]
    moved_shelf = spaces[shelf["id"]]
    assert moved_room["house_id"] == office["id"]
    assert moved_shelf["house_id"] == office["id"]
    assert moved_shelf["parent_id"] == room["id"]
    moved_item = client.get(f"/api/items/{item['id']}", headers=h).json()
    assert moved_item["house_id"] == office["id"]
    assert moved_item["space_id"] == shelf["id"]


def test_move_house_rejects_special_space():
    h = _setup()
    home = client.post("/api/houses", json={"name": "特殊空间家"}, headers=h).json()
    spaces = client.get(f"/api/spaces?house_id={home['id']}", headers=h).json()
    recycle = next(s for s in spaces if s["type"] == "recycle")
    r = client.post(f"/api/spaces/{recycle['id']}/move-house", json={"house_id": home["id"]}, headers=h)
    assert r.status_code == 400, r.text
    assert "特殊空间" in r.json()["detail"]


def test_move_house_target_house_404():
    h = _setup()
    home = client.post("/api/houses", json={"name": "目标家庭家"}, headers=h).json()
    room = client.post(
        "/api/spaces", json={"house_id": home["id"], "name": "客厅", "type": "room"}, headers=h
    ).json()
    r = client.post(
        f"/api/spaces/{room['id']}/move-house", json={"house_id": "no-such-house"}, headers=h
    )
    assert r.status_code == 404, r.text
