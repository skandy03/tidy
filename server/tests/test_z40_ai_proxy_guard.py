# -*- coding: utf-8 -*-
"""v1.13.8 第 9 项 9.3：AI proxy 字段白名单/配额资损闸与 models 数组脱敏。"""
import json
import uuid

from app.routers import ai as ai_router
from tests.collab_helpers import add_member, client, make_user, new_house


def _tag(prefix: str) -> str:
    return f"z40-{prefix}-{uuid.uuid4().hex[:8]}"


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


def _config(providers, models):
    return {
        "providers": providers,
        "models": models,
        "default_chat_model_id": "m1",
        "default_vision_model_id": "",
        "ai_daily_quota": 3,
    }


def test_01_models_no_key_leak_and_proxy_field_whitelist(monkeypatch):
    monkeypatch.setattr(ai_router.httpx, "Client", _FakeClient)
    # Retry-After 断言按 UTC 次日 0 点算；把服务端时区钉成 0，避免测试机时区（+480）
    # 让 v1.13.11 第 9 项的偏移钳制把配额日界挪到本地日（差 480 分钟）
    monkeypatch.setattr(ai_router, "_server_tz_offset", lambda: 0)
    owner_h, _ = make_user(_tag("owner"))
    viewer_h, viewer_id = make_user(_tag("viewer"))
    editor_h, editor_id = make_user(_tag("editor"))
    house = new_house(owner_h, _tag("h"))
    add_member(house, viewer_id, "viewer")
    # v1.13.12 第 2 项：proxy 仅 editor 及以上可用（viewer 403），故另建 editor 跑转发路径
    add_member(house, editor_id, "editor")

    secret = _tag("sk-secret")
    payload = _config(
        providers=[{
            "id": "p1", "name": "P", "api_base_url": "https://api.example.com/v1",
            "api_path": "/chat/completions", "api_key": secret, "built_in_api_key": "",
            "custom_headers": "{}", "is_built_in": False, "is_enabled": True,
            "sort_order": 0, "created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-01-01T00:00:00Z",
        }],
        models=[{
            "id": "m1", "provider_id": "p1", "model_id": "m-chat", "name": "M",
            "type": "chat", "is_built_in": False, "is_enabled": True, "sort_order": 0,
            "api_key": secret, "custom_headers": {"Authorization": secret},
            "created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-01-01T00:00:00Z",
        }],
    )
    r = client.put(f"/api/houses/{house}/ai-config", json=payload, headers=owner_h)
    assert r.status_code == 200, r.text

    # viewer 读配置：models 数组不泄露 api_key
    r = client.get(f"/api/houses/{house}/ai-config", headers=viewer_h)
    assert r.status_code == 200, r.text
    assert secret not in json.dumps(r.json(), ensure_ascii=False)
    assert any(m["model_id"] == "m-chat" for m in r.json()["models"])
    # v1.13.9 第 5 项：白名单补回 type——缺它会让客户端 `type ?? 'chat'` 把 vision 静默降级
    assert any(m["model_id"] == "m-chat" and m.get("type") == "chat" for m in r.json()["models"])

    # proxy 透传未知字段被忽略（stream/tools/n 不进上游 payload）
    body = {
        "house_id": house, "model": "m-chat",
        "messages": [{"role": "user", "content": "hi"}],
        "stream": True, "tools": [{"type": "function"}], "n": 100,
        "max_tokens": 4096,
    }
    for _ in range(10):  # 配额 3：不能有 stream 绕过
        r = client.post("/api/ai/proxy", json=body, headers=editor_h)
    assert r.status_code == 429, r.text
    # v1.13.9 第 4 项：配额类 429 的 Retry-After 指向家庭本地次日 0 点，不再是 300 一刀切
    assert r.headers.get("X-Tidy-Rate-Reason") == "quota"
    from datetime import datetime, timedelta, timezone

    _now = datetime.now(timezone.utc)
    _expected = int(
        ((_now + timedelta(days=1)).replace(hour=0, minute=0, second=0, microsecond=0) - _now)
        .total_seconds()
    )
    assert abs(int(r.headers.get("Retry-After", "0")) - _expected) <= 120
    sent = _FakeClient.captured["json"]
    assert "stream" not in sent and "tools" not in sent and "n" not in sent
    assert sent["max_tokens"] == 4096

    # max_tokens 越界 → 422
    r = client.post("/api/ai/proxy", json=dict(body, max_tokens=999999), headers=editor_h)
    assert r.status_code == 422, r.text
