# -*- coding: utf-8 -*-
"""v1.13.6 第 2 项：自助改密与撤销全部会话（token_version 即时失效）。"""
import uuid

from fastapi.testclient import TestClient

from app import auth, models
from app.database import SessionLocal
from app.main import app

client = TestClient(app)
client.__enter__()


def _setup():
    r = client.post("/api/auth/register", json={"username": "admin", "password": "pass-123456"})
    if r.status_code != 201:
        r = client.post("/api/auth/login", data={"username": "admin", "password": "pass-123456"})
        assert r.status_code == 200, r.text


def _new_user():
    name = "pwuser_" + uuid.uuid4().hex[:8]
    with SessionLocal() as db:
        u = models.User(
            id=str(uuid.uuid4()), username=name,
            hashed_password=auth.hash_password("old-pass-123"), nickname=name,
        )
        db.add(u)
        db.commit()
        uid, tv = u.id, u.token_version
    return name, {"Authorization": f"Bearer {auth.create_access_token(uid, tv)}"}


def test_change_password_invalidates_old_token_and_login():
    _setup()
    name, h = _new_user()
    # 错误原密码 401 且不撤销会话
    r = client.put("/api/auth/password", json={
        "old_password": "wrong", "new_password": "new-pass-123"}, headers=h)
    assert r.status_code == 401, r.text
    assert r.json()["detail"] == "原密码错误"
    assert client.get("/api/auth/me", headers=h).status_code == 200
    # 新旧相同 400
    r = client.put("/api/auth/password", json={
        "old_password": "old-pass-123", "new_password": "old-pass-123"}, headers=h)
    assert r.status_code == 400, r.text
    # 正确改密成功，旧 token 立即 401
    r = client.put("/api/auth/password", json={
        "old_password": "old-pass-123", "new_password": "new-pass-123"}, headers=h)
    assert r.status_code == 200 and r.json()["changed"] is True, r.text
    r = client.get("/api/auth/me", headers=h)
    assert r.status_code == 401 and r.json()["detail"] == "权限已变更，请重新登录"
    # 新密码可登录、旧密码不可
    r = client.post("/api/auth/login", data={"username": name, "password": "new-pass-123"})
    assert r.status_code == 200, r.text
    r = client.post("/api/auth/login", data={"username": name, "password": "old-pass-123"})
    assert r.status_code == 401, r.text


def test_revoke_all_and_unauthorized():
    _setup()
    _, h1 = _new_user()
    r = client.post("/api/auth/revoke-all", headers=h1)
    assert r.status_code == 200 and r.json()["revoked"] is True, r.text
    assert client.get("/api/auth/me", headers=h1).status_code == 401
    # 未登录调用两路由 401
    assert client.put("/api/auth/password", json={
        "old_password": "a", "new_password": "b"}).status_code == 401
    assert client.post("/api/auth/revoke-all").status_code == 401
