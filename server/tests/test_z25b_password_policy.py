# -*- coding: utf-8 -*-
"""v1.13.7 第 1 项（b）：注册 / 邀请码注册 / 自助改密三入口统一密码策略。

入口规则（`_validate_password`）：
- 长度 < 6 字符 → 400「密码至少 6 位」
- UTF-8 字节 > 72（bcrypt 5.x 硬上限，超长会 ValueError 500）→ 400「密码不能超过 72 字节（中文按 3 字节计）」
- 改密入口：原密码错误先 401；长度校验在 verify 之后、new==old 之前
"""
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


def _new_user(password="old-pass-123"):
    name = "pwpol_" + uuid.uuid4().hex[:8]
    with SessionLocal() as db:
        u = models.User(
            id=str(uuid.uuid4()), username=name,
            hashed_password=auth.hash_password(password), nickname=name,
        )
        db.add(u)
        db.commit()
        uid, tv = u.id, u.token_version
    return name, {"Authorization": f"Bearer {auth.create_access_token(uid, tv)}"}


# ---------- 1. 改密：空 / 过短 / 5 字符 → 400 且不撤销 token ----------
def test_change_password_too_short_rejected():
    _setup()
    name, h = _new_user()
    for pwd in ("", "a", "12345", "pass1"):
        r = client.put("/api/auth/password", json={
            "old_password": "old-pass-123", "new_password": pwd}, headers=h)
        assert r.status_code in (400, 422), (pwd, r.status_code, r.text)
    # 未撤销 token：原 token 仍可访问
    assert client.get("/api/auth/me", headers=h).status_code == 200
    # 用户名密码仍可登录
    assert client.post("/api/auth/login", data={"username": name, "password": "old-pass-123"}).status_code == 200


# ---------- 2. 改密：超 72 UTF-8 字节 → 400 非 500 ----------
def test_change_password_over_72_bytes_rejected():
    _setup()
    name, h = _new_user()
    # 25 个汉字 = 75 字节 > 72 字节
    pwd = "密" * 25
    assert len(pwd.encode("utf-8")) > 72
    r = client.put("/api/auth/password", json={
        "old_password": "old-pass-123", "new_password": pwd}, headers=h)
    assert r.status_code == 400, r.text
    assert "72" in r.json()["detail"]
    # 旧 token 未被撤销（未发生改密）
    assert client.get("/api/auth/me", headers=h).status_code == 200


# ---------- 3. 边界：刚好 6 字符 / 刚好 72 字节 成功并 bump token_version ----------
def test_change_password_boundaries_and_token_bump():
    _setup()
    name, h = _new_user()
    with SessionLocal() as db:
        u = db.query(models.User).filter(models.User.username == name).first()
        before = u.token_version
    # 24 个汉字 = 72 字节，刚好触顶
    pwd72 = "字" * 24
    assert len(pwd72.encode("utf-8")) == 72
    r = client.put("/api/auth/password", json={
        "old_password": "old-pass-123", "new_password": pwd72}, headers=h)
    assert r.status_code == 200 and r.json()["changed"] is True, r.text
    with SessionLocal() as db:
        u = db.query(models.User).filter(models.User.username == name).first()
        assert u.token_version == before + 1
    # 旧 token 立即 401
    assert client.get("/api/auth/me", headers=h).status_code == 401
    # 用新密码登录成功
    r = client.post("/api/auth/login", data={"username": name, "password": pwd72})
    assert r.status_code == 200, r.text
    # 刚好 6 字符也可
    h2 = {"Authorization": f"Bearer {r.json()['access_token']}"}
    r = client.put("/api/auth/password", json={
        "old_password": pwd72, "new_password": "123456"}, headers=h2)
    assert r.status_code == 200, r.text


# ---------- 4. 注册与邀请码注册同口径 ----------
def test_register_and_join_password_policy():
    _setup()
    # /register 非首用户 403（已初始化），先验证密码长度对未初始化场景的 400 语义走同一函数：
    # 通过 /api/auth/join 入口验证邀请码注册。
    # 直接调用 _validate_password 三入口统一函数语义：
    from app.routers.auth import _validate_password
    from fastapi import HTTPException
    for bad in ("", "12345"):
        try:
            _validate_password(bad)
            raise AssertionError("should raise")
        except HTTPException as e:
            assert e.status_code == 400 and "密码至少 6 位" in e.detail
    try:
        _validate_password("汉" * 25)
        raise AssertionError("should raise")
    except HTTPException as e:
        assert e.status_code == 400 and "72" in e.detail
    # 合法长度不抛
    _validate_password("abc123")
    _validate_password("字" * 24)


# ---------- 5. 原密码错误仍优先 401 ----------
def test_change_password_wrong_old_still_401():
    _setup()
    name, h = _new_user()
    r = client.put("/api/auth/password", json={
        "old_password": "wrong", "new_password": "new-pass-123"}, headers=h)
    assert r.status_code == 401 and r.json()["detail"] == "原密码错误"
    # 未登录 401
    assert client.put("/api/auth/password", json={
        "old_password": "a", "new_password": "bcd12345"}).status_code == 401
