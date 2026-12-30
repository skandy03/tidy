# -*- coding: utf-8 -*-
"""v1.13.11 第 13 项（F2 切片）：扫码 / 图书资损与信任面。

- ISBN 清洗收紧（只去空白与连字符）+ ISBN-10 补 mod-11 校验位校验：
  抄错校验位的 10 位串不再被悄悄改写成另一个「合法」ISBN-13；
- 图书 search / subject 计入服务端日配额（超限 429）；lookup 的配额上限
  不再采信客户端 X-Book-Config（只能下调，不能上调）；
- 扫码 proxy 增加 TIDY_BARCODE_DAILY_LIMIT 日配额（默认 200，超限 429）。
"""
import asyncio
import dataclasses

import pytest

from app.booksvc import isbn as isbn_mod
from app.booksvc import runtime
from app.rate_limit import DailyCounter
from app.routers import barcode as bc
from tests.collab_helpers import client, make_user, new_house

ISBN13 = "9780132350884"  # Clean Code，合法 ISBN-13
ISBN10_OK = "0-306-40615-2"  # 合法 ISBN-10 → 9780306406157
ISBN10_BAD = "0-306-40615-3"  # 校验位抄错


class _FakeStore:
    """只关心配额的假 store：bump_quota 固定返回 hits。"""

    def __init__(self, hits: int = 1):
        self.hits = hits
        self.puts: list = []

    async def get(self, key, ttl_found, ttl_miss):
        return None

    async def put(self, key, payload, found):
        self.puts.append((key, payload, found))

    async def bump_quota(self, day):
        return self.hits


def _settings(daily_limit: int):
    return dataclasses.replace(runtime.settings, daily_limit=daily_limit)


def test_01_isbn10_check_digit_is_verified():
    # 合法 ISBN-10 仍按 978 前缀重算为 ISBN-13
    assert isbn_mod.normalize_isbn(ISBN10_OK) == "9780306406157"
    # X 结尾的合法 ISBN-10（0-8044-2957-X）同样通过 mod-11
    converted = isbn_mod.normalize_isbn("0-8044-2957-X")
    assert isbn_mod.is_valid_isbn13(converted), "合法 X 结尾 ISBN-10 应能转成合法 ISBN-13"
    # 校验位抄错：原样返回（不再重算），后续 13 位校验判非法
    wrong = isbn_mod.normalize_isbn(ISBN10_BAD)
    assert wrong == "0306406153"
    assert not isbn_mod.is_valid_isbn13(wrong), "错校验位的 ISBN-10 不得被改写成合法 ISBN-13"


def test_02_clean_only_strips_space_and_hyphen():
    assert isbn_mod.normalize_isbn(" 978-7-115-54654-8 ") == "9787115546548"
    # 字母 / 中文混入不再被「吃掉」：原样带着脏字符返回 → 校验不过
    dirty = isbn_mod.normalize_isbn("ISBN:978-7-115-54654-8 备注")
    assert dirty == "ISBN:9787115546548备注"
    assert not isbn_mod.is_valid_isbn13(dirty)


def test_03_lookup_rejects_bad_isbn10_over_http():
    h, _ = make_user("z61_bad_isbn")
    r = client.get("/api/books/lookup", params={"isbn": "0306406153"}, headers=h)
    assert r.status_code == 400, r.text
    r2 = client.get("/api/books/lookup", params={"isbn": "ISBN:978-7-115-54654-8"}, headers=h)
    assert r2.status_code == 400, r2.text


def test_04_lookup_ignores_client_limit_above_server_cap(monkeypatch):
    """客户端 X-Book-Config 下发 100000 也只能按服务端 2 计。"""
    monkeypatch.setattr(runtime, "settings", _settings(2))
    monkeypatch.setattr(runtime, "store", _FakeStore(hits=3))
    out = asyncio.run(
        runtime.lookup({"X-Book-Config": '{"limit": 100000}'}, ISBN13)
    )
    assert out["found"] is False and out["reason"] == "quota", out


def test_05_lookup_client_limit_below_server_cap_still_honored(monkeypatch):
    """客户端把配额调低（3）时仍以客户端为准（只可下调）。"""
    monkeypatch.setattr(runtime, "settings", _settings(100))
    monkeypatch.setattr(runtime, "store", _FakeStore(hits=5))
    out = asyncio.run(runtime.lookup({"X-Book-Config": '{"limit": 3}'}, ISBN13))
    assert out["found"] is False and out["reason"] == "quota", out


def test_06_search_counts_against_daily_quota(monkeypatch):
    monkeypatch.setattr(runtime, "settings", _settings(2))
    monkeypatch.setattr(runtime, "store", _FakeStore(hits=3))
    with pytest.raises(runtime.QuotaExceeded):
        asyncio.run(runtime.search({}, "python", "20"))

    h, _ = make_user("z61_search_quota")
    r = client.get("/api/books/search", params={"q": "python"}, headers=h)
    assert r.status_code == 429, r.text


def test_07_subject_counts_against_daily_quota(monkeypatch):
    monkeypatch.setattr(runtime, "settings", _settings(2))
    monkeypatch.setattr(runtime, "store", _FakeStore(hits=3))
    h, _ = make_user("z61_subject_quota")
    r = client.get("/api/books/subject/12345", headers=h)
    assert r.status_code == 429, r.text


def test_08_barcode_proxy_daily_quota(monkeypatch):
    h, _ = make_user("z61_barcode_quota")
    house = new_house(h, "扫码配额家庭")
    r = client.put(
        f"/api/houses/{house}/barcode-config", json={"intl_enabled": True}, headers=h
    )
    assert r.status_code == 200, r.text
    monkeypatch.setenv("TIDY_BARCODE_DAILY_LIMIT", "2")
    monkeypatch.setattr(
        bc, "_run_chain", lambda cfg, code: {"found": True, "source": "off", "name": "X"}
    )
    body = {"house_id": house, "barcode": "6901234567892"}
    for _ in range(2):
        ok = client.post("/api/barcode/proxy", json=body, headers=h)
        assert ok.status_code == 200, ok.text
    over = client.post("/api/barcode/proxy", json=body, headers=h)
    assert over.status_code == 429, over.text
    assert "上限" in over.json()["detail"]


def test_09_barcode_daily_limit_defaults(monkeypatch):
    monkeypatch.delenv("TIDY_BARCODE_DAILY_LIMIT", raising=False)
    assert bc.barcode_daily_limit() == 200
    monkeypatch.setenv("TIDY_BARCODE_DAILY_LIMIT", "abc")
    assert bc.barcode_daily_limit() == 200
    monkeypatch.setenv("TIDY_BARCODE_DAILY_LIMIT", "0")
    assert bc.barcode_daily_limit() == 200
    monkeypatch.setenv("TIDY_BARCODE_DAILY_LIMIT", "50")
    assert bc.barcode_daily_limit() == 50


def test_10_daily_counter_rolls_over_by_utc_day():
    now = [1_700_000_000.0]
    counter = DailyCounter(clock=lambda: now[0])
    assert counter.hit() == 1 and counter.hit() == 2
    assert counter.count() == 2
    now[0] += 86400 * 2
    assert counter.count() == 0, "跨 UTC 日应自动归零"
    assert counter.hit() == 1
