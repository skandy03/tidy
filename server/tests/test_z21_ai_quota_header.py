# -*- coding: utf-8 -*-
"""v1.13.6 第 4 项：AI 配额 429 结构化头（quota）与限流 429 不带头。"""
import uuid

from app import auth
from app.routers import ai as ai_router
from tests.test_z17_v1121_ai_quota_day import _call_proxy, _setup
from tests.test_v190_ai import _FakeClient


def test_quota_429_carries_reason_header(monkeypatch):
    monkeypatch.setattr(ai_router.httpx, "Client", _FakeClient)
    owner_h, house_id = _setup(quota=1)
    r1 = _call_proxy(owner_h, house_id)
    assert r1.status_code == 200, r1.text
    r2 = _call_proxy(owner_h, house_id)
    assert r2.status_code == 429, r2.text
    assert r2.headers.get("x-tidy-rate-reason") == "quota"
    assert "已达上限" in r2.json()["detail"]


def test_proxy_limiter_429_has_no_reason_header():
    """proxy_limiter 429 保持「请求过于频繁」语义，不带头。"""
    ai_router.proxy_limiter.reset()
    name = "limit_" + uuid.uuid4().hex[:8]
    from tests.test_v190_ai import _register
    owner_h, token = _register(name)
    uid = auth.decode_token(token)["sub"]
    for _ in range(5):
        ai_router.proxy_limiter.record_failure(uid)
    r = _call_proxy(owner_h, "nonexistent-house")
    assert r.status_code == 429, r.text
    assert r.headers.get("x-tidy-rate-reason") is None
    assert "请求过于频繁" in r.json()["detail"]
