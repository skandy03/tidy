# -*- coding: utf-8 -*-
"""v1.13.7 第 1 项（a）：可信代理 IP 识别、账号维度限流与限流字典加固。

覆盖：
1. 默认关闭 TIDY_TRUST_PROXY 时，客户端伪造 X-Forwarded-For 不影响限流（按真实连接 IP 计）；
2. 开启且来源为可信代理时，按右起首个不可信 IP 隔离（防链中伪造段）；
3. 非可信代理来源伪造 XFF 被忽略；
4. XFF 非法段跳过、全非法才回退真实连接 IP；
5. 账号维度 5 次失败后换 IP 仍 429，且文案与 IP 锁一致（不泄露账号存在性）；
6. FailureLimiter.prune() 清理过期 key，容量上限生效（注入时钟，不 sleep）。
"""
import uuid

from fastapi import Request
from fastapi.testclient import TestClient

from app.main import app
from app.rate_limit import (
    FailureLimiter,
    client_ip,
    login_account_limiter,
    login_limiter,
)

client = TestClient(app)
client.__enter__()


def _fake_request(peer: str, xff: str | None = None) -> Request:
    """构造最小 Request：request.client.host = peer，headers 带 X-Forwarded-For。"""
    headers = []
    if xff is not None:
        headers.append((b"x-forwarded-for", xff.encode("utf-8")))
    scope = {
        "type": "http",
        "method": "GET",
        "path": "/",
        "headers": headers,
        "client": (peer, 12345),
        "scheme": "http",
        "query_string": b"",
        "http_version": "1.1",
    }
    return Request(scope)


def _setup():
    r = client.post("/api/auth/register", json={"username": "admin", "password": "pass-123456"})
    if r.status_code != 201:
        r = client.post("/api/auth/login", data={"username": "admin", "password": "pass-123456"})
        assert r.status_code == 200, r.text
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


def _bad_login(username="admin", xff=None):
    headers = {"X-Forwarded-For": xff} if xff else {}
    return client.post(
        "/api/auth/login",
        data={"username": username, "password": "wrong-password"},
        headers=headers,
    )


def _ok_login(username="admin", xff=None):
    headers = {"X-Forwarded-For": xff} if xff else {}
    return client.post(
        "/api/auth/login",
        data={"username": username, "password": "pass-123456"},
        headers=headers,
    )


# ---------- 1. 默认关闭：伪造 XFF 无效 ----------
def test_default_ignores_spoofed_xff(monkeypatch):
    monkeypatch.delenv("TIDY_TRUST_PROXY", raising=False)
    login_limiter.reset()
    login_account_limiter.reset()
    _setup()
    fake_ip = "spoof-" + uuid.uuid4().hex[:8]
    for _ in range(5):
        r = _bad_login("admin", fake_ip)
        assert r.status_code == 401, r.text
    # 第 6 次即使换一个伪造 XFF，仍因真实连接 IP 已锁而 429
    r = _bad_login("admin", "spoof-" + uuid.uuid4().hex[:8])
    assert r.status_code == 429, r.text
    assert r.json()["detail"] == "尝试次数过多，请 5 分钟后再试"
    login_limiter.reset()
    login_account_limiter.reset()


# ---------- 2. 开启 + 可信代理：右起首个不可信 IP ----------
def test_trusted_proxy_chain_rightmost_untrusted(monkeypatch):
    monkeypatch.setenv("TIDY_TRUST_PROXY", "1")
    monkeypatch.setenv("TIDY_TRUSTED_PROXIES", "127.0.0.1,::1,10.0.0.0/8")
    # 连接来自可信代理 10.0.0.5，链 = 真客户端 1.2.3.4 -> 伪造段 9.9.9.9 -> 可信 10.0.0.5
    req = _fake_request("10.0.0.5", "1.2.3.4, 9.9.9.9, 10.0.0.5")
    assert client_ip(req) == "9.9.9.9"  # 右起首个不可信段
    # 全部段可信 → 回退最左可信段
    req2 = _fake_request("127.0.0.1", "10.0.0.5, 10.0.0.6")
    assert client_ip(req2) == "10.0.0.5"
    # 无 XFF → 连接 IP
    req3 = _fake_request("10.0.0.5")
    assert client_ip(req3) == "10.0.0.5"


def test_trusted_proxy_isolates_by_client_ip(monkeypatch):
    """可信代理链路解析 + IP 维度隔离（直接调 client_ip，TestClient 的 client 是 "testclient" 非 IP）。"""
    monkeypatch.setenv("TIDY_TRUST_PROXY", "1")
    monkeypatch.setenv("TIDY_TRUSTED_PROXIES", "127.0.0.1,::1")
    ip_a = "203.0.113.10"
    ip_b = "203.0.113.11"
    # 可信代理 127.0.0.1 传来的 XFF：分别解析出 A / B
    assert client_ip(_fake_request("127.0.0.1", ip_a)) == ip_a
    assert client_ip(_fake_request("127.0.0.1", ip_b)) == ip_b
    # 同一代理同时转发多客户端链：右起首个不可信 = 真实客户端
    assert client_ip(_fake_request("127.0.0.1", ip_a + ", 127.0.0.1")) == ip_a
    # 两个客户端 IP 在限流器里互相隔离
    login_limiter.reset()
    for _ in range(5):
        login_limiter.record_failure(ip_a)
    assert login_limiter.remaining_lock(ip_a) > 0
    assert login_limiter.remaining_lock(ip_b) == 0
    login_limiter.reset()


# ---------- 3. 非可信代理来源伪造 XFF 被忽略 ----------
def test_untrusted_peer_ignores_xff(monkeypatch):
    monkeypatch.setenv("TIDY_TRUST_PROXY", "1")
    monkeypatch.setenv("TIDY_TRUSTED_PROXIES", "127.0.0.1")
    req = _fake_request("198.51.100.7", "1.2.3.4")
    assert client_ip(req) == "198.51.100.7"


# ---------- 4. 非法 XFF 段跳过（v1.14.0 S8） ----------
def test_invalid_xff_segment_falls_back(monkeypatch):
    monkeypatch.setenv("TIDY_TRUST_PROXY", "1")
    monkeypatch.setenv("TIDY_TRUSTED_PROXIES", "127.0.0.1")
    req = _fake_request("127.0.0.1", "not-an-ip, 1.2.3.4")
    assert client_ip(req) == "1.2.3.4"
    req2 = _fake_request("127.0.0.1", "  ,  ")
    assert client_ip(req2) == "127.0.0.1"


# ---------- 5. 账号维度限流：换 IP 仍 429，文案与 IP 锁一致 ----------
def test_account_dimension_lockout_same_message(monkeypatch):
    monkeypatch.delenv("TIDY_TRUST_PROXY", raising=False)
    login_limiter.reset()
    login_account_limiter.reset()
    _setup()
    acct = "ghost_" + uuid.uuid4().hex[:6]
    # 用同一不存在的账号名连续登录失败 5 次：账号维度与 IP 维度都会计数
    for _ in range(5):
        assert _bad_login(acct).status_code == 401
    # 第 6 次：即使把 IP 维度清掉（模拟换 IP），账号维度仍锁 → 同文案 429
    login_limiter.reset()
    r = client.post("/api/auth/login", data={"username": acct, "password": "whatever"})
    assert r.status_code == 429, r.text
    assert r.json()["detail"] == "尝试次数过多，请 5 分钟后再试"
    # 不存在的账号被锁与存在账号被锁文案完全一致
    assert r.json()["detail"] == "尝试次数过多，请 5 分钟后再试"
    login_limiter.reset()
    login_account_limiter.reset()


# ---------- 6. prune + 容量上限 ----------
def test_limiter_prune_and_capacity():
    clock = [1000.0]
    lim = FailureLimiter(max_failures=3, lock_seconds=60, clock=lambda: clock[0])
    for _ in range(2):
        lim.record_failure("k1")
    for _ in range(3):
        lim.record_failure("k2")
    assert lim.remaining_lock("k2") > 0
    clock[0] += 61.0
    lim.prune()
    # 过期的锁与失败记录都应被清掉
    assert lim.remaining_lock("k2") == 0
    assert lim._failures == {}
    assert lim._locked_until == {}
    # 容量上限：MAX_TRACKED_KEYS 调小后校验逐出
    old_cap = FailureLimiter.MAX_TRACKED_KEYS
    try:
        FailureLimiter.MAX_TRACKED_KEYS = 3
        lim2 = FailureLimiter(max_failures=5, lock_seconds=60, clock=lambda: clock[0])
        for i in range(10):
            lim2.record_failure(f"key{i}")
        # record_failure 入口不会每次修剪，record_failure 后的清理由入口、prune() 或下次未达阈值时的 _prune_locked 完成
        lim2.prune()
        assert len(lim2._failures) + len(lim2._locked_until) <= 3
    finally:
        FailureLimiter.MAX_TRACKED_KEYS = old_cap
