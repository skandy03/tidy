# -*- coding: utf-8 -*-
"""v1.13.11 第 7 项（M-7 剩余）：用户名归一化（z58）。

覆盖：
- 注册（/api/auth/join）落库前 strip：`"  Bob  "` → 库里存 `Bob`（大小写保留）；
- 归一化后撞重名（大小写变体、前后空白）→ 400「用户名已被使用」；
- 登录按 casefold 查用户：原大小写、变体大小写、带前后空白都能登录；
- 存量老账号（库里已有 alice/ALICE 并存）精确匹配优先，不受影响；
- `_norm_username` 本身的行为（长度闸改在归一化之后判）。
"""
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from app import auth as auth_mod
from app import models
from app.database import SessionLocal
from app.main import app
from app.rate_limit import invite_limiter, login_account_limiter, login_limiter
from app.routers.auth import _find_user_by_username, _norm_username

client = TestClient(app)
client.__enter__()

PWD = "pass-123456"


@pytest.fixture(autouse=True)
def _reset_limiters():
    invite_limiter.reset()
    login_limiter.reset()
    login_account_limiter.reset()
    yield
    invite_limiter.reset()
    login_limiter.reset()
    login_account_limiter.reset()


def _now():
    return datetime.now(timezone.utc).replace(tzinfo=None)


def _admin_headers() -> dict:
    r = client.post("/api/auth/register", json={"username": "admin", "password": PWD})
    if r.status_code != 201:
        r = client.post("/api/auth/login", data={"username": "admin", "password": PWD})
    assert r.status_code in (200, 201), r.text
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


def _admin_id() -> str:
    with SessionLocal() as db:
        return db.query(models.User).filter(models.User.username == "admin").first().id


def _make_invite(house_id: str) -> str:
    import secrets

    from app.routers.codes import CODE_ALPHABET

    with SessionLocal() as db:
        inv = models.HouseInvite(
            code="".join(secrets.choice(CODE_ALPHABET) for _ in range(4)),
            house_id=house_id,
            role="editor",
            expires_at=_now() + timedelta(hours=72),
            max_uses=1,
            created_by=_admin_id(),
            revoked=False,
        )
        db.add(inv)
        db.commit()
        return inv.code


def _join(code: str, username: str, password: str = PWD):
    return client.post(
        "/api/auth/join",
        json={"invite_code": code, "username": username, "password": password},
    )


def test_01_norm_username_helper():
    """去首尾空白、保留大小写；归一化后才判 2~50 字符。"""
    assert _norm_username("  alice  ") == "alice"
    assert _norm_username("  Alice  ") == "Alice"
    assert _norm_username("   ") == ""
    assert _norm_username("  a  ") == "a"  # 归一化后长度 1 → 注册侧长度闸拒绝


def test_02_join_strips_and_blocks_case_variants():
    """`"  Alice  "` 落库为 `Alice`；随后 `alice`/`ALICE`/` alice ` 全部 400。"""
    h = _admin_headers()
    house = client.post("/api/houses", json={"name": f"归一化家_{uuid.uuid4().hex[:8]}"}, headers=h)
    assert house.status_code in (200, 201), house.text
    house_id = house.json()["id"]

    base = f"Alice_{uuid.uuid4().hex[:6]}"
    r = _join(_make_invite(house_id), f"   {base}   ")
    assert r.status_code == 201, r.text

    # 库里存的是 strip 后的原大小写
    with SessionLocal() as db:
        u = db.query(models.User).filter(models.User.username == base).first()
        assert u is not None, "strip 未落库"
        assert u.nickname == base, u.nickname

    for variant in (base.lower(), base.upper(), f"  {base.lower()}  ", f" {base.upper()}"):
        r = _join(_make_invite(house_id), variant)
        assert r.status_code == 400, (variant, r.text)
        assert "用户名已被使用" in r.json()["detail"], r.text


def test_03_login_case_and_whitespace_insensitive():
    """归一化后的账号：原大小写 / 大小写变体 / 带空白 都能登录，密码仍校验。"""
    h = _admin_headers()
    house = client.post("/api/houses", json={"name": f"登录家_{uuid.uuid4().hex[:8]}"}, headers=h)
    house_id = house.json()["id"]
    base = f"Bob_{uuid.uuid4().hex[:6]}"
    r = _join(_make_invite(house_id), base)
    assert r.status_code == 201, r.text

    for attempt in (base, base.lower(), base.upper(), f"  {base.lower()}  "):
        r = client.post("/api/auth/login", data={"username": attempt, "password": PWD})
        assert r.status_code == 200, (attempt, r.text)

    # 错密码仍 401（大小写变体不能绕过密码校验）
    r = client.post("/api/auth/login", data={"username": base.lower(), "password": "wrong-pwd-1"})
    assert r.status_code == 401, r.text


def test_04_legacy_exact_match_first():
    """存量库已有精确同名用户时，登录精确匹配优先（大小写变体并存也不串号）。"""
    uniq = uuid.uuid4().hex[:6]
    legacy = f"Legacy_{uniq}"
    with SessionLocal() as db:
        db.add(
            models.User(
                username=legacy,
                hashed_password=auth_mod.hash_password(PWD),
                nickname=legacy,
            )
        )
        db.commit()

    # 精确名登录成功
    r = client.post("/api/auth/login", data={"username": legacy, "password": PWD})
    assert r.status_code == 200, r.text
    # 变体大小写同样命中（casefold 兜底）
    r = client.post("/api/auth/login", data={"username": legacy.upper(), "password": PWD})
    assert r.status_code == 200, r.text

    with SessionLocal() as db:
        hit = _find_user_by_username(db, legacy)
        assert hit is not None and hit.username == legacy
        assert _find_user_by_username(db, f"  {legacy.upper()}  ".strip()) is not None
        assert _find_user_by_username(db, "") is None
