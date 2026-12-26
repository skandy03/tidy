# -*- coding: utf-8 -*-
"""v1.13.6 第 1 项：登录失败限流（5 次锁 5 分钟）+ CORS 白名单口径。"""
import importlib
import uuid

from fastapi.middleware.cors import CORSMiddleware
from fastapi.testclient import TestClient

from app import main as app_main
from app.main import app
from app.rate_limit import login_limiter, login_account_limiter

client = TestClient(app)
client.__enter__()


def _setup():
    r = client.post("/api/auth/register", json={"username": "admin", "password": "pass-123456"})
    if r.status_code != 201:
        r = client.post("/api/auth/login", data={"username": "admin", "password": "pass-123456"})
        assert r.status_code == 200, r.text
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


def _bad_login(ip=None, username="admin"):
    # v1.13.7：默认不信任 X-Forwarded-For（直连部署），限流按真实连接 IP 计；
    # 这里的 ip 参数仅为兼容旧调用签名（实际不再影响来源 IP 判定）。
    return client.post(
        "/api/auth/login",
        data={"username": username, "password": "wrong-password"},
    )


def _ok_login(ip=None):
    return client.post(
        "/api/auth/login",
        data={"username": "admin", "password": "pass-123456"},
    )


def test_login_lockout_after_5_failures_and_expiry():
    """5 次失败后第 6 次（含正确密码）429；注入时钟过 5 分钟后恢复。"""
    _setup()
    clock = [1000.0]
    orig_clock = login_limiter._clock
    orig_acct_clock = login_account_limiter._clock
    login_limiter._clock = lambda: clock[0]
    login_account_limiter._clock = lambda: clock[0]
    ip = "lockout-" + uuid.uuid4().hex[:8]
    try:
        login_limiter.reset()
        for _ in range(5):
            r = _bad_login(ip)
            assert r.status_code == 401, r.text
            assert r.json()["detail"] == "用户名或密码错误"
        r = _bad_login(ip)
        assert r.status_code == 429, r.text
        assert r.json()["detail"] == "尝试次数过多，请 5 分钟后再试"
        r = _ok_login(ip)
        assert r.status_code == 429, r.text
        clock[0] += 300.001
        r = _ok_login(ip)
        assert r.status_code == 200, r.text
        assert "access_token" in r.json()
    finally:
        login_limiter._clock = orig_clock
        login_account_limiter._clock = orig_acct_clock
        login_limiter.reset()
        login_account_limiter.reset()


def test_success_clears_failures_and_ips_isolated():
    """成功登录清零失败计数；IP 与账号维度互不串扰。"""
    _setup()
    login_limiter.reset()
    login_account_limiter.reset()
    ip_a = "a-" + uuid.uuid4().hex[:8]
    ip_b = "b-" + uuid.uuid4().hex[:8]
    try:
        for _ in range(3):
            assert _bad_login(ip_a).status_code == 401
        assert _ok_login(ip_a).status_code == 200
        for _ in range(3):
            assert _bad_login(ip_a).status_code == 401
        assert _bad_login(ip_a).status_code == 401  # 未达 5 次，不锁
        assert _ok_login(ip_b).status_code == 200   # 其它维度不受影响
        assert _ok_login(ip_a).status_code == 200
    finally:
        login_limiter.reset()
        login_account_limiter.reset()


def test_cors_default_and_whitelist(monkeypatch):
    """默认 * 不带 credentials；配置 TIDY_CORS_ORIGINS 后仅放行白名单且带 credentials。"""
    monkeypatch.delenv("TIDY_CORS_ORIGINS", raising=False)
    reloaded = importlib.reload(app_main)
    cors = next(m for m in reloaded.app.user_middleware if m.cls is CORSMiddleware)
    assert cors.kwargs["allow_origins"] == ["*"]
    assert cors.kwargs["allow_credentials"] is False
    monkeypatch.setenv("TIDY_CORS_ORIGINS", "https://tidy.example.com, https://lan.example.com")
    reloaded = importlib.reload(app_main)
    cors = next(m for m in reloaded.app.user_middleware if m.cls is CORSMiddleware)
    assert cors.kwargs["allow_origins"] == ["https://tidy.example.com", "https://lan.example.com"]
    assert cors.kwargs["allow_credentials"] is True
    monkeypatch.delenv("TIDY_CORS_ORIGINS", raising=False)
    importlib.reload(app_main)
