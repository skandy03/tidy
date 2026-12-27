# -*- coding: utf-8 -*-
"""v1.13.10 第 10 项（M-7 切片）：改密旧密码限速 + 登录失败时延对齐。

- 改密：旧密码错 5 次锁 5 分钟（按用户维度，独立于登录限速），锁定期内一律 429
- 登录：用户名不存在与密码错误两条路径都跑一次 bcrypt，耗时差在宽松阈值内
"""
import time
import uuid

from app.rate_limit import login_account_limiter, login_limiter
from tests.collab_helpers import PWD, client, make_user


def _tag(prefix: str) -> str:
    return f"z51-{prefix}-{uuid.uuid4().hex[:8]}"


def _change(h, old: str, new: str = "newpass-123456"):
    return client.put(
        "/api/auth/password",
        json={"old_password": old, "new_password": new},
        headers=h,
    )


def test_01_old_password_failures_lock_out():
    h, _uid = make_user(_tag("pwd"))
    for i in range(5):
        r = _change(h, "definitely-wrong")
        assert r.status_code == 401, (i, r.text)
    r = _change(h, "definitely-wrong")
    assert r.status_code == 429, r.text
    assert "5 分钟" in r.json()["detail"], r.json()
    # 锁定期内即使给对旧密码也一律 429（锁的是入口，不是这次输入）
    r = _change(h, PWD)
    assert r.status_code == 429, r.text


def test_02_lock_is_per_user():
    locked_h, _ = make_user(_tag("a"))
    other_h, _ = make_user(_tag("b"))
    for _ in range(5):
        _change(locked_h, "definitely-wrong")
    assert _change(locked_h, PWD).status_code == 429
    # 另一个用户不受影响
    r = _change(other_h, PWD, "newpass-abcdef")
    assert r.status_code == 200, r.text


def test_03_login_timing_aligned_for_unknown_user():
    name = _tag("u")
    make_user(name)
    login_limiter.reset()
    login_account_limiter.reset()

    def _attempt(username: str) -> float:
        login_limiter.reset()
        login_account_limiter.reset()
        t0 = time.perf_counter()
        r = client.post(
            "/api/auth/login",
            data={"username": username, "password": "definitely-wrong"},
        )
        dt = time.perf_counter() - t0
        assert r.status_code == 401, r.text
        return dt

    known = sorted(_attempt(name) for _ in range(3))[1]
    unknown = sorted(_attempt(_tag("nobody")) for _ in range(3))[1]
    # 宽松阈值：CI 抖动 + bcrypt 单次成本 ~100ms；不跑占位哈希时差值会是整份 bcrypt 时间
    assert abs(known - unknown) < 0.15, (known, unknown)
