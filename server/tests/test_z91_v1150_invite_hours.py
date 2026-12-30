# -*- coding: utf-8 -*-
"""v1.15.0 P1-3（裁决 F）：邀请码默认有效期服务端可配。

- ``TIDY_INVITE_DEFAULT_HOURS``：未设 / 非法 → 72h；夹在 1..168（7 天）。
- 创建邀请码不传 ``expires_hours`` 时取该默认；显式传值仍按原口径校验。
"""
import uuid
from datetime import datetime, timezone

from app.services.invites import (
    INVITE_DEFAULT_HOURS,
    INVITE_DEFAULT_HOURS_ENV,
    INVITE_MAX_HOURS,
    invite_default_hours,
)
from tests.collab_helpers import client, make_user, new_house


def _uniq(prefix: str) -> str:
    return f"p13-{prefix}-{uuid.uuid4().hex[:8]}"


def test_invite_default_hours_env(monkeypatch):
    monkeypatch.delenv(INVITE_DEFAULT_HOURS_ENV, raising=False)
    assert invite_default_hours() == INVITE_DEFAULT_HOURS == 72
    monkeypatch.setenv(INVITE_DEFAULT_HOURS_ENV, "24")
    assert invite_default_hours() == 24
    monkeypatch.setenv(INVITE_DEFAULT_HOURS_ENV, "0")
    assert invite_default_hours() == 1
    monkeypatch.setenv(INVITE_DEFAULT_HOURS_ENV, "9999")
    assert invite_default_hours() == INVITE_MAX_HOURS == 168
    monkeypatch.setenv(INVITE_DEFAULT_HOURS_ENV, "abc")
    assert invite_default_hours() == 72
    monkeypatch.setenv(INVITE_DEFAULT_HOURS_ENV, "   ")
    assert invite_default_hours() == 72


def _parse(s: str) -> datetime:
    dt = datetime.fromisoformat(s.replace("Z", "+00:00"))
    return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)


def _hours_between(created_iso: str, expires_iso: str) -> float:
    return (_parse(expires_iso) - _parse(created_iso)).total_seconds() / 3600.0


def test_create_invite_uses_env_default_and_explicit_override(monkeypatch):
    owner_h, _ = make_user(_uniq("owner"))
    hid = new_house(owner_h, "邀请有效期家庭")

    # 不传 expires_hours → 取环境变量默认（24h）
    monkeypatch.setenv(INVITE_DEFAULT_HOURS_ENV, "24")
    r = client.post(
        f"/api/houses/{hid}/invites",
        json={"role": "viewer", "max_uses": 3},
        headers=owner_h,
    )
    assert r.status_code == 201, r.text
    body = r.json()
    assert 23.9 <= _hours_between(body["created_at"], body["expires_at"]) <= 24.1, body

    # 显式传值优先于环境默认
    r2 = client.post(
        f"/api/houses/{hid}/invites",
        json={"role": "editor", "expires_hours": 5},
        headers=owner_h,
    )
    assert r2.status_code == 201, r2.text
    body2 = r2.json()
    assert 4.9 <= _hours_between(body2["created_at"], body2["expires_at"]) <= 5.1, body2

    # 越界显式值仍 400
    r3 = client.post(
        f"/api/houses/{hid}/invites",
        json={"role": "editor", "expires_hours": 200},
        headers=owner_h,
    )
    assert r3.status_code == 400, r3.text
