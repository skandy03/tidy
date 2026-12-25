"""进程内滑动窗口限速（v6 决策 6）：邀请码校验失败按 IP 锁定。

- 仅单 worker 部署有效（docker-entrypoint.sh 用 --workers 1）；多 worker 需换共享存储
- 重启清零：自托管内网威胁模型下可接受，写进部署注记
- clock/reset 可注入：pytest 不依赖 sleep 即可断言 429
"""
import threading
import time

from fastapi import Request


class FailureLimiter:
    """连续失败 N 次锁 M 秒；成功校验可显式 clear。"""

    def __init__(
        self,
        max_failures: int = 5,
        lock_seconds: int = 300,
        clock=time.time,
    ) -> None:
        self._max = max_failures
        self._lock_secs = lock_seconds
        self._clock = clock
        self._failures: dict[str, list[float]] = {}
        self._locked_until: dict[str, float] = {}
        self._mutex = threading.Lock()

    def remaining_lock(self, key: str) -> float:
        """key 当前剩余锁定秒数；未锁定返回 0。"""
        now = self._clock()
        with self._mutex:
            until = self._locked_until.get(key, 0)
            if until <= now:
                return 0
            return until - now

    def record_failure(self, key: str) -> int:
        """记一次失败；返回当前窗口内失败次数（达到 max 即进入锁定）。"""
        now = self._clock()
        with self._mutex:
            if self._locked_until.get(key, 0) > now:
                # 锁定期内继续失败不累计（防无限延长），仅刷新
                return self._max
            window_start = now - self._lock_secs
            fails = [t for t in self._failures.get(key, []) if t > window_start]
            fails.append(now)
            self._failures[key] = fails
            if len(fails) >= self._max:
                self._locked_until[key] = now + self._lock_secs
                self._failures[key] = []
                return self._max
            return len(fails)

    def clear(self, key: str) -> None:
        """校验成功后清除失败记录。"""
        with self._mutex:
            self._failures.pop(key, None)
            self._locked_until.pop(key, None)

    def reset(self) -> None:
        """清空全部状态（测试用）。"""
        with self._mutex:
            self._failures.clear()
            self._locked_until.clear()


# 全局实例：邀请码校验限速（/api/auth/join 与 /api/houses/join 共用）
invite_limiter = FailureLimiter(max_failures=5, lock_seconds=300)

# v1.13.6：登录失败限速（/api/auth/login，5 次锁 5 分钟，与 invite_limiter 同假设：单 worker）
login_limiter = FailureLimiter(max_failures=5, lock_seconds=300)


def client_ip(request: Request) -> str:
    """取请求来源 IP：优先 X-Forwarded-For 首段，回退 request.client.host。"""
    xff = request.headers.get("x-forwarded-for")
    if xff:
        first = xff.split(",", 1)[0].strip()
        if first:
            return first
    return request.client.host if request.client else "unknown"
