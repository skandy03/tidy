# -*- coding: utf-8 -*-
"""v1.13.9 第 13 项：booksvc 24h 负缓存修复（runtime.all_definite 初始值写反）。

- 全源 definite miss → 写 TTL_MISS 负缓存，二次查询直接命中 cached=True；
- 任一源超时（result None）→ 不写负缓存，避免把临时故障固化为「查无此书」。
"""
import asyncio

from app.booksvc import runtime

ISBN = "9780132350884"  # Clean Code，合法 ISBN-13


class _FakeStore:
    def __init__(self):
        self.data: dict = {}
        self.puts: list = []

    async def get(self, key, ttl_found, ttl_miss):
        return self.data.get(key)

    async def put(self, key, payload, found):
        self.puts.append((key, payload, found))
        self.data[key] = payload

    async def bump_quota(self, day):
        return 1


def _patch(monkeypatch, store, results):
    monkeypatch.setattr(runtime, "store", store)

    async def _chain(code, cfg):
        async def _factory(budget, payload=results):
            return payload

        return [("fake", 1.0, _factory)]

    monkeypatch.setattr(runtime, "_source_chain", _chain)


def test_01_definite_miss_writes_negative_cache(monkeypatch):
    store = _FakeStore()
    _patch(monkeypatch, store, (None, True))  # 源明确「没有这本书」
    out = asyncio.run(runtime.lookup({}, ISBN))
    assert out["found"] is False
    assert len(store.puts) == 1 and store.puts[0][2] is False, "definite miss 未写负缓存"

    out2 = asyncio.run(runtime.lookup({}, ISBN))
    assert out2.get("cached") is True, "负缓存未命中（TTL_MISS 失效）"


def test_02_timeout_does_not_write_negative_cache(monkeypatch):
    store = _FakeStore()
    _patch(monkeypatch, store, None)  # bounded 超时 → result None
    out = asyncio.run(runtime.lookup({}, ISBN))
    assert out["found"] is False
    assert store.puts == [], "源超时不得写负缓存"
