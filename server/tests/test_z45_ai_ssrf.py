# -*- coding: utf-8 -*-
"""v1.13.10 第 2 项（E-5）：AI 上游地址 SSRF 闸 + 自定义头护栏。

覆盖：
1. 私网/回环/链路本地 base → test 端点 ok=False、proxy 400，且不发任何上游请求
2. 公网域名 base 不受影响（假客户端收到请求）
3. DNS 解析到私网 IP 的域名 → 同样拦
4. custom_headers 里的 Authorization/Host/Content-Length/Transfer-Encoding 被剔除
5. 环境变量 TIDY_AI_ALLOW_PRIVATE_NETWORK=1 时本地地址放行（Ollama/LM Studio 运维口子）
6. 非 http(s) 协议仍按「接口地址无效」拒
"""
import json
import socket
import uuid

from app.routers import ai as ai_router
from tests.collab_helpers import client, make_user, new_house


def _tag(prefix: str) -> str:
    return f"z45-{prefix}-{uuid.uuid4().hex[:8]}"


class _BoomClient:
    """被拦下的用例不该建连：一旦实例化即判定闸失效。"""

    def __init__(self, *a, **kw):
        raise AssertionError("闸未拦住：不应发起上游请求")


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


def _payload(base: str, headers: str = "{}", quota: int = 50) -> dict:
    return {
        "providers": [{
            "id": "p1", "name": "P", "api_base_url": base,
            "api_path": "/chat/completions", "api_key": _tag("sk-key"),
            "built_in_api_key": "", "custom_headers": headers,
            "is_built_in": False, "is_enabled": True, "sort_order": 0,
            "created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-01-01T00:00:00Z",
        }],
        "models": [{
            "id": "m1", "provider_id": "p1", "model_id": "m-chat", "name": "M",
            "type": "chat", "is_built_in": False, "is_enabled": True, "sort_order": 0,
            "api_key": "", "custom_headers": {},
            "created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-01-01T00:00:00Z",
        }],
        "default_chat_model_id": "m1",
        "default_vision_model_id": "",
        "ai_daily_quota": quota,
    }


def _setup(monkeypatch, tag: str, base: str, headers: str = "{}"):
    """建一个屋主 + 家庭，写入指定 base 的 AI 配置，返回 (house_id, auth_headers)。"""
    owner_h, _ = make_user(_tag(tag))
    house = new_house(owner_h, _tag("h"))
    r = client.put(
        f"/api/houses/{house}/ai-config", json=_payload(base, headers), headers=owner_h
    )
    assert r.status_code == 200, r.text
    return house, owner_h


def _proxy_body(house: str) -> dict:
    return {
        "house_id": house, "model": "m-chat",
        "messages": [{"role": "user", "content": "hi"}],
        "max_tokens": 8,
    }


_PRIVATE_BASES = [
    "http://127.0.0.1:11434/v1",
    "http://localhost:11434/v1",
    "http://[::1]:11434/v1",
    "http://192.168.1.5:8080/v1",
    "http://10.0.0.8/v1",
    "http://169.254.169.254/latest",
    "http://ollama.local:11434/v1",
]


def test_01_private_bases_blocked_on_both_endpoints(monkeypatch):
    monkeypatch.delenv(ai_router._ALLOW_PRIVATE_ENV, raising=False)
    monkeypatch.setattr(ai_router.httpx, "Client", _BoomClient)
    for base in _PRIVATE_BASES:
        house, owner_h = _setup(monkeypatch, "priv", base)
        # test 端点：不抛错，返回 ok=False + 内网提示
        r = client.post(
            f"/api/houses/{house}/ai-config/test",
            json={"provider_id": "p1", "model_id": "m-chat"}, headers=owner_h,
        )
        assert r.status_code == 200, (base, r.text)
        assert r.json()["ok"] is False, (base, r.json())
        assert "内网" in r.json()["message"], (base, r.json())
        # proxy：400 + 同口径提示
        r = client.post("/api/ai/proxy", json=_proxy_body(house), headers=owner_h)
        assert r.status_code == 400, (base, r.text)
        assert "内网" in r.json()["detail"], (base, r.json())


def test_02_public_domain_unaffected(monkeypatch):
    monkeypatch.delenv(ai_router._ALLOW_PRIVATE_ENV, raising=False)
    monkeypatch.setattr(ai_router.httpx, "Client", _FakeClient)
    # 固定 DNS 结果，避免离线环境解析失败/解析到私网造成用例抖动
    monkeypatch.setattr(
        ai_router.socket, "getaddrinfo",
        lambda *a, **kw: [(socket.AF_INET, socket.SOCK_STREAM, 6, "", ("93.184.216.34", 0))],
    )
    house, owner_h = _setup(monkeypatch, "pub", "https://api.example.com/v1")
    r = client.post("/api/ai/proxy", json=_proxy_body(house), headers=owner_h)
    assert r.status_code == 200, r.text
    assert _FakeClient.captured["url"] == "https://api.example.com/v1/chat/completions"
    r = client.post(
        f"/api/houses/{house}/ai-config/test",
        json={"provider_id": "p1", "model_id": "m-chat"}, headers=owner_h,
    )
    assert r.status_code == 200 and r.json()["ok"] is True, r.text


def test_03_dns_resolving_to_private_ip_blocked(monkeypatch):
    monkeypatch.delenv(ai_router._ALLOW_PRIVATE_ENV, raising=False)
    monkeypatch.setattr(ai_router.httpx, "Client", _BoomClient)
    monkeypatch.setattr(
        ai_router.socket, "getaddrinfo",
        lambda *a, **kw: [(socket.AF_INET, socket.SOCK_STREAM, 6, "", ("10.1.2.3", 0))],
    )
    house, owner_h = _setup(monkeypatch, "dns", "https://ai.internal.example.com/v1")
    r = client.post("/api/ai/proxy", json=_proxy_body(house), headers=owner_h)
    assert r.status_code == 400 and "内网" in r.json()["detail"], r.text


def test_04_custom_headers_strip_auth_and_host(monkeypatch):
    monkeypatch.delenv(ai_router._ALLOW_PRIVATE_ENV, raising=False)
    monkeypatch.setattr(ai_router.httpx, "Client", _FakeClient)
    monkeypatch.setattr(
        ai_router.socket, "getaddrinfo",
        lambda *a, **kw: [(socket.AF_INET, socket.SOCK_STREAM, 6, "", ("93.184.216.34", 0))],
    )
    raw = {
        "Authorization": "Bearer evil", "authorization": "Bearer evil2",
        "Host": "evil.example.com", "Content-Length": "999",
        "Transfer-Encoding": "chunked", "X-Trace": "keep-me",
    }
    house, owner_h = _setup(
        monkeypatch, "hdr", "https://api.example.com/v1", headers=json.dumps(raw)
    )
    r = client.post("/api/ai/proxy", json=_proxy_body(house), headers=owner_h)
    assert r.status_code == 200, r.text
    sent = _FakeClient.captured["headers"]
    # 鉴权头必须是服务端注入的真实 Key，不能被自定义头顶掉
    assert sent["Authorization"].startswith("Bearer z45-sk-key-"), sent["Authorization"]
    lowered = {k.lower() for k in sent}
    assert "host" not in lowered and "content-length" not in lowered
    assert "transfer-encoding" not in lowered
    assert sent["X-Trace"] == "keep-me"
    # 纯函数口径
    assert ai_router._custom_headers({"custom_headers": json.dumps(raw)}) == {"X-Trace": "keep-me"}


def test_05_env_flag_allows_local(monkeypatch):
    monkeypatch.setenv(ai_router._ALLOW_PRIVATE_ENV, "1")
    monkeypatch.setattr(ai_router.httpx, "Client", _FakeClient)
    house, owner_h = _setup(monkeypatch, "env", "http://127.0.0.1:11434/v1")
    r = client.post("/api/ai/proxy", json=_proxy_body(house), headers=owner_h)
    assert r.status_code == 200, r.text
    assert _FakeClient.captured["url"] == "http://127.0.0.1:11434/v1/chat/completions"
    r = client.post(
        f"/api/houses/{house}/ai-config/test",
        json={"provider_id": "p1", "model_id": "m-chat"}, headers=owner_h,
    )
    assert r.status_code == 200 and r.json()["ok"] is True, r.text


def test_06_non_http_scheme_still_invalid(monkeypatch):
    monkeypatch.delenv(ai_router._ALLOW_PRIVATE_ENV, raising=False)
    monkeypatch.setattr(ai_router.httpx, "Client", _BoomClient)
    house, owner_h = _setup(monkeypatch, "scheme", "ftp://api.example.com/v1")
    r = client.post("/api/ai/proxy", json=_proxy_body(house), headers=owner_h)
    assert r.status_code == 400 and "接口地址无效" in r.json()["detail"], r.text
    # 缺主机名（http:///v1）同样判无效，而不是放行后由 httpx 抛异常
    assert ai_router._upstream_base_problem("http:///v1") == "接口地址无效，请检查 Base URL"
    assert ai_router._upstream_base_problem("") == "接口地址无效，请检查 Base URL"
