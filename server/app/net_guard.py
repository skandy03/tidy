"""v1.14.0 S2：DNS Rebinding / TOCTOU 防护——把已验 IP 绑定到实际 TCP 建连。

httpx/httpcore 默认在建连时自行解析域名；即使此前做过 SSRF 校验，DNS 也可能
在「校验」与「建连」之间改指向内网。把 httpcore 的 network_backend 替换为
「指定 host → 已验 IP」实现后：
- TCP 只连已验 IP（且按顺序尝试，全部失败才抛错）；
- httpcore 上层仍使用原域名做 TLS SNI、证书 hostname 校验与 Host 头。
"""
from __future__ import annotations

import httpcore
import httpx


class _PinnedSyncBackend(httpcore.SyncBackend):
    def __init__(self, host: str, ips: list[str]):
        super().__init__()
        self._host = host.lower()
        self._ips = list(ips)

    def connect_tcp(
        self, host, port, timeout=None, local_address=None, socket_options=None
    ):
        if host.lower() != self._host or not self._ips:
            return super().connect_tcp(
                host, port, timeout=timeout, local_address=local_address,
                socket_options=socket_options,
            )
        last = None
        for ip in self._ips:
            try:
                return super().connect_tcp(
                    ip, port, timeout=timeout, local_address=local_address,
                    socket_options=socket_options,
                )
            except (OSError, httpcore.ConnectError, httpcore.ConnectTimeout) as exc:
                last = exc
        raise last


class _PinnedAsyncBackend(httpcore.AsyncNetworkBackend):
    def __init__(self, host: str, ips: list[str]):
        self._host = host.lower()
        self._ips = list(ips)
        self._inner = httpcore._backends.auto.AutoBackend()

    async def connect_tcp(
        self, host, port, timeout=None, local_address=None, socket_options=None
    ):
        if host.lower() != self._host or not self._ips:
            return await self._inner.connect_tcp(
                host, port, timeout=timeout, local_address=local_address,
                socket_options=socket_options,
            )
        last = None
        for ip in self._ips:
            try:
                return await self._inner.connect_tcp(
                    ip, port, timeout=timeout, local_address=local_address,
                    socket_options=socket_options,
                )
            except (OSError, httpcore.ConnectError, httpcore.ConnectTimeout) as exc:
                last = exc
        raise last

    async def connect_unix_socket(self, path, timeout=None, socket_options=None):
        return await self._inner.connect_unix_socket(
            path, timeout=timeout, socket_options=socket_options
        )

    async def sleep(self, seconds: float) -> None:
        await self._inner.sleep(seconds)


def pinned_sync_transport(host: str, ips: list[str]) -> httpx.HTTPTransport:
    """构造仅向已验 IP 建连的同步 transport（保留 httpx 全部标准行为）。"""
    transport = httpx.HTTPTransport()
    transport._pool._network_backend = _PinnedSyncBackend(host, ips)
    return transport


def pinned_async_transport(host: str, ips: list[str]) -> httpx.AsyncHTTPTransport:
    """构造仅向已验 IP 建连的异步 transport。"""
    transport = httpx.AsyncHTTPTransport()
    transport._pool._network_backend = _PinnedAsyncBackend(host, ips)
    return transport
