# -*- coding: utf-8 -*-
"""v1.13.12 第 1 项（M-6）：邀请码 6 位 + 存在性预言机消除 + IP/账号双维限速 + 冷却。

覆盖：
- 新生成邀请码为 INVITE_CODE_LEN=6 位、字符集合法；存量 4 位码仍可正常注册；
- 不存在 / 已撤销 / 已过期 / 次数用完四种失败 → 400 且 detail 完全一致（无预言机）；
- 双维限速：同一 IP 换账号锁 IP；同一账号换 IP 锁账号；无关账号不受影响；
- 锁定期命中正确码仍放行（防 DoS 合法加入），成功后失败计数清零；
- 撤销/过期后同码在冷却期内不再生成（按 expires_at 判定，零 schema 变更）。
"""
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from fastapi import HTTPException
from fastapi.testclient import TestClient

from app import models
from app.database import SessionLocal
from app.main import app
from app.rate_limit import invite_limiter
from app.routers.codes import CODE_ALPHABET
from app.services import invites as invites_mod
from app.services.invites import (
    INVITE_CODE_LEN,
    INVITE_FAIL_DETAIL,
    INVITE_REUSE_COOLDOWN_HOURS,
    generate_code,
)

client = TestClient(app)
client.__enter__()

PWD = "pass-123456"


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


def _new_house() -> str:
    h = _admin_headers()
    r = client.post(
        "/api/houses", json={"name": f"邀请码家_{uuid.uuid4().hex[:8]}"}, headers=h
    )
    assert r.status_code in (200, 201), r.text
    return r.json()["id"]


def _gen_via_api(house_id: str) -> str:
    h = _admin_headers()
    r = client.post(f"/api/houses/{house_id}/invites", json={"role": "editor"}, headers=h)
    assert r.status_code == 201, r.text
    return r.json()["code"]


def _insert_invite(
    house_id: str,
    *,
    code: str | None = None,
    revoked: bool = False,
    hours: float = 72,
    max_uses: int = 1,
    used_count: int = 0,
) -> str:
    code = code or "".join(
        __import__("secrets").choice(CODE_ALPHABET) for _ in range(INVITE_CODE_LEN)
    )
    with SessionLocal() as db:
        inv = models.HouseInvite(
            code=code,
            house_id=house_id,
            role="editor",
            expires_at=_now() + timedelta(hours=hours),
            max_uses=max_uses,
            used_count=used_count,
            created_by=_admin_id(),
            revoked=revoked,
        )
        db.add(inv)
        db.commit()
        return inv.code


def _join(code: str, username: str):
    return client.post(
        "/api/auth/join",
        json={"invite_code": code, "username": username, "password": PWD},
    )


def test_01_new_code_is_6_chars_and_legacy_4_chars_still_work():
    house_id = _new_house()
    code = _gen_via_api(house_id)
    assert len(code) == INVITE_CODE_LEN == 6
    assert all(c in CODE_ALPHABET for c in code)

    # 存量 4 位码（升级前生成、未过期）仍能完成注册
    legacy = _insert_invite(house_id, code="8CJW")
    r = _join(legacy, f"legacy_{uuid.uuid4().hex[:8]}")
    assert r.status_code == 201, r.text


def test_02_unified_failure_message_no_oracle():
    house_id = _new_house()
    revoked = _insert_invite(house_id, revoked=True)
    expired = _insert_invite(house_id, hours=-1)
    exhausted = _insert_invite(house_id, max_uses=1, used_count=1)

    details = []
    for code in ("ZZZZ", revoked, expired, exhausted):
        r = _join(code, f"ghost_{uuid.uuid4().hex[:8]}")
        assert r.status_code == 400, r.text
        details.append(r.json()["detail"])
    assert len(set(details)) == 1, details
    assert details[0] == INVITE_FAIL_DETAIL
    assert "不存在" not in details[0] and "已撤销" not in details[0]


def test_03_lock_by_account_even_from_other_ip(monkeypatch):
    """账号维度：同一用户名 5 次失败后，换 IP 仍 429；无关用户名不受影响。"""
    house_id = _new_house()
    _insert_invite(house_id)  # 占位，保证库里有活跃码

    monkeypatch.setattr(invites_mod, "client_ip", lambda req: "10.0.0.1")
    victim = f"victim_{uuid.uuid4().hex[:6]}"
    for _ in range(5):
        r = _join("ZZZZ", victim)
        assert r.status_code == 400, r.text
    # 同一账号换 IP：账号维度仍锁
    monkeypatch.setattr(invites_mod, "client_ip", lambda req: "10.0.0.2")
    r = _join("ZZZZ", victim)
    assert r.status_code == 429, r.text
    assert "5 分钟" in r.json()["detail"]
    # 另一个无关用户名 + 新 IP：不锁
    r = _join("ZZZZ", f"other_{uuid.uuid4().hex[:6]}")
    assert r.status_code == 400, r.text


def test_04_lock_by_ip_across_accounts(monkeypatch):
    """IP 维度：同一 IP 连换 5 个用户名失败后，第 6 个用户名也 429。"""
    house_id = _new_house()
    _insert_invite(house_id)

    monkeypatch.setattr(invites_mod, "client_ip", lambda req: "10.1.1.1")
    for _ in range(5):
        r = _join("ZZZZ", f"ipuser_{uuid.uuid4().hex[:8]}")
        assert r.status_code == 400, r.text
    r = _join("ZZZZ", f"ipuser_{uuid.uuid4().hex[:8]}")
    assert r.status_code == 429, r.text
    # 换 IP + 新用户名 → 不锁
    monkeypatch.setattr(invites_mod, "client_ip", lambda req: "10.1.1.2")
    r = _join("ZZZZ", f"ipuser_{uuid.uuid4().hex[:8]}")
    assert r.status_code == 400, r.text


def test_05_correct_code_passes_during_lock_then_keeps_ip_failures(monkeypatch):
    house_id = _new_house()
    monkeypatch.setattr(invites_mod, "client_ip", lambda req: "10.2.2.2")
    for _ in range(5):
        assert _join("ZZZZ", f"lock_{uuid.uuid4().hex[:8]}").status_code == 400
    assert _join("ZZZZ", f"lock_{uuid.uuid4().hex[:8]}").status_code == 429

    # 锁定期命中正确码 → 放行
    good = _insert_invite(house_id)
    r = _join(good, f"ok_{uuid.uuid4().hex[:8]}")
    assert r.status_code == 201, r.text
    # v1.14.0 S5：成功不清零 IP 失败计数，再错仍是 429（保留 IP 防爆破计数）
    assert _join("ZZZZ", f"lock_{uuid.uuid4().hex[:8]}").status_code == 429


def test_06_reuse_cooldown_blocks_recent_expired_code(monkeypatch):
    house_id = _new_house()
    # 刚过期（冷却期内）的码 222222：生成器必须避开
    _insert_invite(house_id, code="222222", hours=-(INVITE_REUSE_COOLDOWN_HOURS - 1))
    monkeypatch.setattr(invites_mod.secrets, "choice", lambda seq: "2")
    with SessionLocal() as db:
        with pytest.raises(HTTPException) as ei:
            generate_code(db)
        assert ei.value.status_code == 500

    # 冷却期已过的码（> cooldown）不再占用：可被重新生成
    with SessionLocal() as db:
        inv = db.query(models.HouseInvite).filter(models.HouseInvite.code == "222222").first()
        inv.expires_at = _now() - timedelta(hours=INVITE_REUSE_COOLDOWN_HOURS + 1)
        db.commit()
    with SessionLocal() as db:
        assert generate_code(db) == "222222"
    invite_limiter.reset()
