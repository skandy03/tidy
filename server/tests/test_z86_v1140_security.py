# -*- coding: utf-8 -*-
"""v1.14.0 批次 1：服务端 P0 安全闸（S1/S2/S3/S4/S8/S10）。"""
import uuid

from app.routers import ai as ai_router
from tests.collab_helpers import client, make_user, new_house
from tests.test_z45_ai_ssrf import _BoomClient, _payload, _proxy_body, _setup


def _tag(prefix: str) -> str:
    return f"z86-{prefix}-{uuid.uuid4().hex[:8]}"


# ---------- S1：api_path 防主机改写 / Key 外泄 ----------

def test_s1_path_problem_pure():
    assert ai_router._upstream_path_problem("/chat/completions", "https://api.example.com/v1") is None
    for bad in [
        "", None, "chat/completions", "//evil.example/x",
        "@evil.example/v1", "/v1@evil.example/chat", "/v1\\evil",
        "/v1/../admin", "/chat\r\nX-Inject: 1", "/chat\t", "/chat\x7f",
    ]:
        assert ai_router._upstream_path_problem(bad, "https://api.example.com/v1"), bad
    # base 带 userinfo 混淆主机时同样拒
    assert ai_router._upstream_base_problem("https://api.example.com@evil.example/v1") == "接口地址无效，请检查 Base URL"


def test_s1_malicious_path_blocks_both_endpoints(monkeypatch):
    monkeypatch.delenv(ai_router._ALLOW_PRIVATE_ENV, raising=False)
    monkeypatch.setattr(ai_router.httpx, "Client", _BoomClient)
    tag = _tag("s1")
    owner_h, _ = make_user(_tag("u"))
    house = new_house(owner_h, _tag("h"))
    payload = _payload("https://trusted.example/v1")
    payload["providers"][0]["api_path"] = "@evil.example/v1"
    r = client.put(f"/api/houses/{house}/ai-config", json=payload, headers=owner_h)
    assert r.status_code == 200, r.text
    r = client.post("/api/ai/proxy", json=_proxy_body(house), headers=owner_h)
    assert r.status_code == 400 and "接口路径无效" in r.json()["detail"], r.text
    r = client.post(
        f"/api/houses/{house}/ai-config/test",
        json={"provider_id": "p1", "model_id": "m-chat"}, headers=owner_h,
    )
    assert r.status_code == 200 and r.json()["ok"] is False and "接口路径无效" in r.json()["message"], r.text


def test_s1_base_userinfo_blocked(monkeypatch):
    monkeypatch.delenv(ai_router._ALLOW_PRIVATE_ENV, raising=False)
    monkeypatch.setattr(ai_router.httpx, "Client", _BoomClient)
    house, owner_h = _setup(monkeypatch, "s1user", "https://trusted.example@evil.example/v1")
    r = client.post("/api/ai/proxy", json=_proxy_body(house), headers=owner_h)
    assert r.status_code == 400 and "接口地址无效" in r.json()["detail"], r.text
