# -*- coding: utf-8 -*-
"""v1.15.0 E-10：API 契约测试——基于 OpenAPI schema 断言关键端点形状，防字段静默删改。

断言分三层：
1) 端点存在：关键 path + method 必须在 OpenAPI paths 里；
2) 形状契约：关键模型的响应字段 / 请求体必填字段必须齐全（少一个即失败，
   客户端按字段解析，服务端静默删改 = breaking change）；
3) 线上形状：真实调用 /api/health 与 /api/houses/{id}/ai-config，断言返回键集合
   （防「OpenAPI 还留着 response_model 但实现已改返回 dict」的假一致）。

为什么用 app.openapi() 而不是 GET /openapi.json：v1.13.8 第 4 项起 /docs 与
/openapi.json 默认关闭（TIDY_DOCS_ENABLED 未设时为 404，见 test_z36），而 OpenAPI
文档对象在进程内始终可生成，断言口径与 HTTP 取到的完全一致。
"""
import uuid

from app.main import app
from tests.collab_helpers import client, make_user, new_house

# ---- 关键端点（method, path）：路径/方法被改名或删除即失败 ----
KEY_ENDPOINTS = [
    ("get", "/api/health"),
    ("post", "/api/auth/login"),
    ("get", "/api/auth/me"),
    ("get", "/api/houses"),
    ("post", "/api/houses"),
    ("get", "/api/houses/{house_id}/ai-config"),
    ("put", "/api/houses/{house_id}/ai-config"),
    ("get", "/api/items"),
    ("post", "/api/items"),
    ("get", "/api/items/{item_id}"),
    ("put", "/api/items/{item_id}"),
    ("delete", "/api/items/{item_id}"),
    ("get", "/api/spaces"),
    ("post", "/api/spaces"),
    ("get", "/api/categories"),
    ("get", "/api/tags"),
    ("get", "/api/houses/{house_id}/loans"),
    ("post", "/api/houses/{house_id}/loans"),
    ("post", "/api/ai/proxy"),
    ("get", "/api/export"),
    ("post", "/api/import"),
]

# ---- 响应模型字段（模型名 → 必须存在的字段）----
RESPONSE_FIELDS = {
    "TokenOut": {"access_token", "token_type"},
    "UserOut": {"id", "username", "nickname", "avatar_file", "created_at"},
    "HouseOut": {"id", "name", "my_role", "member_count", "is_default", "member_avatars"},
    "ItemOut": {
        "id", "house_id", "space_id", "name", "quantity", "unit", "price",
        "min_stock", "category_id", "subcategory_id", "short_code", "image_file",
        "tags", "tracking_mode", "custom_attributes", "creator_id", "modifier_id",
        "created_at", "updated_at",
    },
    "LoanOut": {
        "id", "house_id", "item_id", "item_name", "status", "quantity",
        "returned_quantity", "borrower_user_id", "borrower_name_snapshot",
        "loaned_at", "returned_at", "due_date", "note",
    },
    "AiConfigOut": {
        "house_id", "is_owner", "providers", "models", "default_chat_model_id",
        "default_vision_model_id", "ai_daily_quota", "ai_daily_used",
        "ai_daily_effective_quota", "family_tz_offset_minutes", "updated_at",
    },
}

# ---- (method, path) → 期望的响应模型名 ----
RESPONSE_MODELS = {
    ("post", "/api/auth/login"): "TokenOut",
    ("get", "/api/auth/me"): "UserOut",
    ("get", "/api/houses"): "HouseOut",
    ("get", "/api/items"): "ItemOut",
    ("get", "/api/items/{item_id}"): "ItemOut",
    ("put", "/api/items/{item_id}"): "ItemOut",
    ("get", "/api/houses/{house_id}/loans"): "LoanOut",
    ("get", "/api/houses/{house_id}/ai-config"): "AiConfigOut",
    ("put", "/api/houses/{house_id}/ai-config"): "AiConfigOut",
}

# ---- (method, path) → 期望的请求体模型名 ----
REQUEST_MODELS = {
    ("post", "/api/items"): "ItemIn",
    ("post", "/api/houses"): "HouseIn",
    ("post", "/api/houses/{house_id}/loans"): "LoanCreateIn",
    ("post", "/api/ai/proxy"): "AiProxyIn",
    ("put", "/api/houses/{house_id}/ai-config"): "AiConfigIn",
}

# ---- 请求体必填字段 ----
REQUEST_REQUIRED = {
    "ItemIn": {"house_id", "name", "space_id"},
    "HouseIn": {"name"},
    "LoanCreateIn": {"item_id"},
    "AiProxyIn": {"house_id", "model", "messages"},
    "AiConfigIn": {"providers", "models"},
}


def _tag(prefix: str) -> str:
    return f"z90-{prefix}-{uuid.uuid4().hex[:8]}"


def _schema() -> dict:
    return app.openapi()


def _components() -> dict:
    return _schema().get("components", {}).get("schemas", {})


def _ref_name(schema: dict) -> str | None:
    ref = schema.get("$ref")
    return ref.split("/")[-1] if ref else None


def _ok_schema(method: str, path: str) -> dict:
    """取 200 响应 schema 的原始 dict（未解引用）。"""
    node = _schema()["paths"][path][method]
    content = node["responses"]["200"].get("content", {})
    return next(iter(content.values()))["schema"]


def _body_schema(method: str, path: str) -> dict:
    node = _schema()["paths"][path][method]
    content = node["requestBody"]["content"]
    return next(iter(content.values()))["schema"]


# ---------------- 1) 端点存在 ----------------


def test_01_openapi_schema_generates():
    schema = _schema()
    assert schema.get("openapi", "").startswith("3.")
    assert len(schema.get("paths", {})) > 50  # 端点被大面积删改时立即报警
    assert "schemas" in schema.get("components", {})


def test_02_key_endpoints_present():
    paths = _schema()["paths"]
    missing = [
        f"{m.upper()} {p}" for m, p in KEY_ENDPOINTS if m not in paths.get(p, {})
    ]
    assert not missing, f"关键端点缺失/被改名：{missing}"


# ---------------- 2) 形状契约 ----------------


def test_03_response_shape_fields():
    comps = _components()
    problems = []
    for (method, path), model in RESPONSE_MODELS.items():
        raw = _ok_schema(method, path)
        name = _ref_name(raw)
        if name is None and raw.get("type") == "array":
            name = _ref_name(raw.get("items", {}))
        if name != model:
            problems.append(f"{method.upper()} {path} 响应模型 {name} != {model}")
            continue
        props = set(comps.get(model, {}).get("properties", {}).keys())
        missing = RESPONSE_FIELDS[model] - props
        if missing:
            problems.append(f"{model} 缺字段 {sorted(missing)}")
    assert not problems, "响应形状契约被破坏：" + "；".join(problems)


def test_04_request_body_required_fields():
    comps = _components()
    problems = []
    for (method, path), model in REQUEST_MODELS.items():
        raw = _body_schema(method, path)
        if _ref_name(raw) != model:
            problems.append(f"{method.upper()} {path} 请求体 {_ref_name(raw)} != {model}")
            continue
        required = set(comps.get(model, {}).get("required", []))
        missing = REQUEST_REQUIRED[model] - required
        if missing:
            problems.append(f"{model} 必填字段缺失 {sorted(missing)}")
    assert not problems, "请求体契约被破坏：" + "；".join(problems)


def test_05_ai_config_carries_usage_numbers():
    """v1.15.0 E-12：配额与用量是只读数字，必须始终出现在响应模型里。"""
    props = set(_components()["AiConfigOut"]["properties"].keys())
    assert {"ai_daily_quota", "ai_daily_used", "ai_daily_effective_quota"} <= props
    # 不记 prompt 内容：响应模型里不得出现任何提示词/消息体字段
    assert not (props & {"prompt", "messages", "content", "last_prompt"})


# ---------------- 3) 线上形状 ----------------


def test_06_live_health_shape():
    r = client.get("/api/health")
    assert r.status_code == 200, r.text
    body = r.json()
    assert {"status", "version", "schema_version", "min_client_version"} <= set(body)


def test_07_live_ai_config_shape():
    h, _ = make_user(_tag("owner"))
    house = new_house(h, _tag("h"))
    r = client.get(f"/api/houses/{house}/ai-config", headers=h)
    assert r.status_code == 200, r.text
    body = r.json()
    assert set(RESPONSE_FIELDS["AiConfigOut"]) <= set(body)
    # 屋主未单独设配额时，生效上限 = 服务端默认（与 _QUOTA_DEFAULT 同源）
    from app.routers.ai import _QUOTA_DEFAULT

    assert body["ai_daily_quota"] is None
    assert body["ai_daily_effective_quota"] == _QUOTA_DEFAULT
    assert body["ai_daily_used"] == 0
