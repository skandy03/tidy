# -*- coding: utf-8 -*-
"""v1.13.6 第 3 项：家庭动态 owner-only 删除（ids / all / 权限 / 家庭隔离）。"""
import uuid

from fastapi.testclient import TestClient

from app import auth, models
from app.database import SessionLocal
from app.main import app
from app.timeutil import utc_now_naive

client = TestClient(app)
client.__enter__()


def _setup():
    r = client.post("/api/auth/register", json={"username": "admin", "password": "pass-123456"})
    if r.status_code != 201:
        r = client.post("/api/auth/login", data={"username": "admin", "password": "pass-123456"})
        assert r.status_code == 200, r.text
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


def _register_user(username):
    with SessionLocal() as db:
        u = models.User(
            id=str(uuid.uuid4()), username=username,
            hashed_password=auth.hash_password("pass-123456"), nickname=username,
        )
        db.add(u)
        db.commit()
        uid, tv = u.id, u.token_version
    return {"Authorization": f"Bearer {auth.create_access_token(uid, tv)}"}, uid


def _house(headers, name):
    return client.post("/api/houses", json={"name": name}, headers=headers).json()


def _add_member(house_id, user_id, role):
    with SessionLocal() as db:
        db.add(models.HouseMembership(
            id=str(uuid.uuid4()), house_id=house_id, user_id=user_id,
            role=role, joined_at=utc_now_naive(),
        ))
        db.commit()


def _seed(house_id, n):
    with SessionLocal() as db:
        rows = [
            models.HouseActivityLog(
                house_id=house_id, user_id="seed-user", action="item_add",
                target_type="item", target_id=f"t{i}", target_name=f"物品{i}",
                summary=f"添加了物品{i}", created_at=utc_now_naive(),
            )
            for i in range(n)
        ]
        db.add_all(rows)
        db.commit()
        return [r.id for r in rows]


def _activity_ids(house_id, headers):
    r = client.get(f"/api/houses/{house_id}/activity", headers=headers)
    assert r.status_code == 200, r.text
    return [x["id"] for x in r.json()]


def test_owner_delete_by_ids_all_and_permissions():
    owner = _setup()
    house = _house(owner, "动态删除测试家_" + uuid.uuid4().hex[:6])
    other_house = _house(owner, "动态删除对照家_" + uuid.uuid4().hex[:6])
    member_h, member_uid = _register_user("actmember_" + uuid.uuid4().hex[:8])
    outsider_h, _ = _register_user("actoutside_" + uuid.uuid4().hex[:8])
    _add_member(house["id"], member_uid, "member")
    ids = _seed(house["id"], 4)
    foreign_ids = _seed(other_house["id"], 2)

    # 非 owner 403 / 非成员 404
    r = client.request("DELETE", f"/api/houses/{house['id']}/activity",
                       json={"ids": [ids[0]]}, headers=member_h)
    assert r.status_code == 403, r.text
    assert r.json()["detail"] == "只有屋主可以删除家庭动态"
    r = client.request("DELETE", f"/api/houses/{house['id']}/activity",
                       json={"ids": [ids[0]]}, headers=outsider_h)
    assert r.status_code == 404, r.text
    # 空请求体 400
    r = client.request("DELETE", f"/api/houses/{house['id']}/activity",
                       json={}, headers=owner)
    assert r.status_code == 400, r.text
    # 指定 ids 删除（含跨家庭 id，不得误删对照家庭）
    r = client.request("DELETE", f"/api/houses/{house['id']}/activity",
                       json={"ids": [ids[0], ids[1], foreign_ids[0]]}, headers=owner)
    assert r.status_code == 200, r.text
    assert r.json()["deleted"] == 2
    assert set(_activity_ids(house["id"], owner)) == {ids[2], ids[3]}
    assert set(_activity_ids(other_house["id"], owner)) == set(foreign_ids)
    # 删后 GET /activity 不新增动态日志
    # all=true 全清
    r = client.request("DELETE", f"/api/houses/{house['id']}/activity",
                       json={"all": True}, headers=owner)
    assert r.status_code == 200, r.text
    assert r.json()["deleted"] == 2
    assert _activity_ids(house["id"], owner) == []
