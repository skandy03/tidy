"""Cover download and safe local storage.

A cover is saved only when both Content-Type and magic bytes look like an image;
Douban returns HTML with 404/418 and that must never be stored as .jpg.

v1.13.12 第 3 项（F2 剩余）：
- 单次上限 5MB（Content-Length 预检 + 流式累计，超限即中止不落盘）
- 仅放行 https 公网地址；重定向改为手动逐跳（最多 3 跳），每跳重新校验主机，
  防 302 跳内网/回环
- WebP 须 RIFF....WEBP 才认（原实现只要 RIFF 前缀即放行）；按真实格式落
  .jpg / .png / .webp，resolve 同步放宽
"""

from __future__ import annotations

import asyncio
import ipaddress
import re
import socket
import uuid
from pathlib import Path
from urllib.parse import urlsplit

import httpx

from ..net_guard import pinned_async_transport

_NAME_RE = re.compile(r"^[0-9a-f-]{36}\.(jpg|png|webp)$")
_DEFAULT_REFERER = "https://m.douban.com/"
_DEFAULT_UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15"

# v1.13.12 第 3 项：封面单次下载上限与重定向跳数上限
MAX_COVER_BYTES = 5 * 1024 * 1024
MAX_COVER_REDIRECTS = 3

_LOCAL_HOST_SUFFIXES = (".local", ".localhost", ".internal", ".lan")
_LOCAL_HOSTS = {"localhost", "localhost.localdomain", "ip6-localhost", "0.0.0.0", "::", "::1"}
_REDIRECT_STATUSES = (301, 302, 303, 307, 308)


def _ip_blocked(ip) -> bool:
    return bool(
        ip.is_private
        or ip.is_loopback
        or ip.is_link_local
        or ip.is_reserved
        or ip.is_multicast
        or ip.is_unspecified
    )


def _check_and_resolve(url: str) -> list[str] | None:
    """校验封面 URL 并一次性返回已验 IP；None = 拒绝下载（v1.14.0 S2）。"""
    parts = urlsplit(url or "")
    if parts.scheme != "https" or not parts.hostname or parts.username or parts.password:
        return None
    host = parts.hostname.strip().lower()
    if host in _LOCAL_HOSTS or host.endswith(_LOCAL_HOST_SUFFIXES):
        return None
    try:
        literal = ipaddress.ip_address(host)
    except ValueError:
        literal = None
    if literal is not None:
        return None if _ip_blocked(literal) else [str(literal)]
    try:
        infos = socket.getaddrinfo(host, None)
    except OSError:
        # 解析失败按不可信处理：封面是可放弃的附件，宁可缺图也不冒险直连
        return None
    pinned: list[str] = []
    for info in infos:
        try:
            ip = ipaddress.ip_address(str(info[4][0]).split("%")[0])
        except (ValueError, IndexError):
            continue
        if _ip_blocked(ip):
            return None
        value = str(ip)
        if value not in pinned:
            pinned.append(value)
    return pinned


def cover_url_blocked(url: str) -> bool:
    """True = 拒绝下载：非 https / 本地主机名 / 内网回环字面量 / 域名解析到内网。"""
    return _check_and_resolve(url) is None


def detect_image_ext(data: bytes) -> str | None:
    """按真实魔数识别图片格式；RIFF 仅当第 9~12 字节为 WEBP 才认。"""
    if data.startswith(b"\xff\xd8\xff"):
        return "jpg"
    if data.startswith(b"\x89PNG\r\n\x1a\n"):
        return "png"
    if len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "webp"
    return None


def _pinned_client_for(
    client: httpx.AsyncClient, url: str, ips: list[str]
) -> tuple[httpx.AsyncClient, bool]:
    """真实网络客户端绑定已验 IP；MockTransport 测试客户端原样返回。"""
    if not ips or isinstance(getattr(client, "_transport", None), httpx.MockTransport):
        return client, False
    host = (urlsplit(url).hostname or "").lower()
    return httpx.AsyncClient(
        transport=pinned_async_transport(host, ips),
        timeout=client.timeout,
        follow_redirects=False,
    ), True


class LocalCoverStore:
    def __init__(self, covers_dir: Path):
        self.covers_dir = Path(covers_dir)

    def ensure_dir(self) -> None:
        self.covers_dir.mkdir(parents=True, exist_ok=True)

    async def _fetch(
        self,
        client: httpx.AsyncClient,
        url: str,
        timeout: float,
        referer: str,
    ) -> tuple[bytes, str] | None:
        """逐跳校验 + 流式下载；返回 (data, ext)，任一环节不合规则返回 None。"""
        headers = {"Referer": referer or _DEFAULT_REFERER, "User-Agent": _DEFAULT_UA}
        current = url
        for _ in range(MAX_COVER_REDIRECTS + 1):
            # 逐跳重验并把已验 IP 绑定到该跳 TCP 建连，防 DNS Rebinding/TOCTOU
            pinned_ips = _check_and_resolve(current)
            if pinned_ips is None:
                return None
            hop_client, owned = _pinned_client_for(client, current, pinned_ips)
            try:
                async with hop_client.stream(
                    "GET",
                    current,
                    headers=headers,
                    timeout=timeout,
                    follow_redirects=False,
                ) as resp:
                    if resp.status_code in _REDIRECT_STATUSES:
                        location = resp.headers.get("location")
                        if not location:
                            return None
                        # 相对 Location 按当前跳的 URL 解析；下一轮循环重新校验主机
                        current = str(resp.url.join(location))
                        continue
                    if resp.status_code != 200:
                        return None
                    content_type = resp.headers.get("content-type", "").lower()
                    if not content_type.startswith("image/"):
                        return None
                    declared = resp.headers.get("content-length", "")
                    if declared.isdigit() and int(declared) > MAX_COVER_BYTES:
                        return None
                    buf = bytearray()
                    async for chunk in resp.aiter_bytes():
                        buf.extend(chunk)
                        if len(buf) > MAX_COVER_BYTES:
                            return None
            except Exception:
                return None
            finally:
                if owned:
                    await hop_client.aclose()
            data = bytes(buf)
            ext = detect_image_ext(data)
            if ext is None:
                return None
            return data, ext
        return None

    async def save_from_url(
        self,
        client: httpx.AsyncClient,
        url: str,
        timeout: float,
        referer: str = _DEFAULT_REFERER,
    ) -> str | None:
        if not url:
            return None
        fetched = await self._fetch(client, url, timeout, referer)
        if fetched is None:
            return None
        data, ext = fetched
        name = f"{uuid.uuid4()}.{ext}"
        path = self.covers_dir / name
        await asyncio.to_thread(path.write_bytes, data)
        return f"/covers/{name}"

    def resolve(self, name: str) -> Path:
        if not _NAME_RE.fullmatch(name or ""):
            raise ValueError("invalid cover name")
        base = self.covers_dir.resolve()
        target = (base / name).resolve()
        if target.parent != base:
            raise ValueError("invalid cover path")
        return target
