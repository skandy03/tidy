"""家庭 AI 配置 + 推理代理（v7 / 计划 D 组）。

- Key 只存服务端 house_ai_config.config_json，永不下发；成员读脱敏版，屋主读占位版
- proxy：editor 及以上成员可用（viewer 403，v1.13.12 第 2 项），house_id 必须过
  membership 闸（A 家庭配置不能给 B 家庭用）；
  按 body.model（上游 modelId）匹配 config.models[].model_id 找 provider，
  注入 api_key + custom_headers 后 httpx 转发，原样回传；上游错误只透 message（脱敏）
- 限流：进程内按 user_id 记连续失败（沿用 FailureLimiter 模式，单 worker 假设）；
  成功 clear，连续失败锁定后 429。非流式（现有 5 处调用均一次性 POST）
"""
import json
import ipaddress
import logging
import os
import socket
import uuid
from datetime import datetime, timedelta
from urllib.parse import urlsplit

import httpx
from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import text
from sqlalchemy.exc import OperationalError
from sqlalchemy.orm import Session

from .. import models, schemas
from ..database import WriteSessionLocal
from ..deps import ROLE_ORDER, get_current_user, get_db, get_membership
from ..net_guard import pinned_sync_transport
from ..observability import audit_event
from ..rate_limit import FailureLimiter
from ..timeutil import utc_now_naive

router = APIRouter(prefix="/api", tags=["ai"])

log = logging.getLogger("tidy.ai")
_TIMEOUT = 60.0
_KEY_PLACEHOLDER = "******"

# 进程内失败限流：按 user_id 记连续失败，5 次锁 5 分钟（与邀请码 limiter 同假设：单 worker）
proxy_limiter = FailureLimiter(max_failures=5, lock_seconds=300)

# ---- v1.11.8 D2 家庭 AI 每日配额（v1.12.1 本地日界） ----
# 按 (house_id, 客户端本地自然日) 计数；offset 缺省 0 = UTC 自然日（旧客户端兼容）。
# 上限读 house_ai_config.ai_daily_quota，NULL 时回落环境变量 AI_DAILY_QUOTA（默认 100）。
# 配额是保护家庭共享 Key 的用量闸，与 proxy_limiter（连续失败熔断）正交。
_QUOTA_DEFAULT = int(os.environ.get("AI_DAILY_QUOTA", "100"))


def _usage_day(tz_offset_minutes: int = 0) -> str:
    """配额按客户端本地自然日（沿用 loans._local_today / stats 的偏移折算口径）。"""
    return (utc_now_naive() + timedelta(minutes=tz_offset_minutes)).date().isoformat()


def _effective_daily_quota(db: Session, house_id: str) -> int:
    cfg = _load_config(db, house_id)
    if cfg is not None and cfg.ai_daily_quota is not None:
        return cfg.ai_daily_quota
    return _QUOTA_DEFAULT


def _today_usage(db: Session, house_id: str, tz_offset_minutes: int = 0) -> int:
    row = (
        db.query(models.AiDailyUsage)
        .filter(
            models.AiDailyUsage.house_id == house_id,
            models.AiDailyUsage.day == _usage_day(tz_offset_minutes),
        )
        .first()
    )
    return row.used if row else 0


def _reserve_quota(
    house_id: str, tz_offset_minutes: int, limit: int
) -> tuple[bool, bool, str | None]:
    """家庭 AI 配额原子预占（P2-7，v1.13.0 B 批；v1.15.0 S3 fail-closed + 预占日）。

    在**独立写事务**里 `BEGIN IMMEDIATE` 取写锁后做条件 UPSERT
    （`used < :limit` 才 +1），返回 `(allowed, reserved, day)`：
    - `allowed=True` 可转发；`reserved=True` 本次确已 +1，上游失败须 `_release_quota` 扣回；
    - `allowed=False` 已达上限（rowcount=0），调用方应 429。
    - `day` 为本次预占的自然日（客户端本地日），`reserved=True` 时无理；
      上游失败时应以此传给 `_release_quota` 按预占日扣回（跨 0 点不偏差）。

    为何不用请求级 `get_db_write`：预占只需单条原子语句，用独立短事务可在上游转发前
    释放写锁，避免跨 LLM 上游调用长时间持有 SQLite 写锁、阻塞同家庭其他写请求（B3）。
    条件 UPSERT 的 `WHERE used < :limit` 本身即原子闸，`BEGIN IMMEDIATE` 保证快照新鲜、
    无「读快照过期（SQLITE_BUSY_SNAPSHOT）」竞态。与 proxy_limiter（失败熔断）正交。
    取写锁失败（极端锁忙）改为 fail-closed：抛 429 「服务繁忙，请稍后重试」，
    不再放行不计数（过去会超发家庭共享 Key 的每日容额）。
    """
    with WriteSessionLocal() as wdb:
        try:
            wdb.execute(text("BEGIN IMMEDIATE"))
        except OperationalError as exc:
            # v1.15.0 S3 fail-closed：极端锁忙（5s busy_timeout 仍拿不到）不再
            # 「放行不计数」（过去会超发家庭共享 Key 的每日容额），
            # 改为明确 429 「服务繁忙」让客户端稍后重试。
            log.warning("[ai] 配额预占取写锁失败 house=%s err=%s", house_id, exc)
            raise HTTPException(
                status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                detail="服务繁忙，请稍后重试",
                headers={"X-Tidy-Rate-Reason": "busy"},
            ) from exc
        day = _usage_day(tz_offset_minutes)
        try:
            res = wdb.execute(
                text(
                    "INSERT INTO ai_daily_usage (id, house_id, day, used) "
                    "VALUES (:i, :h, :d, 1) "
                    "ON CONFLICT(house_id, day) DO UPDATE SET used = used + 1 "
                    "WHERE ai_daily_usage.used < :limit"
                ),
                {
                    "i": str(uuid.uuid4()),
                    "h": house_id,
                    "d": day,
                    "limit": limit,
                },
            )
            wdb.commit()
            ok = res.rowcount > 0
            return ok, ok, day
        except Exception as exc:  # noqa: BLE001 预占失败仅告警，不阻断主响应
            wdb.rollback()
            log.warning("[ai] 配额预占失败 house=%s err=%s", house_id, exc)
            return True, False, None


def _release_quota(house_id: str, tz_offset_minutes: int, day: str) -> None:
    """上游失败时扣回预占（P2-7）：把 `used` -1，下限 0，与「200 才计数」语义对齐。

    v1.15.0 S3：`day` 为预占日（由 _reserve_quota 返回），而非当前日——预占在
    23:59、扣回在 00:01 跨 0 点时，过去按当前日扣会遇到「预占日未扣回”的计数泄漏。
    用独立写事务（同 _reserve_quota），不与请求会话的读快照纠缠。
    """
    with WriteSessionLocal() as wdb:
        try:
            wdb.execute(text("BEGIN IMMEDIATE"))
        except OperationalError:
            return
        try:
            wdb.execute(
                text(
                    "UPDATE ai_daily_usage SET used = used - 1 "
                    "WHERE house_id = :h AND day = :d AND used > 0"
                ),
                {"h": house_id, "d": day},
            )
            wdb.commit()
        except Exception as exc:  # noqa: BLE001
            wdb.rollback()
            log.warning("[ai] 配额扣回失败 house=%s err=%s", house_id, exc)


def _load_config(db: Session, house_id: str) -> models.HouseAiConfig | None:
    return db.get(models.HouseAiConfig, house_id)


def _resolve_tz(db: Session, house_id: str, request_offset: int) -> int:
    """P2-5（v1.13.0 C 批）：配额日界时区解析——家庭可信时区优先，NULL 回退客户端请求偏移（B9）。

    老客户端不传 `family_tz_offset_minutes`、服务端无该列值时为 NULL → 行为与 v1.12.2 完全一致。
    伪造客户端偏移不再能绕过家庭配额日界（可信日界由屋主持久化在 house_ai_config）。

    v1.13.11 第 9 项（M-12）：家庭没配可信时区时，客户端偏移**不再无条件采信**——
    换 offset 就能把同一天算成两个自然日、把配额近乎翻倍。现在只有
    「|offset| ≤ 14h 且与服务端本地时区相差 ≤ 1 小时」才采信，否则钳到服务端本地
    时区偏移并记日志（缺省 Asia/Shanghai）。
    注：容差取 1 小时而非 1 天——合法偏移上限 ±14h，与任何服务端时区相差都 < 1 天，
    按「≤ 1 天」判等于不设闸（攻击原样成立）。
    """
    cfg = _load_config(db, house_id)
    if cfg is not None and cfg.tz_offset_minutes is not None:
        return cfg.tz_offset_minutes
    server = _server_tz_offset()
    if (
        abs(request_offset) > MAX_CLIENT_TZ_OFFSET
        or abs(request_offset - server) > TZ_CLAMP_TOLERANCE_MINUTES
    ):
        log.warning(
            "[ai] 配额日界时区钳制 house=%s client=%s server=%s",
            house_id, request_offset, server,
        )
        return server
    return request_offset


MAX_CLIENT_TZ_OFFSET = 14 * 60        # 客户端可声称的偏移上限（±14h，与 Query 闸一致）
TZ_CLAMP_TOLERANCE_MINUTES = 60       # 与服务端本地时区允许的偏差（跨时区旅行/夏令时）
DEFAULT_SERVER_TZ_OFFSET = 8 * 60     # 读不到服务端本地时区时的缺省（Asia/Shanghai）


def _server_tz_offset() -> int:
    """服务端本地时区偏移（分钟）；容器里常是 UTC，读不到按 Asia/Shanghai 缺省。"""
    try:
        off = datetime.now().astimezone().utcoffset()
    except (OSError, ValueError):
        return DEFAULT_SERVER_TZ_OFFSET
    if off is None:
        return DEFAULT_SERVER_TZ_OFFSET
    return int(off.total_seconds() // 60)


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
    tz_offset_minutes: int = Query(0, ge=-840, le=840),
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

    # v1.13.8 第 9 项 9.3：models 数组白名单脱敏，viewer 不得从模型元数据读到 api_key
    # v1.13.9 第 5 项：补回 "type"——缺它会让客户端 `type ?? 'chat'` 把 vision 模型
    # 静默降级为 chat（v1.13.8 引入的数据损坏回归）
    allowed_model_keys = frozenset({
        "model_id", "provider_id", "name", "description", "is_enabled",
        "sort_order", "context_window", "max_tokens", "type",
    })
    models_out = [
        {k: v for k, v in m.items() if k in allowed_model_keys}
        for m in (data.get("models") or []) if isinstance(m, dict)
    ]
    return schemas.AiConfigOut(
        house_id=house_id,
        is_owner=owner,
        providers=providers_out,
        models=models_out,
        default_chat_model_id=data.get("default_chat_model_id", ""),
        default_vision_model_id=data.get("default_vision_model_id", ""),
        updated_at=cfg.updated_at if cfg else None,
        ai_daily_quota=cfg.ai_daily_quota if cfg else None,
        # P2-5：成员看到的计数用家庭可信时区（与配额日界一致，§四.3）；NULL 回退请求偏移
        ai_daily_used=_today_usage(db, house_id, _resolve_tz(db, house_id, tz_offset_minutes)),
        family_tz_offset_minutes=cfg.tz_offset_minutes if cfg else None,
        # v1.15.0 E-12：生效上限（含服务端默认回退），仅数字供客户端展示与软提醒
        ai_daily_effective_quota=_effective_daily_quota(db, house_id),
    )


@router.put("/houses/{house_id}/ai-config", response_model=schemas.AiConfigOut)
def put_ai_config(
    house_id: str,
    body: schemas.AiConfigIn,
    tz_offset_minutes: int = Query(0, ge=-840, le=840),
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
    # v1.11.8 D2：None = 不改（保留现值/默认）；0 = 不限；>0 = 上限（schema 已校验 0..100000）
    if body.ai_daily_quota is not None:
        cfg.ai_daily_quota = body.ai_daily_quota
    # v11（P2-5）：None = 不改（保留现值/NULL=跟随请求偏移）；范围 -840..840（schema 已校验）。屋主独占写（B11）
    # v1.13.0 C 批：reset_family_tz_offset=true 显式清回 NULL（None=不改 无法表达「显式清空」）。
    if body.reset_family_tz_offset:
        cfg.tz_offset_minutes = None
    elif body.family_tz_offset_minutes is not None:
        cfg.tz_offset_minutes = body.family_tz_offset_minutes
    db.commit()
    db.refresh(cfg)
    audit_event("house.ai_config_updated", house_id=house_id, actor_id=user.id, providers=len(new_providers))

    # 回读脱敏版（复用 GET 的脱敏逻辑）
    return get_ai_config(house_id, tz_offset_minutes, user, db)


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
    problem, host, pinned_ips = _validate_upstream_host(base)  # v1.13.10 S2 + v1.14.0 S2
    if problem:
        return schemas.AiTestOut(ok=False, message=problem)
    path = provider.get("api_path") or "/chat/completions"
    problem = _upstream_path_problem(path, base)  # v1.14.0 S1：路径防主机改写
    if problem:
        return schemas.AiTestOut(ok=False, message=problem)
    headers = {"Authorization": f"Bearer {key}", "Content-Type": "application/json"}
    headers.update(_custom_headers(provider))
    payload = {"model": body.model_id, "messages": [{"role": "user", "content": "hi"}], "max_tokens": 5}
    try:
        with httpx.Client(
            timeout=_TIMEOUT, follow_redirects=False,
            transport=pinned_sync_transport(host, pinned_ips) if pinned_ips else None,
        ) as client:
            resp = client.post(base + path, headers=headers, json=payload)
        if resp.status_code < 400:
            return schemas.AiTestOut(ok=True, message="连接成功")
        return schemas.AiTestOut(ok=False, message=_sanitize(_upstream_message(resp), key))
    except httpx.HTTPError as e:
        return schemas.AiTestOut(ok=False, message=_sanitize(f"连接失败：{e}", key))


# ---------- 推理代理 ----------

# ---------- v1.13.10 第 2 项（E-5）：上游地址 SSRF 闸 ----------
# 屋主可配置 api_base_url；此前仅 startswith("http") 即放行，可指向内网/回环探测或打内网服务。
# 默认拒绝私网/回环/链路本地（含域名解析结果）；本地 Ollama/LM Studio 用显式开关放行。
_ALLOW_PRIVATE_ENV = "TIDY_AI_ALLOW_PRIVATE_NETWORK"
_BLOCKED_CUSTOM_HEADERS = {"authorization", "host", "content-length", "transfer-encoding"}
_LOCAL_HOST_SUFFIXES = (".local", ".localhost", ".internal", ".lan")
_LOCAL_HOSTS = {"localhost", "localhost.localdomain", "ip6-localhost", "0.0.0.0", "::", "::1"}


def _private_network_allowed() -> bool:
    return (os.environ.get(_ALLOW_PRIVATE_ENV) or "").strip().lower() in ("1", "true", "yes", "on")


def _ip_is_blocked(ip) -> bool:
    return bool(
        ip.is_private
        or ip.is_loopback
        or ip.is_link_local
        or ip.is_reserved
        or ip.is_multicast
        or ip.is_unspecified
    )


def _validate_upstream_host(base: str) -> tuple[str | None, str, list[str]]:
    """v1.14.0 S2：校验上游主机并一次性返回已验 IP，供建连绑定防 DNS Rebinding。

    返回 (problem, host, pinned_ips)。pinned_ips 非空时，出网点必须使用
    pinned_sync_transport(host, pinned_ips) 绑定 TCP 建连，避免校验与建连之间
    域名改指向内网（TOCTOU）。
    """
    parts = urlsplit(base or "")
    if parts.scheme not in ("http", "https") or not parts.hostname:
        return "接口地址无效，请检查 Base URL", "", []
    if parts.username or parts.password:
        return "接口地址无效，请检查 Base URL", "", []
    host = parts.hostname.strip().lower()
    if _private_network_allowed():
        return None, host, []
    if host in _LOCAL_HOSTS or host.endswith(_LOCAL_HOST_SUFFIXES):
        return "接口地址不允许指向内网", host, []
    try:
        literal = ipaddress.ip_address(host)
    except ValueError:
        literal = None
    if literal is not None:
        if _ip_is_blocked(literal):
            return "接口地址不允许指向内网", host, []
        return None, host, [str(literal)]
    # 域名：解析后校验，防 DNS 指向内网。
    # v1.15.4 A7：解析失败改为 fail-closed——此前返回空 pinned_ips 走未钉直连，
    # DNS 故障/被劫持时整道 SSRF 闸被绕过。
    try:
        infos = socket.getaddrinfo(host, None)
    except OSError:
        return "接口地址无法解析，请检查网络或 Base URL", host, []
    pinned: list[str] = []
    for info in infos:
        addr = info[4][0]
        try:
            ip = ipaddress.ip_address(addr)
        except ValueError:
            continue
        if _ip_is_blocked(ip):
            return "接口地址不允许指向内网", host, []
        value = str(ip)
        if value not in pinned:
            pinned.append(value)
    return None, host, pinned


def _upstream_base_problem(base: str) -> str | None:
    """返回上游地址的问题描述；None = 可用。供 test_ai_config（转 message）与 proxy（转 400）。"""
    return _validate_upstream_host(base)[0]


def _upstream_path_problem(path: str, base: str = "") -> str | None:
    """v1.14.0 S1：api_path 不得改写上游主机或注入控制字符。

    典型攻击：base=https://trusted.example/v1，api_path=@evil.example/chat
    → 拼接为 https://trusted.example/v1@evil.example/chat，主机变成 evil.example，
    Authorization: Bearer <家庭 AI Key> 随之外泄。
    """
    if not isinstance(path, str) or not path.startswith("/") or path.startswith("//"):
        return "接口路径无效，请检查 API Path"
    if (
        "@" in path
        or "\\" in path
        or ".." in path
        or any(ord(ch) < 0x20 or ord(ch) == 0x7F or ch.isspace() for ch in path)
    ):
        return "接口路径无效，请检查 API Path"
    if base:
        # v1.15.4 A7：拼接后只做主机结构比对，不再复用会触发 DNS 解析的 SSRF 闸
        # （否则解析失败会被误报成「接口路径无效」，且纯函数测试依赖外网 DNS）。
        origin = urlsplit(base)
        joined = urlsplit(base.rstrip("/") + path)
        if (
            joined.scheme != origin.scheme
            or joined.hostname != origin.hostname
            or joined.port != origin.port
        ):
            return "接口路径无效，请检查 API Path"
    return None


def _custom_headers(provider: dict) -> dict:
    raw = provider.get("custom_headers") or "{}"
    try:
        parsed = json.loads(raw) if isinstance(raw, str) else raw
        headers = parsed if isinstance(parsed, dict) else {}
    except json.JSONDecodeError:
        return {}
    # v1.13.10 第 2 项：禁止自定义头覆盖鉴权/宿主头（大小写不敏感）
    return {
        k: v
        for k, v in headers.items()
        if isinstance(k, str) and k.strip().lower() not in _BLOCKED_CUSTOM_HEADERS
    }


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
    membership = get_membership(db, user, body.house_id)  # 家庭隔离：非成员 404
    # v1.13.12 第 2 项：只读成员（viewer）不可使用家庭 AI —— 防止只读成员烧家庭 Key 与配额
    if ROLE_ORDER.get(membership.role, -1) < ROLE_ORDER["editor"]:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN, detail="只读成员不可使用家庭 AI"
        )
    data = _config_dict(_load_config(db, body.house_id))

    # 按 model（modelId）在 models 里找 provider_id，再取 provider。
    model = next(
        (m for m in (data.get("models") or []) if isinstance(m, dict) and m.get("model_id") == body.model),
        None,
    )
    if not model:
        # P2-8：配置类确定性错误（重试必再失败）不计入失败限流，与「配额超限不计失败」同口径
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="家庭 AI 未配置该模型，请在 AI 设置中配置")
    provider = next(
        (p for p in (data.get("providers") or [])
         if isinstance(p, dict) and p.get("id") == model.get("provider_id") and p.get("is_enabled", True)),
        None,
    )
    if not provider:
        # P2-8：配置类确定性错误不计入失败限流
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="模型的提供商已禁用或未配置")
    key = provider.get("api_key") or provider.get("built_in_api_key") or ""
    if not key:
        # P2-8：配置类确定性错误不计入失败限流
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="家庭 AI 尚未配置 Key")

    # v1.13.12 第 2 项：配置类确定性错误（SSRF/Base URL 非法等）全部前置到配额预占之前。
    # 此前预占先于校验：400 直接返回时 reserved=True 的预占不会扣回，重复触发可耗尽家庭配额
    base = (provider.get("api_base_url") or "").rstrip("/")
    problem, host, pinned_ips = _validate_upstream_host(base)  # v1.13.10 S2 + v1.14.0 S2
    if problem:
        # P2-8：配置类确定性错误不计入失败限流
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST, detail=f"家庭 AI {problem}"
        )
    path = provider.get("api_path") or "/chat/completions"
    path_problem = _upstream_path_problem(path, base)  # v1.14.0 S1
    if path_problem:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"家庭 AI {path_problem}",
        )

    # v1.11.8 D2 家庭 AI 每日配额：转发上游前**原子预占**（P2-7，v1.13.0 B 批）。
    # 语义：0=不限；>0=条件 UPSERT（used < limit 才 +1）预占，rowcount=0 即已达上限 → 429。
    # 与 proxy_limiter（失败熔断）正交；配置类错误/配额超限均不计入失败限流（P2-8）。
    limit = _effective_daily_quota(db, body.house_id)
    tz = _resolve_tz(db, body.house_id, body.tz_offset_minutes)
    reserved = False
    if limit > 0:
        allowed, reserved, quota_day = _reserve_quota(body.house_id, tz, limit)
        if not allowed:
            used = _today_usage(db, body.house_id, tz)
            # v1.13.9 第 4 项：配额类 429 的 Retry-After 指向家庭本地次日 0 点
            # （此前中间件一刀切 300 秒，与「请明日 0 点后重试」文案矛盾）
            local_now = utc_now_naive() + timedelta(minutes=tz)
            reset_at = (local_now + timedelta(days=1)).replace(
                hour=0, minute=0, second=0, microsecond=0
            )
            retry_after = max(60, int((reset_at - local_now).total_seconds()))
            raise HTTPException(
                status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                detail=f"今日家庭 AI 用量已达上限（{used}/{limit}），请明日 0 点后重试",
                headers={
                    "X-Tidy-Rate-Reason": "quota",
                    "Retry-After": str(retry_after),
                },
            )

    # 构造转发 body：剔除 house_id 与本地日界参数，其余原样透传（含 extra allow 的 top_p 等）。
    payload = body.model_dump(exclude={"house_id", "tz_offset_minutes"}, exclude_none=True)
    headers = {"Authorization": f"Bearer {key}", "Content-Type": "application/json"}
    headers.update(_custom_headers(provider))

    try:
        with httpx.Client(
            timeout=_TIMEOUT, follow_redirects=False,
            transport=pinned_sync_transport(host, pinned_ips) if pinned_ips else None,
        ) as client:
            resp = client.post(base + path, headers=headers, json=payload)
        resp.raise_for_status()
        result = resp.json()
        # 上游 200 且 JSON 可解析后**再**清失败限流（9.3：避免解析失败时误清）
        proxy_limiter.clear(user.id)
        # 上游 200 且 JSON 可解析 → 保留预占（解析失败 ValueError 走 except 扣回），
        # 与 P2-7「200 才计数」语义一致：失败既不超发也不冤枉成功请求。
        return result
    except httpx.HTTPStatusError as e:
        if reserved:
            _release_quota(body.house_id, tz, quota_day)
        proxy_limiter.record_failure(user.id)
        message = _sanitize(_upstream_message(e.response), key)
        raise HTTPException(status_code=e.response.status_code, detail=message)
    except httpx.HTTPError as e:
        if reserved:
            _release_quota(body.house_id, tz, quota_day)
        proxy_limiter.record_failure(user.id)
        raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail=_sanitize(f"上游服务不可用：{e}", key))
    except ValueError:
        if reserved:
            _release_quota(body.house_id, tz, quota_day)
        proxy_limiter.record_failure(user.id)
        raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail="上游返回了无法解析的响应")
