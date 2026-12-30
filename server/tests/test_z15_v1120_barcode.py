# -*- coding: utf-8 -*-
"""v1.12.0 批次 C2：家庭公用扫码源（配置脱敏 / 权限 / 三级链 / UPC / 限流）。"""
import json

import pytest

from app import models
from app.database import SessionLocal
from app.routers import barcode as bc
from app.routers import export as export_router
from tests.collab_helpers import add_member, client, make_user, new_house


class _Resp:
    def __init__(self, data=None, status_code=200):
        self._data = data if data is not None else {}
        self.status_code = status_code

    def json(self):
        return self._data


class FakeClient:
    """按 URL 片段匹配返回 canned 响应，并记录所有请求 URL。"""

    def __init__(self, rules=None):
        self.rules = list(rules or [])
        self.calls = []

    def get(self, url, params=None, headers=None, timeout=None):
        self.calls.append((url, params or {}, headers or {}))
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
    h, uid = make_user(f"bc_owner_{tag}")
    house = new_house(h, f"扫码家庭_{tag}")
    return {"h": h, "uid": uid, "house": house}


def _put(h, house, **kwargs):
    return client.put(f"/api/houses/{house}/barcode-config", json=kwargs, headers=h)


def _cfg_json(house):
    with SessionLocal() as db:
        row = db.get(models.HouseBarcodeConfig, house)
        return json.loads(row.config_json) if row and row.config_json else {}


def test_01_config_masking_and_placeholder():
    d = _setup("t01")
    viewer_h, viewer_id = make_user("bc_viewer_t01")
    add_member(d["house"], viewer_id, "viewer")

    r = _put(d["h"], d["house"], keys={"apizero": "SECRET-APIZERO-KEY", "rollapi": "appid,SECRET-APPSECRET"})
    assert r.status_code == 200, r.text
    out = r.json()
    assert out["is_owner"] is True and out["configured"] is True
    assert out["keys"]["apizero"] == "******" and out["has_key"]["apizero"] is True
    assert out["keys"]["rollapi"] == "******"
    assert "SECRET-APIZERO-KEY" not in r.text
    assert "SECRET-APPSECRET" not in r.text

    g = client.get(f"/api/houses/{d['house']}/barcode-config", headers=viewer_h)
    assert g.status_code == 200 and g.json()["keys"]["apizero"] == "******"
    assert g.json()["is_owner"] is False

    # 占位不覆盖真 Key
    r = _put(d["h"], d["house"], keys={"apizero": "******"})
    assert r.status_code == 200
    assert _cfg_json(d["house"])["keys"]["apizero"] == "SECRET-APIZERO-KEY"

    # 空串清空
    r = _put(d["h"], d["house"], keys={"apizero": ""})
    assert r.status_code == 200 and r.json()["has_key"]["apizero"] is False
    assert _cfg_json(d["house"])["keys"]["apizero"] == ""


def test_02_permissions():
    d = _setup("t02")
    viewer_h, viewer_id = make_user("bc_viewer_t02")
    other_h, _ = make_user("bc_other_t02")
    add_member(d["house"], viewer_id, "viewer")

    assert client.get(f"/api/houses/{d['house']}/barcode-config", headers=viewer_h).status_code == 200
    assert _put(viewer_h, d["house"], keys={"apizero": "x"}).status_code == 403
    assert client.post(f"/api/houses/{d['house']}/barcode-config/test",
                       json={"barcode": "6901234567892"}, headers=viewer_h).status_code == 403
    assert client.post(f"/api/houses/{d['house']}/barcode-config/test",
                       json={"barcode": "6901234567892"}, headers=d["h"]).status_code == 200
    assert client.get(f"/api/houses/{d['house']}/barcode-config", headers=other_h).status_code == 404
    assert client.post("/api/barcode/proxy", json={"house_id": d["house"], "barcode": "6901234567892"},
                       headers=other_h).status_code == 404
    assert _put(d["h"], d["house"], primary="evil").status_code == 400


def test_03_three_tier_chain(monkeypatch):
    d = _setup("t03")
    _put(d["h"], d["house"], primary="apizero", backup="apizero-pro",
         intl_enabled=True, upc_enabled=True, keys={"apizero": "K1", "apizero-pro": "K2"})
    hit = {"found": True, "name": "测试商品", "brand": "测试牌"}
    fake = FakeClient([
        (lambda u, p, h: "barcode-lookup" in u, {"code": 0, "data": hit}),
        (lambda u, p, h: "barcode-gs1" in u, {"code": 0, "data": {"found": True, "name": "备源商品"}}),
        (lambda u, p, h: "openfoodfacts" in u,
         {"status": 1, "product": {"product_name": "OFF 商品"}}),
        (lambda u, p, h: "upcitemdb" in u, {"code": "OK", "items": [{"title": "UPC 商品"}]}),
    ])
    monkeypatch.setattr(bc, "_new_client", lambda: fake)

    r = client.post("/api/barcode/proxy",
                    json={"house_id": d["house"], "barcode": "6901234567892"}, headers=d["h"])
    assert r.status_code == 200 and r.json()["source"] == "apizero"
    assert r.json()["name"] == "测试商品"
    assert len(fake.calls) == 1  # 主源命中即停

    # 主源未命中 → 备源命中即停
    fake = FakeClient([
        (lambda u, p, h: "barcode-lookup" in u, {"code": 0, "data": {"found": False}}),
        (lambda u, p, h: "barcode-gs1" in u, {"code": 0, "data": {"found": True, "name": "备源商品"}}),
    ])
    monkeypatch.setattr(bc, "_new_client", lambda: fake)
    r = client.post("/api/barcode/proxy",
                    json={"house_id": d["house"], "barcode": "6901234567892"}, headers=d["h"])
    assert r.json()["source"] == "apizero-pro" and len(fake.calls) == 2

    # backup == primary：不重复查
    _put(d["h"], d["house"], primary="apizero", backup="apizero", intl_enabled=False, upc_enabled=False)
    fake = FakeClient([(lambda u, p, h: "barcode-lookup" in u, {"code": 0, "data": {"found": False}})])
    monkeypatch.setattr(bc, "_new_client", lambda: fake)
    r = client.post("/api/barcode/proxy",
                    json={"house_id": d["house"], "barcode": "6901234567892"}, headers=d["h"])
    assert r.status_code == 200, r.text
    assert r.json()["found"] is False and len(fake.calls) == 1

    # 国内全 miss → OFF 重定向到 beauty 库并命中
    _put(d["h"], d["house"], primary="apizero", backup="apizero-pro", intl_enabled=True, upc_enabled=False)
    fake = FakeClient([
        (lambda u, p, h: "openfoodfacts.org" in u,
         {"status": 2, "status_verbose": "different product type: beauty"}),
        (lambda u, p, h: "openbeautyfacts.org" in u,
         {"status": 1, "product": {"product_name": " Beauty ", "brands": "B"}}),
    ])
    monkeypatch.setattr(bc, "_new_client", lambda: fake)
    r = client.post("/api/barcode/proxy",
                    json={"house_id": d["house"], "barcode": "6901234567892"}, headers=d["h"])
    assert r.json()["found"] is True and r.json()["source"] == "beauty"
    assert r.json()["name"] == "Beauty"
    assert any("openbeautyfacts.org" in u for u, _, _ in fake.calls)

    # 全失败 → 200 found:false
    fake = FakeClient([])
    monkeypatch.setattr(bc, "_new_client", lambda: fake)
    r = client.post("/api/barcode/proxy",
                    json={"house_id": d["house"], "barcode": "6901234567892"}, headers=d["h"])
    assert r.status_code == 200 and r.json()["found"] is False and r.json()["source"] == "none"


def test_04_upc_toggle_and_failure(monkeypatch):
    d = _setup("t04")
    _put(d["h"], d["house"], primary="apizero", backup="apizero-pro",
         intl_enabled=True, upc_enabled=False)
    miss = _Resp({"status": 2})
    ok_upc = {"code": "OK", "items": [{"title": "UPC 商品", "brand": "UB",
                                       "category": "数码", "images": ["https://img/a.jpg"]}]}
    fake = FakeClient([
        (lambda u, p, h: "upcitemdb" in u, ok_upc),
    ])
    monkeypatch.setattr(bc, "_new_client", lambda: fake)
    r = client.post("/api/barcode/proxy",
                    json={"house_id": d["house"], "barcode": "6901234567892"}, headers=d["h"])
    assert r.json()["found"] is False
    assert not any("upcitemdb" in u for u, _, _ in fake.calls)

    _put(d["h"], d["house"], upc_enabled=True)
    r = client.post("/api/barcode/proxy",
                    json={"house_id": d["house"], "barcode": "6901234567892"}, headers=d["h"])
    assert r.json()["source"] == "upcitemdb" and r.json()["name"] == "UPC 商品"
    assert r.json()["brand"] == "UB" and r.json()["category"] == "数码"
    assert r.json()["image_url"] == "https://img/a.jpg"

    # UPC 429/异常不抛、不计失败
    fake = FakeClient([(lambda u, p, h: "upcitemdb" in u, _Resp({}, status_code=429))])
    monkeypatch.setattr(bc, "_new_client", lambda: fake)
    r = client.post("/api/barcode/proxy",
                    json={"house_id": d["house"], "barcode": "6901234567892"}, headers=d["h"])
    assert r.status_code == 200 and r.json()["found"] is False
    assert bc.barcode_limiter.remaining_lock(d["uid"]) == 0


def test_05_cn_field_mapping(monkeypatch):
    d = _setup("t05")
    _put(d["h"], d["house"], primary="rollapi", backup="none", intl_enabled=False, upc_enabled=False,
         keys={"rollapi": "app_id,app_secret"})
    fake = FakeClient([
        (lambda u, p, h: "mxnzp.com" in u,
         {"code": 1, "data": {"goodsName": "卷纸", "supplier": "维达", "standard": "3层", "price": "19.9"}}),
    ])
    monkeypatch.setattr(bc, "_new_client", lambda: fake)
    r = client.post("/api/barcode/proxy",
                    json={"house_id": d["house"], "barcode": "6901234567892"}, headers=d["h"])
    assert r.status_code == 200 and r.json()["source"] == "rollapi"
    assert r.json()["name"] == "卷纸" and r.json()["manufacturer"] == "维达"
    assert r.json()["spec"] == "3层" and r.json()["price"] == 19.9


def test_06_test_endpoint_sanitizes_key(monkeypatch):
    d = _setup("t06")
    _put(d["h"], d["house"], primary="apizero", backup="none", intl_enabled=False, upc_enabled=False,
         keys={"apizero": "TOP-SECRET-KEY"})
    fake = FakeClient([(lambda u, p, h: True, RuntimeError("upstream failed with TOP-SECRET-KEY"))])
    monkeypatch.setattr(bc, "_new_client", lambda: fake)
    r = client.post(f"/api/houses/{d['house']}/barcode-config/test",
                    json={"barcode": "6901234567892"}, headers=d["h"])
    assert r.status_code == 200 and r.json()["ok"] is False
    assert "TOP-SECRET-KEY" not in r.json()["message"]
    assert "******" in r.json()["message"]


def test_07_rate_limit_and_export_exclusion(monkeypatch):
    d = _setup("t07")
    _put(d["h"], d["house"], primary="apizero", backup="none", intl_enabled=False, upc_enabled=False,
         keys={"apizero": "K"})
    assert "house_barcode_config" not in [n for n, _ in export_router.TABLES]
    exp = client.get("/api/export", headers=d["h"])
    assert exp.status_code == 200
    assert "house_barcode_config" not in exp.json()["tables"]

    # 上游异常连续 5 次 → 第 6 次 429
    fake = FakeClient([(lambda u, p, h: True, RuntimeError("boom"))])
    monkeypatch.setattr(bc, "_new_client", lambda: fake)
    codes = []
    for _ in range(6):
        r = client.post("/api/barcode/proxy",
                        json={"house_id": d["house"], "barcode": "6901234567892"}, headers=d["h"])
        codes.append(r.status_code)
    assert codes == [200, 200, 200, 200, 200, 429]

    # 正常未命中（found:false 非异常）连续 10 次不触发 429
    bc.barcode_limiter.reset()
    fake = FakeClient([(lambda u, p, h: "barcode-lookup" in u,
                        {"code": 0, "data": {"found": False}})])
    monkeypatch.setattr(bc, "_new_client", lambda: fake)
    for _ in range(10):
        r = client.post("/api/barcode/proxy",
                        json={"house_id": d["house"], "barcode": "6901234567892"}, headers=d["h"])
        assert r.status_code == 200 and r.json()["found"] is False
    assert bc.barcode_limiter.remaining_lock(d["uid"]) == 0
