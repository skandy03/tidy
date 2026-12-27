# -*- coding: utf-8 -*-
"""v1.13.12 第 3 项：图书封面下载守卫（大小上限 / 重定向逐跳 / WebP 魔数 / 扩展名）。"""
import asyncio
import socket

import httpx
import pytest

from app.booksvc import cover as cover_mod
from app.booksvc.cover import LocalCoverStore

_PNG = b"\x89PNG\r\n\x1a\n" + b"\x00" * 32
_WEBP = b"RIFF" + b"\x24\x00\x00\x00" + b"WEBP" + b"VP8 " + b"\x00" * 16
_JPG = b"\xff\xd8\xff\xe0" + b"\x00" * 32


class _Chunks(httpx.AsyncByteStream):
    """无 Content-Length 的分块响应，用于验证流式累计上限。"""

    def __init__(self, chunks):
        self._chunks = chunks

    async def __aiter__(self):
        for c in self._chunks:
            yield c

    async def aclose(self):
        return None


def _run(handler, store, url, timeout=2.0):
    """用 MockTransport 跑一次 save_from_url（客户端跟随重定向开启，与运行时一致）。"""
    seen = []

    def wrapped(request):
        seen.append(str(request.url))
        return handler(request)

    async def go():
        client = httpx.AsyncClient(
            transport=httpx.MockTransport(wrapped), follow_redirects=True
        )
        try:
            return await store.save_from_url(client, url, timeout)
        finally:
            await client.aclose()

    return asyncio.run(go()), seen


def _public_dns(monkeypatch):
    monkeypatch.setattr(
        cover_mod.socket,
        "getaddrinfo",
        lambda *a, **kw: [
            (socket.AF_INET, socket.SOCK_STREAM, 6, "", ("93.184.216.34", 0))
        ],
    )


def test_01_size_cap_by_content_length_and_streaming(tmp_path, monkeypatch):
    _public_dns(monkeypatch)
    store = LocalCoverStore(tmp_path)
    url = "https://img.example.com/cover.jpg"

    # Content-Length 预检：声明超限直接拒，body 一次都不读
    read = {"n": 0}

    class _Counting(httpx.AsyncByteStream):
        async def __aiter__(self):
            read["n"] += 1
            yield _JPG

        async def aclose(self):
            return None

    def big_header(request):
        return httpx.Response(
            200,
            headers={
                "content-type": "image/jpeg",
                "content-length": str(cover_mod.MAX_COVER_BYTES + 1),
            },
            stream=_Counting(),
        )

    got, _ = _run(big_header, store, url)
    assert got is None
    assert read["n"] == 0
    assert list(tmp_path.iterdir()) == []

    # 无 Content-Length：流式累计超限即中止
    def big_stream(request):
        chunk = b"\xff\xd8\xff" + b"\x00" * (1024 * 1024)
        return httpx.Response(
            200,
            headers={"content-type": "image/jpeg"},
            stream=_Chunks([chunk] * 6),
        )

    got, _ = _run(big_stream, store, url)
    assert got is None
    assert list(tmp_path.iterdir()) == []


def test_02_redirect_to_private_host_blocked(tmp_path, monkeypatch):
    _public_dns(monkeypatch)
    store = LocalCoverStore(tmp_path)

    def handler(request):
        return httpx.Response(
            302, headers={"location": "https://127.0.0.1/evil.png"}
        )

    got, seen = _run(handler, store, "https://img.example.com/cover.jpg")
    assert got is None
    assert list(tmp_path.iterdir()) == []
    # 第二跳内网地址被拦下，根本没有发出请求
    assert seen == ["https://img.example.com/cover.jpg"]


def test_03_redirect_loop_capped(tmp_path, monkeypatch):
    _public_dns(monkeypatch)
    store = LocalCoverStore(tmp_path)
    n = {"i": 0}

    def handler(request):
        n["i"] += 1
        return httpx.Response(
            302, headers={"location": f"https://img.example.com/hop{n['i']}.jpg"}
        )

    got, seen = _run(handler, store, "https://img.example.com/start.jpg")
    assert got is None
    assert len(seen) == cover_mod.MAX_COVER_REDIRECTS + 1


def test_04_fake_riff_and_non_image_rejected(tmp_path, monkeypatch):
    _public_dns(monkeypatch)
    store = LocalCoverStore(tmp_path)
    url = "https://img.example.com/cover.jpg"

    # RIFF 但非 WEBP（如 AVI）→ 拒绝
    def riff_avi(request):
        return httpx.Response(
            200,
            headers={"content-type": "image/webp"},
            content=b"RIFF\x24\x00\x00\x00AVI " + b"\x00" * 16,
        )

    got, _ = _run(riff_avi, store, url)
    assert got is None

    # HTML 冒充图片（Content-Type 也不对）
    def html(request):
        return httpx.Response(
            200, headers={"content-type": "text/html"}, content=b"<html></html>"
        )

    got, _ = _run(html, store, url)
    assert got is None

    # image/* 但魔数不符
    def bogus(request):
        return httpx.Response(
            200, headers={"content-type": "image/jpeg"}, content=b"not-an-image"
        )

    got, _ = _run(bogus, store, url)
    assert got is None
    assert list(tmp_path.iterdir()) == []


def test_05_real_formats_saved_with_matching_extension(tmp_path, monkeypatch):
    _public_dns(monkeypatch)
    store = LocalCoverStore(tmp_path)
    cases = [
        (_JPG, "image/jpeg", ".jpg"),
        (_PNG, "image/png", ".png"),
        (_WEBP, "image/webp", ".webp"),
    ]
    for body, ctype, ext in cases:
        def handler(request, _b=body, _c=ctype):
            return httpx.Response(200, headers={"content-type": _c}, content=_b)

        got, _ = _run(handler, store, "https://img.example.com/cover")
        assert got is not None, ext
        name = got.rsplit("/", 1)[1]
        assert name.endswith(ext), got
        path = store.resolve(name)  # resolve 同步放宽到 .png/.webp
        assert path.is_file()
        assert path.read_bytes() == body


def test_06_url_guard_blocks_non_https_and_private(tmp_path, monkeypatch):
    store = LocalCoverStore(tmp_path)
    called = []

    def handler(request):
        called.append(str(request.url))
        return httpx.Response(200, headers={"content-type": "image/jpeg"}, content=_JPG)

    # 非 https
    got, seen = _run(handler, store, "http://img.example.com/cover.jpg")
    assert got is None and seen == []

    # 域名解析到内网
    monkeypatch.setattr(
        cover_mod.socket,
        "getaddrinfo",
        lambda *a, **kw: [
            (socket.AF_INET, socket.SOCK_STREAM, 6, "", ("10.1.2.3", 0))
        ],
    )
    got, seen = _run(handler, store, "https://img.example.com/cover.jpg")
    assert got is None and seen == []

    # 解析失败按不可信处理
    def _boom(*a, **kw):
        raise socket.gaierror("dns down")

    monkeypatch.setattr(cover_mod.socket, "getaddrinfo", _boom)
    got, seen = _run(handler, store, "https://img.example.com/cover.jpg")
    assert got is None and seen == []

    # localhost / 链路本地字面量
    for bad in (
        "https://localhost/a.jpg",
        "https://127.0.0.1/a.jpg",
        "https://169.254.169.254/latest/meta-data",
        "https://[::1]/a.jpg",
    ):
        got, seen = _run(handler, store, bad)
        assert got is None and seen == [], bad
    assert called == []


def test_07_resolve_rejects_traversal_and_bad_names(tmp_path):
    store = LocalCoverStore(tmp_path)
    for bad in ("../evil.jpg", "a/b.jpg", "not-a-uuid.jpg", "x" * 36 + ".gif", ""):
        with pytest.raises(ValueError):
            store.resolve(bad)
    # 合法名（三种扩展名）可解析到目录内
    for ext in ("jpg", "png", "webp"):
        name = "123e4567-e89b-12d3-a456-426614174000." + ext
        assert store.resolve(name).parent == tmp_path.resolve()
