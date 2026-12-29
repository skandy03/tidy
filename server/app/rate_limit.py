"""进程内滑动窗口限速（v6 决策 6）：邀请码校验失败按 IP 锁定。

- 仅单 worker 部署有效（docker-entrypoint.sh 用 --workers 1）；多 worker 需换共享存储
- 重启清零：自托管内网威胁模型下可接受，写进部署注记
- clock/reset 可注入：pytest 不依赖 sleep 即可断言 429
"""
import ipaddress
import os
import ipaddress
import os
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

    # v1.13.7：防内存无界增长，超限时先清过期再逐出最旧 key
    MAX_TRACKED_KEYS = 5000

    def _prune_locked(self, now: float) -> None:
        """清理过期锁与窗口外失败记录（调用方须已持有 _mutex）。"""
        window_start = now - self._lock_secs
        for key in [k for k, until in self._locked_until.items() if until <= now]:
            del self._locked_until[key]
        for key in list(self._failures.keys()):
            fails = [t for t in self._failures[key] if t > window_start]
            if fails:
                self._failures[key] = fails
            else:
                del self._failures[key]
        # v1.14.0 S8：锁定后不再留空失败列表，避免驱逐时空列表触发 ValueError
        for key in [k for k, v in self._failures.items() if not v]:
            del self._failures[key]
        limit = self.MAX_TRACKED_KEYS
        # v1.14.0 S8：容量超限只逐出失败记录，绝不驱逐活跃锁定（防噪声 key 挤掉封禁）
        while len(self._failures) + len(self._locked_until) > limit and self._failures:
            oldest = min(self._failures, key=lambda k: min(self._failures[k]))
            del self._failures[oldest]

    def prune(self) -> None:
        """外部/测试可见的清理入口。"""
        with self._mutex:
            self._prune_locked(self._clock())

    def remaining_lock(self, key: str) -> float:
        """key 当前剩余锁定秒数；未锁定返回 0。"""
        now = self._clock()
        with self._mutex:
            if len(self._failures) + len(self._locked_until) > self.MAX_TRACKED_KEYS:
                self._prune_locked(now)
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
            self._prune_locked(now)
            window_start = now - self._lock_secs
            fails = [t for t in self._failures.get(key, []) if t > window_start]
            fails.append(now)
            self._failures[key] = fails
            if len(fails) >= self._max:
                self._locked_until[key] = now + self._lock_secs
                self._failures.pop(key, None)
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


class DailyCounter:
    """按 UTC 自然日计数的进程内配额（v1.13.11 第 13 项：扫码 proxy 日配额）。

    - 与 FailureLimiter 同假设：单 worker 部署有效（docker-entrypoint 用
      --workers 1），重启清零；
    - clock 可注入，pytest 不依赖 sleep 即可断言跨日重置；
    - 口径用 UTC 日，与 booksvc 的日配额（quota 表按 UTC 日）保持一致。
    """

    def __init__(self, clock=time.time) -> None:
        self._clock = clock
        self._day = ""
        self._count = 0
        self._mutex = threading.Lock()

    @staticmethod
    def _day_of(now: float) -> str:
        return time.strftime("%Y-%m-%d", time.gmtime(now))

    def hit(self) -> int:
        """记一次调用并返回当日累计次数；调用方自行与上限比较。"""
        day = self._day_of(self._clock())
        with self._mutex:
            if day != self._day:
                self._day = day
                self._count = 0
            self._count += 1
            return self._count

    def count(self) -> int:
        """当日累计次数（跨日自动归零）。"""
        day = self._day_of(self._clock())
        with self._mutex:
            return self._count if day == self._day else 0

    def reset(self) -> None:
        """清空全部状态（测试用）。"""
        with self._mutex:
            self._day = ""
            self._count = 0


# 全局实例：邀请码校验限速（/api/auth/join 与 /api/houses/join 共用）
invite_limiter = FailureLimiter(max_failures=5, lock_seconds=300)

# v1.13.6：登录失败限速（/api/auth/login，5 次锁 5 分钟，与 invite_limiter 同假设：单 worker）
login_limiter = FailureLimiter(max_failures=5, lock_seconds=300)

# v1.13.7：账号维度登录限速（同一账号 5 次失败后换 IP 仍锁；文案与 IP 锁完全一致）
login_account_limiter = FailureLimiter(max_failures=5, lock_seconds=300)

# v1.13.10 第 10 项（M-7 切片）：改密旧密码校验限速（按用户维度，独立于登录计数——
# 避免攻击者用登录失败锁住受害者账号，也避免改密爆破污染登录计数）
password_limiter = FailureLimiter(max_failures=5, lock_seconds=300)


def _trust_proxy_enabled() -> bool:
    return os.environ.get("TIDY_TRUST_PROXY", "").strip().lower() in ("1", "true", "yes")


def _trusted_networks() -> list:
    raw = os.environ.get("TIDY_TRUSTED_PROXIES", "127.0.0.1,::1")
    nets = []
    for part in raw.split(","):
        part = part.strip()
        if not part:
            continue
        try:
            nets.append(ipaddress.ip_network(part, strict=False))
        except ValueError:
            continue
    return nets


def _normalize_ip(raw: str) -> str | None:
    """v1.14.0 S8：规范化 IP，IPv4-mapped IPv6 折叠为 IPv4，防绕过可信网络判定。"""
    try:
        addr = ipaddress.ip_address(raw.strip())
    except ValueError:
        return None
    if isinstance(addr, ipaddress.IPv6Address) and addr.ipv4_mapped is not None:
        addr = addr.ipv4_mapped
    return str(addr)


def _ip_in_networks(ip: str, nets: list) -> bool:
    normalized = _normalize_ip(ip)
    if normalized is None:
        return False
    addr = ipaddress.ip_address(normalized)
    for net in nets:
        if net.version == addr.version and addr in net:
            return True
    return False


def client_ip(request: Request) -> str:
    """v1.13.7：取请求来源 IP。

    - 默认（TIDY_TRUST_PROXY 未开启）完全忽略 X-Forwarded-For，直接返回连接 IP，
      直连部署下客户端伪造 XFF 无法绕过限流，也无法栽赃他人 IP；
    - 开启且连接来源在 TIDY_TRUSTED_PROXIES（默认 127.0.0.1,::1）内时，按逗号切分
      X-Forwarded-For 逐段校验，取右起第一个不可信 IP（防链中伪造段）；
      若全部段可信则回退最左可信段；任何解析失败回退连接 IP。
    """
    peer = request.client.host if request.client else "unknown"
    if not _trust_proxy_enabled():
        return peer
    nets = _trusted_networks()
    if not _ip_in_networks(peer, nets):
        return peer
    xff = request.headers.get("x-forwarded-for")
    if not xff:
        return peer
    parts = [p.strip() for p in xff.split(",") if p.strip()]
    if not parts:
        return peer
    valid: list[str] = []
    for p in parts:
        normalized = _normalize_ip(p)
        if normalized is None:
            # v1.14.0 S8：跳过非法段，不再整条 return peer（防垃圾段破坏真实客户端识别）
            continue
        valid.append(normalized)
    if not valid:
        return peer
    for p in reversed(valid):
        if not _ip_in_networks(p, nets):
            return p
    return valid[0]
