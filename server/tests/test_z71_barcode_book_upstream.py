# -*- coding: utf-8 -*-
"""v1.13.13 第 3 项：条码与图书上游信任闸。

- 纯数字 8/12/13 位按 EAN-8 / UPC-A / EAN-13 校验位验真，抄错一位 400；
  含连字符/字母的旧条码与其它长度保持兼容；
- apibyte / rollapi 的 Key 改走请求头（不再拼进 URL query），错误信息仍脱敏；
- _run_chain 整条链总 deadline ≤10s，超时按 miss 快速返回；
- 图书字段长度闸（title/authors/intro 等）+ 路由出口 HTML 转义。
"""
import asyncio
import html
import time
from types import SimpleNamespace

from app.booksvc import runtime
from app.booksvc.schemas import BookCandidate, BookRecord
from app.routers import barcode as bc
from app.routers import books as books_router
from tests.collab_helpers import client, make_user, new_house

GOOD_EAN13 = "6901234567892"  # 校验位 2，合法
BAD_EAN13 = "6901234567890"  # 校验位应为 2
GOOD_EAN8 = "96385074"  # 校验位 4
BAD_EAN8 = "96385075"
GOOD_UPCA = "036000291452"  # 校验位 2
BAD_UPCA = "036000291453"


class _Resp:
    def __init__(self, data=None, status_code=200):
        self._data = data if data is not None else {}
        self.status_code = status_code

    def json(self):
        return self._data


class FakeClient:
    """记录 (url, params, headers, timeout)；sleep>0 时模拟慢上游。"""

    def __init__(self, rules=None, sleep=0.0):
        self.rules = list(rules or [])
        self.calls = []
        self.sleep = sleep

    def get(self, url, params=None, headers=None, timeout=None):
        self.calls.append((url, params or {}, headers or {}, timeout))
        if self.sleep:
            time.sleep(self.sleep)
        for pred, resp in self.rules:
            if pred(url, params or {}, headers or {}):
                if isinstance(resp, BaseException):
                    raise resp
                return resp if isinstance(resp, _Resp) else _Resp(resp)
        return _Resp({"status": 2, "status_verbose": "no result"})

    def close(self):
        pass

    def __enter__(self):
        return self

    def __exit__(self, *args):
        self.close()


def _setup(tag: str):
    h, uid = make_user(f"z71_owner_{tag}")
    house = new_house(h, f"信任闸家庭_{tag}")
    r = client.put(
        f"/api/houses/{house}/barcode-config",
        json={
            "primary": "apizero", "backup": "none",
            "intl_enabled": False, "upc_enabled": False,
            "keys": {"apizero": "K"},
        },
        headers=h,
    )
    assert r.status_code == 200, r.text
    return h, uid, house


def _put(h, house, **kwargs):
    r = client.put(f"/api/houses/{house}/barcode-config", json=kwargs, headers=h)
    assert r.status_code == 200, r.text


def _proxy(h, house, barcode):
    return client.post(
        "/api/barcode/proxy", json={"house_id": house, "barcode": barcode}, headers=h
    )


def test_01_barcode_check_digit_gate(monkeypatch):
    h, _uid, house = _setup("cd")
    fake = FakeClient([(lambda u, p, hd: True, {"code": 0, "data": {"found": False}})])
    monkeypatch.setattr(bc, "_new_client", lambda: fake)

    for good in (GOOD_EAN13, GOOD_EAN8, GOOD_UPCA):
        r = _proxy(h, house, good)
        assert r.status_code == 200, (good, r.text)

    before = len(fake.calls)
    for bad in (BAD_EAN13, BAD_EAN8, BAD_UPCA):
        r = _proxy(h, house, bad)
        assert r.status_code == 400, (bad, r.text)
        assert "校验位" in r.json()["detail"]
    # 非法校验位在打上游之前就被拦下
    assert len(fake.calls) == before

    # 含连字符/字母的旧条码、非 8/12/13 位数字保持兼容
    for legacy in ("ABC-123", "690-1234567892", "1234", "1234567"):
        r = _proxy(h, house, legacy)
        assert r.status_code == 200, (legacy, r.text)

    # 格式闸仍在：过短/非法字符 400
    for malformed in ("ab", "12 34", "6901234567892;"):
        r = _proxy(h, house, malformed)
        assert r.status_code == 400, (malformed, r.text)


def test_02_keys_go_to_headers_not_query(monkeypatch):
    h, _uid, house = _setup("hdr")
    _put(h, house, primary="apibyte", backup="none", intl_enabled=False,
         upc_enabled=False, keys={"apibyte": "SECRET-AB"})
    fake = FakeClient([
        (lambda u, p, hd: "apibyte" in u,
         {"code": 200, "data": {"found": True, "goods_name": "酱油"}}),
    ])
    monkeypatch.setattr(bc, "_new_client", lambda: fake)
    r = _proxy(h, house, GOOD_EAN13)
    assert r.status_code == 200 and r.json()["name"] == "酱油", r.text
    url, params, headers, _timeout = fake.calls[-1]
    assert "SECRET-AB" not in url
    assert "key" not in params and params.get("barcode") == GOOD_EAN13
    assert headers.get("X-API-Key") == "SECRET-AB"

    # rollapi：app_id / app_secret 走请求头
    _put(h, house, primary="rollapi", backup="none", intl_enabled=False,
         upc_enabled=False, keys={"rollapi": "aid,asec"})
    fake = FakeClient([
        (lambda u, p, hd: "mxnzp" in u, {"code": 1, "data": {"goodsName": "卷纸"}}),
    ])
    monkeypatch.setattr(bc, "_new_client", lambda: fake)
    r = _proxy(h, house, GOOD_EAN13)
    assert r.status_code == 200 and r.json()["source"] == "rollapi", r.text
    url, params, headers, _timeout = fake.calls[-1]
    assert params == {"barcode": GOOD_EAN13}
    assert "aid" not in url and "asec" not in url
    assert headers.get("app_id") == "aid" and headers.get("app_secret") == "asec"

    # apibyte 明确拒绝请求头鉴权 → 回退一次旧 query 形态（兼容兜底）
    _put(h, house, primary="apibyte", backup="none", intl_enabled=False,
         upc_enabled=False, keys={"apibyte": "SECRET-AB"})
    fake = FakeClient([
        (lambda u, p, hd: "apibyte" in u and "key" not in p,
         {"code": 401, "msg": "key 无效"}),
        (lambda u, p, hd: "apibyte" in u and p.get("key") == "SECRET-AB",
         {"code": 200, "data": {"found": True, "goods_name": "酱油"}}),
    ])
    monkeypatch.setattr(bc, "_new_client", lambda: fake)
    r = _proxy(h, house, GOOD_EAN13)
    assert r.status_code == 200 and r.json()["name"] == "酱油", r.text
    assert len(fake.calls) == 2 and fake.calls[1][1].get("key") == "SECRET-AB"

    # 脱敏仍覆盖请求头形态下可能回显的 Key
    masked = bc._sanitize("失败 SECRET-AB 与 aid asec", {"keys": {"apibyte": "SECRET-AB",
                                                               "rollapi": "aid,asec"}})
    assert "SECRET-AB" not in masked and "aid" not in masked and "asec" not in masked
    assert "******" in masked


def test_03_chain_total_deadline(monkeypatch):
    assert bc._CHAIN_DEADLINE <= 10.0
    h, _uid, house = _setup("dl")
    _put(h, house, primary="apizero", backup="apizero-pro", intl_enabled=True,
         upc_enabled=True, keys={"apizero": "K1", "apizero-pro": "K2"})
    # 每个上游都慢：0.15s/次，总预算压到 0.5s
    fake = FakeClient(
        [(lambda u, p, hd: True, {"code": 0, "data": {"found": False}})], sleep=0.15
    )
    monkeypatch.setattr(bc, "_new_client", lambda: fake)
    monkeypatch.setattr(bc, "_CHAIN_DEADLINE", 0.5)

    t0 = time.monotonic()
    r = _proxy(h, house, GOOD_EAN13)
    elapsed = time.monotonic() - t0
    assert r.status_code == 200 and r.json()["found"] is False, r.text
    # 不会把 2 国内源 + 4 个 OFF 库 + UPC 串行拖满
    assert elapsed < 1.0, elapsed
    assert 1 <= len(fake.calls) < 6
    # 每次调用的 timeout 都不超过剩余总预算
    assert all(c[3] is not None and 0 < c[3] <= 0.5 for c in fake.calls)

    # 超时按上游失败计数（与其它上游异常一致），不抛 500
    assert bc.barcode_limiter.remaining_lock(_uid) >= 0


def test_04_book_record_field_length_gates():
    rec = BookRecord(
        isbn="9780132350884",
        title="题" * 500,
        authors=[f"作者{i}" + "名" * 200 for i in range(50)],
        publisher="社" * 500,
        publish_date="2020-01-01" * 100,
        pages="1" * 500,
        price="9" * 500,
        intro="序" * 30000,
        subcategory="分" * 500,
    )
    d = rec.to_dict()
    assert "fetched_at" not in d
    assert len(d["title"]) == 200
    assert len(d["authors"]) == 20 and all(len(a) == 100 for a in d["authors"])
    assert len(d["intro"]) == 20000
    for key in ("publisher", "publish_date", "pages", "price", "subcategory"):
        assert len(d[key]) == 200, key

    # 正常长度的字段原样保留
    ok = BookRecord(title="小王子", authors=["圣埃克苏佩里"], intro="短序").to_dict()
    assert ok["title"] == "小王子" and ok["authors"] == ["圣埃克苏佩里"] and ok["intro"] == "短序"

    cand = BookCandidate(
        subject_id="s" * 200, title="t" * 500, subtitle="st" * 500,
        cover_url="https://img.example.com/" + "x" * 600,
    ).to_dict()
    assert len(cand["title"]) == 200 and len(cand["subtitle"]) == 200
    assert len(cand["cover_url"]) == 500


def test_05_books_router_escapes_html(monkeypatch):
    evil = '<script>alert("x")</script> & "q"'
    escaped = html.escape(evil, quote=True)
    payload = {
        "found": True, "isbn": "9780132350884", "title": evil, "authors": [evil],
        "intro": evil, "cached": False, "cover": "/api/books/covers/abc.jpg",
    }

    async def _lookup(headers, isbn, refresh="0"):
        return dict(payload)

    async def _search(headers, q="", limit="20"):
        return {"items": [{"subject_id": "1", "title": evil, "subtitle": evil,
                           "cover_url": "https://x/y.jpg"}]}

    async def _subject(subject_id):
        return dict(payload)

    monkeypatch.setattr(runtime, "lookup", _lookup)
    monkeypatch.setattr(runtime, "search", _search)
    monkeypatch.setattr(runtime, "subject", _subject)

    req = SimpleNamespace(headers={})
    out = asyncio.run(
        books_router.lookup(request=req, isbn="9780132350884", refresh="0", user=None)
    )
    assert "<script>" not in out["title"] and "&lt;script&gt;" in out["title"]
    assert out["authors"] == [escaped] and out["intro"] == escaped
    assert out["cover"] == "/api/books/covers/abc.jpg"  # 路径类字段不受影响
    assert out["found"] is True and out["cached"] is False

    res = asyncio.run(books_router.search(request=req, q="x", limit="20", user=None))
    item = res["items"][0]
    assert "&lt;script&gt;" in item["title"] and item["subtitle"] == escaped
    assert item["cover_url"] == "https://x/y.jpg"

    sub = asyncio.run(books_router.subject("12345", user=None))
    assert "&lt;script&gt;" in sub["intro"] and sub["title"] == escaped
