"""图书查询运行时：设置、缓存、单飞与 8s 总预算的纯业务模块。

不含 FastAPI——HTTP 路由层在 server/app/routers/books.py。本模块由独立
booksvc 的 main.py 改造而来，业务逻辑（源链、合并、缓存隔离、配额）保持一致。
"""

from __future__ import annotations

import asyncio
import time
from datetime import datetime, timezone
from typing import Any, Awaitable, Callable, Mapping

import httpx

from . import config, cover as cover_mod, isbn as isbn_mod, sources, store as store_mod
from .request_config import SourceConfig, parse_source_config
from .schemas import BookCandidate, BookRecord, lookup_miss

TOTAL_BUDGET = 8.0
TTL_FOUND = 30 * 24 * 3600
TTL_MISS = 24 * 3600


class QuotaExceeded(Exception):
    """当日图书上游配额用尽（v1.13.11 第 13 项：search / subject 也计入配额）。

    路由层捕获后转 429；lookup 保持原有「返回 quota miss 报文」口径不变。
    """

settings = config.load_settings()
store = store_mod.BookStore(settings.db_path)
covers = cover_mod.LocalCoverStore(settings.covers_dir)

_client: httpx.AsyncClient | None = None
_locks: dict[str, asyncio.Lock] = {}
_guard = asyncio.Lock()


async def init() -> None:
    """主服务 lifespan 启动时调用：建目录、建表、开 HTTP 客户端。"""
    global _client
    settings.data_dir.mkdir(parents=True, exist_ok=True)
    covers.ensure_dir()
    await store.init_schema()
    _client = httpx.AsyncClient(
        # v1.13.8 §7.2-5：忽略环境代理，防 NO_PROXY 含括号 IPv6 拖垮 lifespan
        trust_env=False,
        follow_redirects=True,
        limits=httpx.Limits(max_connections=20),
        headers={"User-Agent": "TidyBookSvc/0.1 (mailto:tidy@localhost)"},
    )


async def shutdown() -> None:
    global _client
    if _client is not None:
        await _client.aclose()
    _client = None


def health() -> dict[str, Any]:
    # 主服务自身 /api/health 只有 {"status": "ok"}；`offline` 字段用于
    # CI smoke 区分图书子服务是否处于离线模式。
    return {"status": "ok", "offline": settings.offline}


def _http() -> httpx.AsyncClient:
    if _client is None:
        raise RuntimeError("HTTP client is not ready")
    return _client


async def bounded(
    factory: Callable[[float], Awaitable[Any]], cap: float, deadline: float
) -> Any:
    left = deadline - time.monotonic()
    if left <= 0.3:
        return None
    budget = min(cap, left - 0.15)
    try:
        # wait_for is 0.15s looser than httpx so httpx raises its own
        # TimeoutException instead of being cancelled by us.
        return await asyncio.wait_for(factory(budget), timeout=budget + 0.15)
    except (asyncio.TimeoutError, httpx.TimeoutException):
        return None


async def _get_lock(key: str) -> asyncio.Lock:
    async with _guard:
        return _locks.setdefault(key, asyncio.Lock())


async def _release_lock(key: str, lock: asyncio.Lock) -> None:
    if not lock.locked():
        async with _guard:
            _locks.pop(key, None)


async def _source_chain(
    code: str, cfg: SourceConfig
) -> list[tuple[str, float, Callable[[float], Awaitable[Any]]]]:
    """Build the lookup chain from per-request config (App header or env fallback)."""
    client = _http()
    chain: list[tuple[str, float, Callable[[float], Awaitable[Any]]]] = []
    if cfg.enabled.get("douban", True):
        chain.append(
            ("douban", 4.0, lambda t: sources.lookup_douban(client, code, t))
        )
    if cfg.enabled.get("showapi") and cfg.showapi_appid and cfg.showapi_secret:
        chain.append(
            (
                "showapi",
                3.0,
                lambda t: sources.lookup_showapi(
                    client, code, cfg.showapi_appid, cfg.showapi_secret, t
                ),
            )
        )
    if cfg.enabled.get("isbnwork") and cfg.isbnwork_key:
        chain.append(
            ("isbnwork", 2.5, lambda t: sources.lookup_isbnwork(client, code, cfg.isbnwork_key, t))
        )
    if cfg.enabled.get("juhe") and cfg.juhe_key:
        chain.append(
            ("juhe", 2.5, lambda t: sources.lookup_juhe(client, code, cfg.juhe_key, t))
        )
    # Keyless Google is always 429 - skip it entirely unless a key is configured.
    if cfg.enabled.get("google") and cfg.google_key:
        chain.append(
            ("google", 2.0, lambda t: sources.lookup_google(client, code, cfg.google_key, t))
        )
    if cfg.enabled.get("openlibrary", True):
        chain.append(
            ("openlibrary", 3.0, lambda t: sources.lookup_openlibrary(client, code, t))
        )
    return chain


def _record_from_merged(code: str, merged: dict[str, Any]) -> BookRecord:
    return BookRecord(
        isbn=code,
        title=str(merged.get("title") or ""),
        authors=[str(a) for a in (merged.get("authors") or []) if str(a)],
        publisher=str(merged.get("publisher") or ""),
        publish_date=str(merged.get("publish_date") or ""),
        pages=str(merged.get("pages") or ""),
        price=str(merged.get("price") or ""),
        intro=str(merged.get("intro") or ""),
        subcategory=str(merged.get("subcategory") or ""),
        sources=list(merged.get("sources") or []),
        fetched_at=int(time.time()),
    )


def _rewrite_cover_path(payload: dict[str, Any]) -> dict[str, Any]:
    """封面相对路径改到主服务鉴权路由下。

    独立 booksvc 时代是 /covers/<name>（无鉴权）；并入主服务后所有图片都走
    JWT，App 用 serverUrl 拼 /api/books/covers/<name> 并带 token 下载。
    """
    cover = payload.get("cover")
    if isinstance(cover, str) and cover.startswith("/covers/"):
        payload["cover"] = "/api/books/covers/" + cover[len("/covers/"):]
    return payload


def cover_file(name: str):
    """Resolve a cover name to a local path, or None when invalid/missing."""
    try:
        path = covers.resolve(name)
    except ValueError:
        return None
    if not path.is_file():
        return None
    return path


async def _consume_quota() -> None:
    """占用一次当日上游配额；超限抛 [QuotaExceeded]（口径一律以服务端 env 为准）。"""
    day = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    count = await store.bump_quota(day)
    if count > settings.daily_limit:
        raise QuotaExceeded(f"daily quota exceeded: {settings.daily_limit}")


async def lookup(
    headers: Mapping[str, str], isbn: str, refresh: str = "0"
) -> dict[str, Any]:
    code = isbn_mod.normalize_isbn(isbn)
    if not isbn_mod.is_valid_isbn13(code):
        raise ValueError("invalid ISBN-13")

    cfg = parse_source_config(headers, settings)
    want_refresh = refresh.strip().lower() not in ("", "0", "false", "no", "off")
    # Cache is isolated per enabled-source combination: switching sources in the
    # App must not serve a stale record produced by a different source set.
    active = ",".join(
        name for name in sorted(cfg.enabled) if cfg.enabled[name]
    )
    key = f"{code}:{active}" if active != "douban,openlibrary" else code
    lock = await _get_lock(key)
    try:
        async with lock:
            if not want_refresh:
                cached = await store.get(key, TTL_FOUND, TTL_MISS)
                if cached is not None:
                    cached["cached"] = True
                    return _rewrite_cover_path(cached)

            if settings.offline:
                return lookup_miss(code, "offline")

            day = datetime.now(timezone.utc).strftime("%Y-%m-%d")
            count = await store.bump_quota(day)
            # App 经 X-Book-Config 下发的每日配额只能下调、不能上调（v1.13.11 第 13 项）：
            # 取 min(客户端值, 服务端 env)，防止改包把配额顶到 100000 刷爆上游额度。
            limit = settings.daily_limit
            if cfg.daily_limit is not None:
                limit = min(cfg.daily_limit, limit)
            if count > limit:
                return lookup_miss(code, "quota")

            deadline = time.monotonic() + TOTAL_BUDGET
            merged: dict[str, Any] = {}
            # v1.13.9 第 13 项：初始值必须为 True（v1.13.8 写反为 False 且循环内无置 True
            # 分支 → all_definite 恒假，TTL_MISS 24h 负缓存从未写入，未收录图书每次全链打上游）。
            # 任一源超时（result is None）或 definite=False 时置 False，不写负缓存。
            all_definite = True
            for _name, cap, factory in await _source_chain(code, cfg):
                result = await bounded(factory, cap, deadline)
                if result is None:
                    all_definite = False
                    continue
                record, definite = result
                if not definite:
                    all_definite = False
                if record:
                    sources._merge_into(merged, record)
                if merged.get("title") and len(merged.get("sources") or []) >= 2:
                    break

            if merged.get("title"):
                record_obj = _record_from_merged(code, merged)
                cover_url = str(merged.get("cover_url") or "")
                if cover_url and deadline - time.monotonic() >= 1.5:
                    record_obj.cover = await covers.save_from_url(
                        _http(),
                        cover_url,
                        min(2.0, max(0.2, deadline - time.monotonic() - 0.2)),
                        referer=str(merged.get("cover_referer") or ""),
                    )
                payload = record_obj.to_dict()
                await store.put(key, payload, True)
                return _rewrite_cover_path(payload)

            miss = lookup_miss(code, "not_found")
            # A timeout / 5xx / 429 must never poison the 24h negative cache.
            if all_definite:
                await store.put(key, miss, False)
            return miss
    finally:
        await _release_lock(key, lock)


async def search(
    headers: Mapping[str, str], q: str = "", limit: str = "20"
) -> dict[str, Any]:
    try:
        size = max(1, min(int((limit or "20").strip()), 50))
    except ValueError:
        size = 20
    query = (q or "").strip()
    if not query:
        return {"items": []}
    cfg = parse_source_config(headers, settings)
    # Search is Douban-only; if the App disables Douban there is nothing to query.
    if not cfg.enabled.get("douban", True):
        return {"items": []}
    # v1.13.11 第 13 项：搜索此前完全不计配额（改包可无限刷上游），补服务端日配额。
    await _consume_quota()
    items = await sources.search_douban(_http(), query, size, 4.0)
    return {"items": [BookCandidate(**item).to_dict() for item in items]}


async def subject(subject_id: str) -> dict[str, Any] | None:
    key = f"subj:{subject_id}"
    cached = await store.get(key, TTL_FOUND, TTL_MISS)
    if cached is not None:
        cached["cached"] = True
        return _rewrite_cover_path(cached)

    if settings.offline:
        return lookup_miss("", "offline")

    # v1.13.11 第 13 项：命中缓存不计配额，真正打上游前才占用一次。
    await _consume_quota()
    deadline = time.monotonic() + TOTAL_BUDGET
    result = await bounded(
        lambda t: sources.fetch_douban_subject(_http(), subject_id, t), 4.0, deadline
    )
    if not result or not result[0]:
        return None
    merged: dict[str, Any] = {}
    sources._merge_into(merged, result[0])
    record_obj = _record_from_merged("", merged)
    cover_url = str(merged.get("cover_url") or "")
    if cover_url and deadline - time.monotonic() >= 1.5:
        record_obj.cover = await covers.save_from_url(
            _http(),
            cover_url,
            min(2.0, max(0.2, deadline - time.monotonic() - 0.2)),
            referer=str(merged.get("cover_referer") or ""),
        )
    payload = record_obj.to_dict()
    await store.put(key, payload, True)
    return _rewrite_cover_path(payload)
