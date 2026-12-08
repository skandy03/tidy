"""删家庭级联清理（N4）：quantity_logs 与 app_notifications 不留孤儿。"""
from fastapi.testclient import TestClient

from app.database import SessionLocal
from app.main import app
from app.models import AppNotification, QuantityLog

client = TestClient(app)
client.__enter__()


def _setup():
    r = client.post("/api/auth/register", json={"username": "admin", "password": "pass-123456"})
    if r.status_code != 201:
        r = client.post("/api/auth/login", data={"username": "admin", "password": "pass-123456"})
    h = {"Authorization": f"Bearer {r.json()['access_token']}"}
    house = client.post("/api/houses", json={"name": "待删家庭"}, headers=h).json()
    room = client.post(
        "/api/spaces", json={"house_id": house["id"], "name": "车库", "type": "room"}, headers=h
    ).json()
    item = client.post(
        "/api/items",
        json={"house_id": house["id"], "space_id": room["id"], "name": "机油", "quantity": 3},
        headers=h,
    ).json()
    return h, house, item


def test_delete_house_cleans_logs_and_notifications():
    h, house, item = _setup()

    # 造数量流水
    r = client.post(f"/api/items/{item['id']}/quantity", json={"delta": -1}, headers=h)
    assert r.status_code == 200
    # 直接插一条关联该物品的通知（模拟到期提醒）
    db = SessionLocal()
    try:
        db.add(AppNotification(title="到期提醒", body="机油快过期", item_id=item["id"]))
        db.commit()
        assert (
            db.query(QuantityLog).filter(QuantityLog.house_id == house["id"]).count() == 1
        )
    finally:
        db.close()

    # 删除家庭
    r = client.delete(f"/api/houses/{house['id']}", headers=h)
    assert r.status_code == 204

    db = SessionLocal()
    try:
        assert (
            db.query(QuantityLog).filter(QuantityLog.house_id == house["id"]).count() == 0
        ), "删家庭后数量流水有孤儿"
        assert (
            db.query(AppNotification).filter(AppNotification.item_id == item["id"]).count() == 0
        ), "删家庭后关联通知有孤儿"
    finally:
        db.close()
