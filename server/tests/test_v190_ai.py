"""v1.9.0 B 组：家庭 AI 配置（owner-only / Key 脱敏 / 家庭隔离）+ proxy（注入转发 / 错误脱敏 / 限流）。"""
import json
import uuid
from datetime import datetime, timedelta, timezone

import httpx
import pytest
from fastapi.testclient import TestClient

from app import models
from app.database import SessionLocal
from app.main import app
from app.routers import ai as ai_router

client = TestClient(app)
client.__enter__()
_uniq = uuid.uuid4().hex[:8]
_SECRET = "sk-secret-key-ONLY-SERVER-12345"


@pytest.fixture(autouse=True)
def _reset_limiter():
    ai_router.proxy_limiter.reset()
    yield
    ai_router.proxy_limiter.reset()


def _now():
    return datetime.now(timezone.utc).replace(tzinfo=None)


def _register(username):
    """系统已初始化后 register 关闭，直接入库建用户 + 签 token（测试专用）。"""
    from app import auth
    with SessionLocal() as db:
        u = models.User(
            id=str(uuid.uuid4()), username=username,
            hashed_password=auth.hash_password("pass-123456"), nickname=username,
        )
        db.add(u)
        db.commit()
        uid = u.id
        tv = u.token_version
    token = auth.create_access_token(uid, tv)
    return {"Authorization": f"Bearer {token}"}, token


def _uid(token):
    from app import auth
    return auth.decode_token(token)["sub"]


def _house(headers, name):
    return client.post("/api/houses", json={"name": name}, headers=headers).json()


def _add_member(house_id, user_id, role):
    with SessionLocal() as db:
        db.add(models.HouseMembership(
            id=str(uuid.uuid4()), house_id=house_id, user_id=user_id,
            role=role, joined_at=_now(),
        ))
        db.commit()


def _config_payload(key=_SECRET):
    return {
        "providers": [{
            "id": "p1", "name": "DeepSeek", "api_base_url": "https://api.example.com/v1",
            "api_path": "/chat/completions", "api_key": key, "built_in_api_key": "",
            "custom_headers": '{"X-Custom":"1"}', "is_built_in": False, "is_enabled": True,
            "sort_order": 0, "created_at": _now().isoformat(), "updated_at": _now().isoformat(),
        }],
        "models": [{
            "id": "m1", "provider_id": "p1", "model_id": "deepseek-chat", "name": "DeepSeek V3",
            "type": "chat", "is_built_in": False, "is_enabled": True, "sort_order": 0,
            "created_at": _now().isoformat(), "updated_at": _now().isoformat(),
        }],
        "default_chat_model_id": "m1",
        "default_vision_model_id": "",
    }


def _put_config(headers, house_id, payload=None):
    return client.put(f"/api/houses/{house_id}/ai-config", json=payload or _config_payload(), headers=headers)


# ---------- 权限 / 脱敏 ----------

def test_owner_write_viewer_403_and_get_no_key_leak():
    owner_h, owner_tok = _register(f"aiowner_{_uniq}")
    viewer_h, viewer_tok = _register(f"aiviewer_{_uniq}")
    house = _house(owner_h, f"AI配置家_{_uniq}")
    _add_member(house["id"], _uid(viewer_tok), "viewer")

    # owner 写入成功
    r = _put_config(owner_h, house["id"])
    assert r.status_code == 200, r.text

    # viewer 写入 403
    r = _put_config(viewer_h, house["id"])
    assert r.status_code == 403, r.text

    # viewer 读：无 key / 无 base_url / 无 custom_headers / 无内置 key
    r = client.get(f"/api/houses/{house['id']}/ai-config", headers=viewer_h)
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["is_owner"] is False
    for p in body["providers"]:
        assert "api_base_url" not in p
        assert "custom_headers" not in p
        assert "built_in_api_key" not in p
        assert _SECRET not in json.dumps(body)
        assert p["has_key"] is True

    # owner 读：key 是占位串，不含真值
    r = client.get(f"/api/houses/{house['id']}/ai-config", headers=owner_h)
    body = r.json()
    assert body["is_owner"] is True
    assert _SECRET not in json.dumps(body)
    assert body["providers"][0]["api_key"] == "******"
    assert body["providers"][0]["api_base_url"] == "https://api.example.com/v1"


def test_put_placeholder_does_not_overwrite_key():
    owner_h, _ = _register(f"aiowner2_{_uniq}")
    house = _house(owner_h, f"AI占位家_{_uniq}")
    assert _put_config(owner_h, house["id"]).status_code == 200
    payload = _config_payload(key="******")  # 占位串：不覆盖
    assert _put_config(owner_h, house["id"], payload).status_code == 200

    # 用 proxy 间接验证 Key 仍在：proxy 会注入真 Key（见下用例的 mock），
    # 这里直接查库确认。
    with SessionLocal() as db:
        cfg = db.get(models.HouseAiConfig, house["id"])
        data = json.loads(cfg.config_json)
        assert data["providers"][0]["api_key"] == _SECRET


# ---------- proxy ----------

class _FakeResp:
    def __init__(self, status=200, payload=None, text=""):
        self.status_code = status
        self._payload = payload if payload is not None else {"choices": [{"message": {"content": "ok"}}]}
        self.text = text or json.dumps(self._payload)

    def json(self):
        return self._payload

    def raise_for_status(self):
        if self.status_code >= 400:
            raise httpx.HTTPStatusError("err", request=httpx.Request("POST", "http://x"), response=self)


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


def test_proxy_injects_key_and_transparent_forward(monkeypatch):
    monkeypatch.setattr(ai_router.httpx, "Client", _FakeClient)
    owner_h, _ = _register(f"aiproxy_{_uniq}")
    house = _house(owner_h, f"AI代理家_{_uniq}")
    assert _put_config(owner_h, house["id"]).status_code == 200

    r = client.post("/api/ai/proxy", json={
        "house_id": house["id"], "model": "deepseek-chat",
        "messages": [{"role": "user", "content": "你好"}], "temperature": 0.7,
    }, headers=owner_h)
    assert r.status_code == 200, r.text
    assert r.json()["choices"][0]["message"]["content"] == "ok"

    cap = _FakeClient.captured
    assert cap["url"] == "https://api.example.com/v1/chat/completions"
    assert cap["headers"]["Authorization"] == f"Bearer {_SECRET}"
    assert cap["headers"]["X-Custom"] == "1"
    assert cap["json"]["model"] == "deepseek-chat"
    assert cap["json"]["temperature"] == 0.7
    assert "house_id" not in cap["json"]  # house_id 不外泄给上游
    assert _SECRET not in json.dumps(r.json())  # 响应不含 Key


def test_proxy_member_allowed_but_house_isolated():
    owner_h, owner_tok = _register(f"aiiso1_{_uniq}")
    other_h, other_tok = _register(f"aiiso2_{_uniq}")
    house = _house(owner_h, f"AI隔离家_{_uniq}")
    other_house = _house(other_h, f"AI别家_{_uniq}")
    assert _put_config(owner_h, house["id"]).status_code == 200

    # 非成员用别家 house_id → 404（家庭隔离）
    r = client.post("/api/ai/proxy", json={
        "house_id": house["id"], "model": "deepseek-chat",
        "messages": [{"role": "user", "content": "hi"}],
    }, headers=other_h)
    assert r.status_code == 404, r.text

    # 成员可用：把 other 加为 editor，能读到配置并调用（用 mock 避免真外呼）
    _add_member(house["id"], _uid(other_tok), "editor")
    monkeypatch = pytest.MonkeyPatch()
    monkeypatch.setattr(ai_router.httpx, "Client", _FakeClient)
    try:
        r = client.post("/api/ai/proxy", json={
            "house_id": house["id"], "model": "deepseek-chat",
            "messages": [{"role": "user", "content": "hi"}],
        }, headers=other_h)
        assert r.status_code == 200, r.text
    finally:
        monkeypatch.undo()


def test_proxy_rate_limit_429_after_failures(monkeypatch):
    """上游失败（非配置类）仍计入失败限流：5 次上游 401 后锁定 429。"""
    monkeypatch.setattr(ai_router.httpx, "Client", _ErrorClient)
    owner_h, owner_tok = _register(f"airate_{_uniq}")
    house = _house(owner_h, f"AI限流家_{_uniq}")
    assert _put_config(owner_h, house["id"]).status_code == 200
    for _ in range(5):
        r = client.post("/api/ai/proxy", json={
            "house_id": house["id"], "model": "deepseek-chat",
            "messages": [{"role": "user", "content": "hi"}],
        }, headers=owner_h)
        assert r.status_code == 401, r.text
    r = client.post("/api/ai/proxy", json={
        "house_id": house["id"], "model": "deepseek-chat",
        "messages": [{"role": "user", "content": "hi"}],
    }, headers=owner_h)
    assert r.status_code == 429, r.text


def test_config_400_does_not_lock():
    """P2-8（v1.13.0 B 批）：配置类 400（未配置模型）不计入失败限流，连续 6 次仍 400 不 429。"""
    owner_h, _ = _register(f"ainolock_{_uniq}")
    house = _house(owner_h, f"AI不锁家_{_uniq}")
    for _ in range(6):
        r = client.post("/api/ai/proxy", json={
            "house_id": house["id"], "model": "x", "messages": [],
        }, headers=owner_h)
        assert r.status_code == 400, (r.status_code, r.text)
        assert "未配置该模型" in r.json()["detail"]
    # 失败限流未被触发：第 6 次后仍可正常发起（此处以仍 400 而非 429 佐证）
    r = client.post("/api/ai/proxy", json={
        "house_id": house["id"], "model": "x", "messages": [],
    }, headers=owner_h)
    assert r.status_code == 400, r.text


def test_proxy_no_config_400_and_unknown_model_400():
    owner_h, _ = _register(f"ainocfg_{_uniq}")
    house = _house(owner_h, f"AI空配置家_{_uniq}")
    r = client.post("/api/ai/proxy", json={
        "house_id": house["id"], "model": "deepseek-chat",
        "messages": [{"role": "user", "content": "hi"}],
    }, headers=owner_h)
    assert r.status_code == 400, r.text
    assert "未配置该模型" in r.json()["detail"]


class _ErrorClient:
    def __init__(self, *a, **kw):
        pass

    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False

    def post(self, url, headers=None, json=None):
        # 上游错误 message 里故意带上 Key，验证脱敏
        return _FakeResp(status=401, payload={"error": {"message": f"invalid key {_SECRET}"}})


def test_proxy_upstream_error_sanitized(monkeypatch):
    monkeypatch.setattr(ai_router.httpx, "Client", _ErrorClient)
    owner_h, _ = _register(f"aierr_{_uniq}")
    house = _house(owner_h, f"AI错误家_{_uniq}")
    assert _put_config(owner_h, house["id"]).status_code == 200
    r = client.post("/api/ai/proxy", json={
        "house_id": house["id"], "model": "deepseek-chat",
        "messages": [{"role": "user", "content": "hi"}],
    }, headers=owner_h)
    assert r.status_code == 401, r.text
    assert _SECRET not in r.text  # 真 Key 绝不出现在响应
    assert "***" in r.text or "invalid key" in r.text
