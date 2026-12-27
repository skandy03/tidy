"""pytest 环境配置：每个测试会话用独立的临时数据目录。"""
import os
import tempfile

# 必须在导入 app 之前设置（database.py 在 import 时读环境变量建目录/连库）
_TEST_DATA_DIR = tempfile.mkdtemp(prefix="tidy-test-")
os.environ["TIDY_DATA_DIR"] = _TEST_DATA_DIR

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
