"""pytest 环境配置：每个测试会话用独立的临时数据目录。"""
import os
import socket as _socket
import tempfile

# 必须在导入 app 之前设置（database.py 在 import 时读环境变量建目录/连库）
_TEST_DATA_DIR = tempfile.mkdtemp(prefix="tidy-test-")
os.environ["TIDY_DATA_DIR"] = _TEST_DATA_DIR

# v1.13.13 测试提速：bcrypt 默认 12 轮单次约 239ms，全量 411 用例反复建用户/登录
# 产生约 160s 纯哈希开销（实测 258.7s → 96.3s，结果完全一致）。仅在测试进程内
# 降到 4 轮；生产 app/auth.py 不走此处，仍保持默认强度。TIDY_TEST_BCRYPT_ROUNDS
# 可按需覆盖，设为 0 则维持默认轮次。
import bcrypt  # noqa: E402

_TEST_BCRYPT_ROUNDS = int(os.environ.get("TIDY_TEST_BCRYPT_ROUNDS", "4"))
if _TEST_BCRYPT_ROUNDS > 0:
    _orig_gensalt = bcrypt.gensalt
    bcrypt.gensalt = lambda rounds=_TEST_BCRYPT_ROUNDS, **kwargs: _orig_gensalt(  # noqa: E731
        rounds=_TEST_BCRYPT_ROUNDS, **kwargs
    )

# v1.13.9 第 2 项：实例管理员闸（GC / 全局字典写）在测试里默认放行全员——
# 用例用户直插 User 表、共享会话库，无法依赖「最早注册屋主」回退；
# 专测闸本身的 test_z42 会用 monkeypatch 改写/删除本变量。
os.environ.setdefault("TIDY_ADMIN_USERNAMES", "*")

# v1.11.7 P2-7：每用例前后自动清进程内限速器状态，消除用例顺序耦合。
# 此前靠 test_z3_membership / test_v190_ai 各自显式 reset，新增用例若不 reset 会被
# 前序用例的失败计数污染（如邀请码/代理失败后锁 5 分钟）。autouse 全局兜底。
import pytest  # noqa: E402
from app.rate_limit import (  # noqa: E402
    invite_limiter,
    login_account_limiter,
    login_limiter,
    password_limiter,
)
from app.routers.ai import proxy_limiter  # noqa: E402
from app.routers.barcode import barcode_daily, barcode_limiter  # noqa: E402


@pytest.fixture(autouse=True)
def _reset_rate_limiters():
    invite_limiter.reset()
    login_limiter.reset()
    login_account_limiter.reset()
    password_limiter.reset()
    proxy_limiter.reset()
    barcode_limiter.reset()
    barcode_daily.reset()
    yield
    invite_limiter.reset()
    login_limiter.reset()
    login_account_limiter.reset()
    password_limiter.reset()
    proxy_limiter.reset()
    barcode_limiter.reset()
    barcode_daily.reset()

# v1.15.4 A7：AI 上游校验改为 DNS fail-closed 后，用例里写死的 api.example.com
# 在无外网/代理环境解析失败会直接 400。此处会话级兜底：真实解析失败时回退公网 IP，
# 真实可解析的 host（localhost / 127.0.0.1 等）仍走原逻辑，SSRF 专测自 patch 的用例不受影响。
_ORIG_GETADDRINFO = _socket.getaddrinfo


def _dns_fallback(host, *args, **kwargs):
    try:
        return _ORIG_GETADDRINFO(host, *args, **kwargs)
    except OSError:
        return [(_socket.AF_INET, _socket.SOCK_STREAM, 6, "", ("93.184.216.34", 0))]


@pytest.fixture(autouse=True, scope="session")
def _dns_fallback_for_ai_tests():
    mp = pytest.MonkeyPatch()
    mp.setattr(_socket, "getaddrinfo", _dns_fallback)
    yield
    mp.undo()
