# -*- coding: utf-8 -*-
"""v1.13.12 第 2 项：AI proxy 配额预占顺序 + 只读角色闸。

- 配置类确定性错误（内网 Base URL 等）在配额预占**之前**返回 400，预占不会漏扣成白耗
- viewer 调 /api/ai/proxy 403（不烧家庭 Key 与配额）；非成员仍 404
- editor / owner 正常转发并计数，配额用尽仍 429（回归）
"""
import socket
import uuid

from app.routers import ai as ai_router
from tests.collab_helpers import add_member, client, make_user, new_house

_SECRET = "sk-z63-secret-ONLY-SERVER"


def _tag(prefix: str) -> str:
    return f"z63-{prefix}-{uuid.uuid4().hex[:8]}"


class _FakeResp:
    status_code = 200

    def raise_for_status(self):
        return None

    def json(self):
        return {"choices": [{"message": {"content": "ok"}}]}


class _FakeClient:
    captured = {}

    def __init__(self, *a, **kw):
        pass

    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False

    def post(self, url, headers=None, json=None):
        _FakeClient.captured = {"url": url, "headers": headers, "json": json}
        return _FakeResp()


def _config(base: str, quota: int):
    return {
        "providers": [{
            "id": "p1", "name": "P", "api_base_url": base,
            "api_path": "/chat/completions", "api_key": _SECRET, "built_in_api_key": "",
            "custom_headers": "{}", "is_built_in": False, "is_enabled": True,
            "sort_order": 0,
            "created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-01-01T00:00:00Z",
        }],
        "models": [{
            "id": "m1", "provider_id": "p1", "model_id": "m-chat", "name": "M",
            "type": "chat", "is_built_in": False, "is_enabled": True, "sort_order": 0,
            "created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-01-01T00:00:00Z",
        }],
        "default_chat_model_id": "m1",
        "default_vision_model_id": "",
        "ai_daily_quota": quota,
    }


def _body(house: str) -> dict:
    return {
        "house_id": house, "model": "m-chat",
        "messages": [{"role": "user", "content": "hi"}], "max_tokens": 8,
    }


def _used(house: str, headers: dict) -> int:
    r = client.get(f"/api/houses/{house}/ai-config", headers=headers)
    assert r.status_code == 200, r.text
    return r.json()["ai_daily_used"]


def _setup(monkeypatch, base: str, quota: int):
    """建房 + 写 AI 配置 + 挂 editor / viewer 成员，返回 (house, owner_h, editor_h, viewer_h)。"""
    ai_router.proxy_limiter.reset()
    monkeypatch.delenv(ai_router._ALLOW_PRIVATE_ENV, raising=False)
    # 钉死服务端时区偏移，避免测试机时区把配额日界挪到本地日造成抖动
    monkeypatch.setattr(ai_router, "_server_tz_offset", lambda: 0)
    owner_h, _ = make_user(_tag("owner"))
    editor_h, editor_id = make_user(_tag("editor"))
    viewer_h, viewer_id = make_user(_tag("viewer"))
    house = new_house(owner_h, _tag("h"))
    add_member(house, editor_id, "editor")
    add_member(house, viewer_id, "viewer")
    r = client.put(
        f"/api/houses/{house}/ai-config", json=_config(base, quota), headers=owner_h
    )
    assert r.status_code == 200, r.text
    return house, owner_h, editor_h, viewer_h


def test_01_config_400_before_reserve_no_quota_leak(monkeypatch):
    """内网 Base URL 400：预占在配置校验之后，重复触发不消耗配额。"""
    house, owner_h, _, _ = _setup(monkeypatch, "http://127.0.0.1:11434/v1", quota=2)
    for _ in range(5):
        r = client.post("/api/ai/proxy", json=_body(house), headers=owner_h)
        assert r.status_code == 400, r.text
        assert "内网" in r.json()["detail"], r.text
        assert _used(house, owner_h) == 0


def test_02_viewer_forbidden_and_stranger_404(monkeypatch):
    """viewer 调 proxy → 403 且不扣配额；非成员仍 404（家庭隔离口径不变）。"""
    monkeypatch.setattr(ai_router.httpx, "Client", _FakeClient)
    house, owner_h, _, viewer_h = _setup(
        monkeypatch, "https://api.example.com/v1", quota=5
    )
    r = client.post("/api/ai/proxy", json=_body(house), headers=viewer_h)
    assert r.status_code == 403, r.text
    assert "只读成员" in r.json()["detail"], r.text
    assert _used(house, owner_h) == 0
    assert _FakeClient.captured == {}  # 403 在转发前返回，未触达上游

    stranger_h, _ = make_user(_tag("stranger"))
    r = client.post("/api/ai/proxy", json=_body(house), headers=stranger_h)
    assert r.status_code == 404, r.text


def test_03_editor_and_owner_count_then_quota_429(monkeypatch):
    """editor / owner 正常路径回归：转发成功计数 +1，用尽后 429（配额语义不变）。"""
    monkeypatch.setattr(ai_router.httpx, "Client", _FakeClient)
    # 固定 DNS 结果，避免离线环境解析失败/解析到私网造成用例抖动
    monkeypatch.setattr(
        ai_router.socket, "getaddrinfo",
        lambda *a, **kw: [(socket.AF_INET, socket.SOCK_STREAM, 6, "", ("93.184.216.34", 0))],
    )
    house, owner_h, editor_h, _ = _setup(
        monkeypatch, "https://api.example.com/v1", quota=2
    )
    r = client.post("/api/ai/proxy", json=_body(house), headers=editor_h)
    assert r.status_code == 200, r.text
    assert _used(house, owner_h) == 1
    r = client.post("/api/ai/proxy", json=_body(house), headers=owner_h)
    assert r.status_code == 200, r.text
    assert _used(house, owner_h) == 2
    r = client.post("/api/ai/proxy", json=_body(house), headers=editor_h)
    assert r.status_code == 429, r.text
    assert r.headers.get("X-Tidy-Rate-Reason") == "quota"
    assert _used(house, owner_h) == 2
