"""家庭 AI 配置 + 推理代理（v7 / 计划 D 组）。

- Key 只存服务端 house_ai_config.config_json，永不下发；成员读脱敏版，屋主读占位版
- proxy：成员可用，house_id 必须过 membership 闸（A 家庭配置不能给 B 家庭用）；
  按 body.model（上游 modelId）匹配 config.models[].model_id 找 provider，
  注入 api_key + custom_headers 后 httpx 转发，原样回传；上游错误只透 message（脱敏）
- 限流：进程内按 user_id 记连续失败（沿用 FailureLimiter 模式，单 worker 假设）；
  成功 clear，连续失败锁定后 429。非流式（现有 5 处调用均一次性 POST）
"""
import json
import logging

import httpx
from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session

from .. import models, schemas
from ..deps import ROLE_ORDER, get_current_user, get_db, get_membership
from ..rate_limit import FailureLimiter

router = APIRouter(prefix="/api", tags=["ai"])

log = logging.getLogger("tidy.ai")
_TIMEOUT = 60.0
_KEY_PLACEHOLDER = "******"

# 进程内失败限流：按 user_id 记连续失败，5 次锁 5 分钟（与邀请码 limiter 同假设：单 worker）
proxy_limiter = FailureLimiter(max_failures=5, lock_seconds=300)


def _load_config(db: Session, house_id: str) -> models.HouseAiConfig | None:
    return db.get(models.HouseAiConfig, house_id)


def _config_dict(cfg: models.HouseAiConfig | None) -> dict:
    if not cfg:
        return {}
    try:
        data = json.loads(cfg.config_json or "{}")
    except json.JSONDecodeError:
        log.warning("corrupted ai config json for house=%s", cfg.house_id)
        return {}
    return data if isinstance(data, dict) else {}


def _is_owner(membership: models.HouseMembership) -> bool:
    return ROLE_ORDER.get(membership.role, -1) >= ROLE_ORDER["owner"]


# ---------- 配置读写 ----------

@router.get("/houses/{house_id}/ai-config", response_model=schemas.AiConfigOut)
def get_ai_config(
    house_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """成员可读脱敏版；屋主读完整字段但 key 用 ****** 占位。"""
    m = get_membership(db, user, house_id)
    owner = _is_owner(m)
    cfg = _load_config(db, house_id)
    data = _config_dict(cfg)

    providers_out = []
    for p in data.get("providers") or []:
        if not isinstance(p, dict):
            continue
        out = {
            "id": p.get("id", ""),
            "name": p.get("name", ""),
            "api_path": p.get("api_path", "/chat/completions"),
            "is_enabled": bool(p.get("is_enabled", True)),
            "sort_order": p.get("sort_order", 0),
            "has_key": bool(p.get("api_key")) or bool(p.get("built_in_api_key")),
            # 脱敏：任何情况下都不下发真实 key
            "api_key": _KEY_PLACEHOLDER if p.get("api_key") else "",
        }
        if owner:
            out["api_base_url"] = p.get("api_base_url", "")
            out["custom_headers"] = p.get("custom_headers", "{}")
            out["built_in_api_key"] = (
                _KEY_PLACEHOLDER if p.get("built_in_api_key") else ""
            )
        providers_out.append(out)

    return schemas.AiConfigOut(
        house_id=house_id,
        is_owner=owner,
        providers=providers_out,
        models=data.get("models") or [],
        default_chat_model_id=data.get("default_chat_model_id", ""),
        default_vision_model_id=data.get("default_vision_model_id", ""),
        updated_at=cfg.updated_at if cfg else None,
    )


@router.put("/houses/{house_id}/ai-config", response_model=schemas.AiConfigOut)
def put_ai_config(
    house_id: str,
    body: schemas.AiConfigIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """仅屋主写入。api_key 为 ****** 占位时保留原值（避免占位串覆盖真 Key）。"""
    m = get_membership(db, user, house_id)
    if not _is_owner(m):
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="只有屋主可以配置家庭 AI")

    cfg = _load_config(db, house_id)
    old = _config_dict(cfg)
    old_keys = {
        p.get("id"): p.get("api_key", "")
        for p in (old.get("providers") or [])
        if isinstance(p, dict)
    }
    old_builtin = {
        p.get("id"): p.get("built_in_api_key", "")
        for p in (old.get("providers") or [])
        if isinstance(p, dict)
    }

    new_providers = []
    for p in body.providers:
        if not isinstance(p, dict):
            continue
        item = dict(p)
        pid = item.get("id", "")
        # 占位串不覆盖：保留原 Key / 内置 Key
        if item.get("api_key") == _KEY_PLACEHOLDER:
            item["api_key"] = old_keys.get(pid, "")
        if item.get("built_in_api_key") == _KEY_PLACEHOLDER:
            item["built_in_api_key"] = old_builtin.get(pid, "")
        new_providers.append(item)

    data = {
        "providers": new_providers,
        "models": body.models,
        "default_chat_model_id": body.default_chat_model_id,
        "default_vision_model_id": body.default_vision_model_id,
    }
    blob = json.dumps(data, ensure_ascii=False)
    if cfg is None:
        cfg = models.HouseAiConfig(
            house_id=house_id, config_json=blob, updated_by=user.id
        )
        db.add(cfg)
    else:
        cfg.config_json = blob
        cfg.updated_by = user.id
    db.commit()
    db.refresh(cfg)

    # 回读脱敏版（复用 GET 的脱敏逻辑）
    return get_ai_config(house_id, user, db)


@router.post("/houses/{house_id}/ai-config/test", response_model=schemas.AiTestOut)
def test_ai_config(
    house_id: str,
    body: schemas.AiTestIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """仅屋主：用保存的 Key 发 max_tokens=5 探测上游连通性。"""
    m = get_membership(db, user, house_id)
    if not _is_owner(m):
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="只有屋主可以测试家庭 AI")
    data = _config_dict(_load_config(db, house_id))
    provider = next(
        (p for p in (data.get("providers") or []) if isinstance(p, dict) and p.get("id") == body.provider_id),
        None,
    )
    if not provider:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="提供商不存在")

    key = provider.get("api_key") or provider.get("built_in_api_key") or ""
    if not key:
        return schemas.AiTestOut(ok=False, message="尚未配置 Key，请先填写并保存")
    base = (provider.get("api_base_url") or "").rstrip("/")
    path = provider.get("api_path") or "/chat/completions"
    if not base.startswith("http"):
        return schemas.AiTestOut(ok=False, message="接口地址无效，请检查 Base URL")
    headers = {"Authorization": f"Bearer {key}", "Content-Type": "application/json"}
    headers.update(_custom_headers(provider))
    payload = {"model": body.model_id, "messages": [{"role": "user", "content": "hi"}], "max_tokens": 5}
    try:
        with httpx.Client(timeout=_TIMEOUT) as client:
            resp = client.post(base + path, headers=headers, json=payload)
        if resp.status_code < 400:
            return schemas.AiTestOut(ok=True, message="连接成功")
        return schemas.AiTestOut(ok=False, message=_sanitize(_upstream_message(resp), key))
    except httpx.HTTPError as e:
        return schemas.AiTestOut(ok=False, message=_sanitize(f"连接失败：{e}", key))


# ---------- 推理代理 ----------

def _custom_headers(provider: dict) -> dict:
    raw = provider.get("custom_headers") or "{}"
    try:
        parsed = json.loads(raw) if isinstance(raw, str) else raw
        return parsed if isinstance(parsed, dict) else {}
    except json.JSONDecodeError:
        return {}


def _upstream_message(resp: httpx.Response) -> str:
    """从上游错误响应里取可读 message，避免回传整包可能含敏感信息的原文。"""
    try:
        body = resp.json()
        err = body.get("error") if isinstance(body, dict) else None
        if isinstance(err, dict) and err.get("message"):
            return f"上游错误：{err['message']}"
    except (ValueError, AttributeError):
        pass
    return f"上游返回 {resp.status_code}"


def _sanitize(text: str, key: str) -> str:
    """错误文案脱敏：绝不把 Key 带回客户端。"""
    if key and key in text:
        text = text.replace(key, "***")
    return text[:500]


@router.post("/ai/proxy")
def ai_proxy(
    body: schemas.AiProxyIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """家庭成员推理代理：house_id 必须过成员闸；按 model 匹配 provider 注入 Key 转发。"""
    if proxy_limiter.remaining_lock(user.id) > 0:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="请求过于频繁，请稍后再试",
        )
    get_membership(db, user, body.house_id)  # 家庭隔离：非成员 404
    data = _config_dict(_load_config(db, body.house_id))

    # 按 model（modelId）在 models 里找 provider_id，再取 provider。
    model = next(
        (m for m in (data.get("models") or []) if isinstance(m, dict) and m.get("model_id") == body.model),
        None,
    )
    if not model:
        proxy_limiter.record_failure(user.id)
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="家庭 AI 未配置该模型，请在 AI 设置中配置")
    provider = next(
        (p for p in (data.get("providers") or [])
         if isinstance(p, dict) and p.get("id") == model.get("provider_id") and p.get("is_enabled", True)),
        None,
    )
    if not provider:
        proxy_limiter.record_failure(user.id)
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="模型的提供商已禁用或未配置")
    key = provider.get("api_key") or provider.get("built_in_api_key") or ""
    if not key:
        proxy_limiter.record_failure(user.id)
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="家庭 AI 尚未配置 Key")

    base = (provider.get("api_base_url") or "").rstrip("/")
    if not base.startswith("http"):
        proxy_limiter.record_failure(user.id)
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="家庭 AI 接口地址无效")
    path = provider.get("api_path") or "/chat/completions"

    # 构造转发 body：剔除 house_id，其余原样透传（含 extra allow 的 top_p 等）。
    payload = body.model_dump(exclude={"house_id"}, exclude_none=True)
    headers = {"Authorization": f"Bearer {key}", "Content-Type": "application/json"}
    headers.update(_custom_headers(provider))

    try:
        with httpx.Client(timeout=_TIMEOUT) as client:
            resp = client.post(base + path, headers=headers, json=payload)
        resp.raise_for_status()
        proxy_limiter.clear(user.id)
        return resp.json()
    except httpx.HTTPStatusError as e:
        proxy_limiter.record_failure(user.id)
        message = _sanitize(_upstream_message(e.response), key)
        raise HTTPException(status_code=e.response.status_code, detail=message)
    except httpx.HTTPError as e:
        proxy_limiter.record_failure(user.id)
        raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail=_sanitize(f"上游服务不可用：{e}", key))
    except ValueError:
        proxy_limiter.record_failure(user.id)
        raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail="上游返回了无法解析的响应")
