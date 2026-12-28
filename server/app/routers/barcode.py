"""家庭公用扫码源（v10）：配置读写/自检 + 服务端三级链代理。

- 一户一行 JSON 配置（house_barcode_config），Key 明文只落此表，读端点一律脱敏；
- 三级链：主国内源 → 备国内源 → Open Food Facts 四库 → UPCitemdb；
- 只做只读查询，所有上游异常内部吞掉，proxy 响应不带上游原文/Key。
"""
import json
import os
import re
import time

import httpx
from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session

from .. import models, schemas
from ..deps import get_current_user, get_db, get_membership
from ..rate_limit import DailyCounter, FailureLimiter
from ..timeutil import utc_now_naive

router = APIRouter(prefix="/api", tags=["barcode"])

_KEY_PLACEHOLDER = "******"
_CN_SOURCES = ("apizero", "apizero-pro", "apibyte", "rollapi")
_KEY_NAMES = _CN_SOURCES
_DEFAULT_CFG = {
    "primary": "apizero", "backup": "apizero-pro", "intl_enabled": True,
    "upc_enabled": False, "keys": {k: "" for k in _CN_SOURCES},
}
_UA = "TidyApp/1.12.0 (self-hosted; contact: local)"
_FACTS = {
    "food": ("world.openfoodfacts.org", "off"),
    "beauty": ("world.openbeautyfacts.org", "beauty"),
    "product": ("world.openproductsfacts.org", "products"),
    "petfood": ("world.openpetfoodfacts.org", "petfood"),
}
_FACTS_ORDER = ("food", "beauty", "product", "petfood")
_OFF_FIELDS = "product_name,brands,quantity,categories,image_front_url,image_url"

barcode_limiter = FailureLimiter(max_failures=5, lock_seconds=300)

# v1.13.11 第 13 项（F2 资损）：扫码 proxy 的日配额（默认 200 次/日）。
# 此前只有「连续失败」限速，没有总量闸——反复扫不同条码可无限消耗上游 Key 额度。
barcode_daily = DailyCounter()
_BARCODE_DAILY_DEFAULT = 200

# v1.13.13 第 3 项：整条三级链的总时长上限（秒）。此前每个源各自 6s 超时，
# 2 个国内源 + 4 个 OFF 库 + UPC 串行可拖到 40s+，请求一直占着工作线程。
_CHAIN_DEADLINE = 10.0
_MIN_CALL_BUDGET = 0.2


def _gs1_check_digit(body: str) -> str:
    """GS1 通用校验位：从右往左权重 3/1 交替（EAN-8 / UPC-A / EAN-13 共用）。"""
    total = 0
    for i, ch in enumerate(reversed(body)):
        total += int(ch) * (3 if i % 2 == 0 else 1)
    return str((10 - total % 10) % 10)


def barcode_checksum_ok(code: str) -> bool:
    """纯数字 8/12/13 位按 EAN/UPC 校验位验真；其它形态不在本闸。"""
    text = str(code or "")
    if not text.isdigit() or len(text) not in (8, 12, 13):
        return True
    return _gs1_check_digit(text[:-1]) == text[-1]


def _call_budget(deadline: float | None) -> float | None:
    """剩余预算；已耗尽则抛 TimeoutError，由上层按「上游失败」吞掉。"""
    if deadline is None:
        return None
    left = deadline - time.monotonic()
    if left <= _MIN_CALL_BUDGET:
        raise TimeoutError("上游查询总时长超限")
    return left


def _get(client, url: str, *, deadline: float | None, **kwargs):
    """带总预算的单次上游请求：timeout 不超过剩余预算。"""
    budget = _call_budget(deadline)
    if budget is not None:
        kwargs["timeout"] = budget
    return client.get(url, **kwargs)


def _is_auth_reject(body: dict, resp) -> bool:
    """上游是否明确拒绝了鉴权（用于 apibyte 请求头鉴权的兼容回退）。"""
    if getattr(resp, "status_code", 200) in (401, 403):
        return True
    if str(body.get("code") or "") in ("401", "403", "10001", "10002", "10003", "10004"):
        return True
    msg = str(body.get("msg") or "").lower()
    return any(t in msg for t in ("key", "密钥", "鉴权", "未授权", "unauthor", "auth"))


def barcode_daily_limit() -> int:
    """TIDY_BARCODE_DAILY_LIMIT（默认 200）；非法/非正值回退默认。"""
    raw = os.environ.get("TIDY_BARCODE_DAILY_LIMIT", "").strip()
    try:
        value = int(raw)
    except (TypeError, ValueError):
        return _BARCODE_DAILY_DEFAULT
    return value if value > 0 else _BARCODE_DAILY_DEFAULT


def _new_client() -> httpx.Client:
    """可 monkeypatch 的 HTTP 客户端工厂（单测注入 FakeClient）。"""
    return httpx.Client(timeout=6.0, headers={"User-Agent": _UA})


def _load_cfg(db: Session, house_id: str) -> dict:
    row = db.get(models.HouseBarcodeConfig, house_id)
    cfg = json.loads(row.config_json) if row and row.config_json else {}
    out = dict(_DEFAULT_CFG)
    out["keys"] = {k: "" for k in _CN_SOURCES}
    out.update({k: v for k, v in cfg.items() if k != "keys"})
    if isinstance(cfg.get("keys"), dict):
        out["keys"].update({k: str(cfg["keys"].get(k) or "") for k in _CN_SOURCES})
    return out


def _out_cfg(db: Session, user: models.User, house_id: str, is_owner: bool) -> schemas.BarcodeConfigOut:
    cfg = _load_cfg(db, house_id)
    row = db.get(models.HouseBarcodeConfig, house_id)
    has_key = {k: bool(v) for k, v in cfg["keys"].items()}
    return schemas.BarcodeConfigOut(
        house_id=house_id,
        is_owner=is_owner,
        primary=cfg["primary"],
        backup=cfg["backup"],
        intl_enabled=bool(cfg["intl_enabled"]),
        upc_enabled=bool(cfg["upc_enabled"]),
        keys={k: (_KEY_PLACEHOLDER if has_key[k] else "") for k in _CN_SOURCES},
        has_key=has_key,
        configured=any(has_key.values()) or bool(cfg["intl_enabled"]),
        updated_at=row.updated_at if row else None,
    )


def _sanitize(msg: str, cfg: dict) -> str:
    """把配置中的明文 Key（含 rollapi 拆出的 app_secret）替换为占位串并截断。"""
    out = str(msg or "")
    for k in _KEY_NAMES:
        val = str((cfg.get("keys") or {}).get(k) or "")
        if not val:
            continue
        if k == "rollapi" and "," in val:
            for part in val.split(",", 1):
                part = part.strip()
                if part:
                    out = out.replace(part, _KEY_PLACEHOLDER)
        out = out.replace(val, _KEY_PLACEHOLDER)
    return out[:200]


def _as_float(v) -> float | None:
    if v is None or isinstance(v, bool):
        return None
    try:
        return float(v)
    except (TypeError, ValueError):
        return None


def _as_str(v) -> str | None:
    if v is None:
        return None
    s = str(v).strip()
    return s or None


def _query_cn(
    client, source: str, key: str, barcode: str, deadline: float | None = None
) -> dict:
    """国内四源只读查询；命中返回 found=True 与归一化字段，未命中返回 {"found": False}。"""
    if source == "apizero":
        r = _get(
            client, "https://v1.apizero.cn/api/barcode-lookup", deadline=deadline,
            params={"barcode": barcode},
            headers={"Authorization": key} if key else {},
        )
        body = r.json()
        if body.get("code") != 0 or not isinstance(body.get("data"), dict):
            raise RuntimeError(body.get("msg") or "apizero 请求失败")
        d = body["data"]
        return {
            "found": bool(d.get("found")),
            "name": _as_str(d.get("name")), "brand": _as_str(d.get("brand")),
            "manufacturer": _as_str(d.get("manufacturer")), "spec": _as_str(d.get("spec")),
            "price": _as_float(d.get("price")), "category": _as_str(d.get("category")),
            "description": _as_str(d.get("description")), "image_url": _as_str(d.get("image")),
        }
    if source == "apizero-pro":
        r = _get(
            client, "https://v1.apizero.cn/api/barcode-gs1", deadline=deadline,
            params={"code": barcode},
            headers={"Authorization": key} if key else {},
        )
        body = r.json()
        if body.get("code") != 0 or not isinstance(body.get("data"), dict):
            raise RuntimeError(body.get("msg") or "apizero-pro 请求失败")
        d = body["data"]
        images = d.get("images") or []
        return {
            "found": bool(d.get("found")),
            "name": _as_str(d.get("name")), "brand": _as_str(d.get("brand")),
            "manufacturer": _as_str(d.get("manufacturer")), "spec": _as_str(d.get("specification")),
            "price": _as_float(d.get("price")), "category": _as_str(d.get("category")),
            "description": _as_str(d.get("feature")),
            "image_url": _as_str(images[0]) if isinstance(images, list) and images else None,
        }
    if source == "apibyte":
        # v1.13.13 第 3 项：Key 不再拼进 URL query（会落进上游/代理访问日志）。
        r = _get(
            client, "https://apione.apibyte.cn/api/barcode", deadline=deadline,
            params={"barcode": barcode},
            headers={"X-API-Key": key} if key else {},
        )
        body = r.json()
        if body.get("code") != 200 and _is_auth_reject(body, r):
            # 兼容兜底：apibyte 是否支持请求头鉴权无法确认，明确鉴权失败时回退一次旧形态。
            r = _get(
                client, "https://apione.apibyte.cn/api/barcode", deadline=deadline,
                params={"key": key, "barcode": barcode},
            )
            body = r.json()
        if body.get("code") != 200 or not isinstance(body.get("data"), dict):
            raise RuntimeError(body.get("msg") or "apibyte 请求失败")
        d = body["data"]
        return {
            "found": bool(d.get("found")),
            "name": _as_str(d.get("goods_name")), "brand": _as_str(d.get("brand")),
            "manufacturer": _as_str(d.get("company")), "spec": _as_str(d.get("specification")),
            "price": _as_float(d.get("price")), "category": _as_str(d.get("category")),
            "description": _as_str(d.get("description")), "image_url": _as_str(d.get("image")),
        }
    if source == "rollapi":
        parts = [p.strip() for p in str(key or "").split(",", 1)]
        if len(parts) != 2 or not parts[0] or not parts[1]:
            raise RuntimeError("rollapi 需要 app_id,app_secret 格式的 Key")
        r = _get(
            client, "https://www.mxnzp.com/api/barcode/goods/details", deadline=deadline,
            params={"barcode": barcode},
            headers={"app_id": parts[0], "app_secret": parts[1]},
        )
        body = r.json()
        if body.get("code") != 1 or not isinstance(body.get("data"), dict):
            raise RuntimeError(body.get("msg") or "rollapi 请求失败")
        d = body["data"]
        return {
            "found": True,
            "name": _as_str(d.get("goodsName")), "brand": _as_str(d.get("brand")),
            "manufacturer": _as_str(d.get("supplier")), "spec": _as_str(d.get("standard")),
            "price": _as_float(d.get("price")), "category": None,
            "description": None, "image_url": None,
        }
    raise RuntimeError(f"未知国内扫码源：{source}")


def _query_off(client, barcode: str, deadline: float | None = None) -> dict | None:
    """Open Food Facts 四级顺序队列；返回命中 dict，或 None(全 miss)，或 raise 需要换库提示。"""
    queue = list(_FACTS_ORDER)
    visited: set[str] = set()
    last_err: Exception | None = None
    while queue:
        tag = queue.pop(0)
        if tag in visited or tag not in _FACTS:
            continue
        visited.add(tag)
        host, bare = _FACTS[tag]
        try:
            r = _get(
                client, f"https://{host}/api/v2/product/{barcode}.json", deadline=deadline,
                params={"fields": _OFF_FIELDS},
            )
            if r.status_code in (429, 503):
                continue
            body = r.json()
            if body.get("status") == 1 and isinstance(body.get("product"), dict):
                p = body["product"]
                return {
                    "found": True, "source": bare,
                    "name": _as_str(p.get("product_name")),
                    "brand": _as_str(p.get("brands")),
                    "spec": _as_str(p.get("quantity")),
                    "category": _as_str(p.get("categories")),
                    "image_url": _as_str(p.get("image_front_url") or p.get("image_url")),
                }
            verbose = str(body.get("status_verbose") or "")
            m = re.search(r"different product type: (\w+)", verbose)
            if m:
                redirect = m.group(1)
                if redirect in _FACTS and redirect not in visited:
                    queue.insert(0, redirect)
        except Exception as e:  # noqa: BLE001 单个源失败继续下一源
            last_err = e
            continue
    if last_err is not None:
        raise last_err
    return None


def _query_upc(client, barcode: str, deadline: float | None = None) -> dict:
    r = _get(
        client, "https://api.upcitemdb.com/prod/trial/lookup", deadline=deadline,
        params={"upc": barcode},
    )
    if r.status_code != 200:
        raise RuntimeError("UPCitemdb 不可用")
    body = r.json()
    if body.get("code") != "OK" or not body.get("items"):
        return {"found": False}
    it = body["items"][0]
    images = it.get("images") or []
    return {
        "found": True, "source": "upcitemdb",
        "name": _as_str(it.get("title")),
        "brand": _as_str(it.get("brand")),
        "category": _as_str(it.get("category")),
        "image_url": _as_str(images[0]) if isinstance(images, list) and images else None,
    }


def _run_chain(cfg: dict, barcode: str, *, client=None) -> dict:
    """三级链：主源 → 备源 → OFF 四库 → UPC；内部吞掉所有上游异常。"""
    def _execute(c) -> dict:
        deadline = time.monotonic() + _CHAIN_DEADLINE
        last_err: str = ""
        upstream_failed = False
        p = cfg.get("primary")
        b = cfg.get("backup")
        keys = cfg.get("keys") or {}
        queried_cn: set[str] = set()
        for src in (p, b):
            if src not in _CN_SOURCES or src in queried_cn:
                continue  # 不重复查同一源
            queried_cn.add(src)
            try:
                res = _query_cn(c, src, str(keys.get(src) or ""), barcode, deadline)
                if res.get("found"):
                    return {"found": True, "source": src, **res}
            except Exception as e:  # noqa: BLE001
                last_err = str(e)
                upstream_failed = True
        if cfg.get("intl_enabled", True):
            try:
                res = _query_off(c, barcode, deadline)
                if res and res.get("found"):
                    return res
            except Exception as e:  # noqa: BLE001
                last_err = str(e)
                upstream_failed = True
        if cfg.get("upc_enabled"):
            try:
                res = _query_upc(c, barcode, deadline)
                if res.get("found"):
                    return res
            except Exception as e:  # noqa: BLE001 UPC 失败绝不调用 record_failure
                last_err = str(e)
        return {
            "found": False, "source": "none", "_err": last_err,
            "_upstream_failed": upstream_failed,
        }

    if client is not None:
        return _execute(client)
    try:
        with _new_client() as c:
            return _execute(c)
    except Exception as e:  # noqa: BLE001
        return {"found": False, "source": "none", "_err": str(e), "_upstream_failed": True}


@router.get("/houses/{house_id}/barcode-config", response_model=schemas.BarcodeConfigOut)
def get_barcode_config(
    house_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    m = get_membership(db, user, house_id)
    return _out_cfg(db, user, house_id, m.role == "owner")


@router.put("/houses/{house_id}/barcode-config", response_model=schemas.BarcodeConfigOut)
def put_barcode_config(
    house_id: str,
    body: schemas.BarcodeConfigIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    m = get_membership(db, user, house_id)
    if m.role != "owner":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="只有屋主可以修改扫码配置")
    allowed = _CN_SOURCES + ("none",)
    if body.primary not in allowed or body.backup not in allowed:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="扫码源不合法")
    old = _load_cfg(db, house_id)
    merged = {
        **old,
        "primary": body.primary, "backup": body.backup,
        "intl_enabled": body.intl_enabled, "upc_enabled": body.upc_enabled,
    }
    keys = dict(old["keys"])
    for k, v in body.keys.items():
        if k not in _CN_SOURCES or v == _KEY_PLACEHOLDER:
            continue
        keys[k] = (v or "").strip()
    merged["keys"] = keys
    row = db.get(models.HouseBarcodeConfig, house_id)
    blob = json.dumps(merged, ensure_ascii=False)
    now = utc_now_naive()
    if row:
        row.config_json = blob
        row.updated_by = user.id
        row.updated_at = now
    else:
        db.add(models.HouseBarcodeConfig(
            house_id=house_id, config_json=blob, updated_by=user.id, updated_at=now,
        ))
    db.commit()
    return _out_cfg(db, user, house_id, True)


@router.post("/houses/{house_id}/barcode-config/test", response_model=schemas.BarcodeConfigTestOut)
def test_barcode_config(
    house_id: str,
    body: schemas.BarcodeConfigTestIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    m = get_membership(db, user, house_id)
    if m.role != "owner":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="只有屋主可以测试扫码配置")
    cfg = _load_cfg(db, house_id)
    res = _run_chain(cfg, body.barcode)
    if res.get("found"):
        return schemas.BarcodeConfigTestOut(
            ok=True, message=f"命中：{res.get('name') or '商品'}（{res['source']}）",
        )
    err = _sanitize(res.get("_err") or "未命中", cfg)
    return schemas.BarcodeConfigTestOut(ok=False, message=f"未命中（{err}）")


@router.post("/barcode/proxy", response_model=schemas.BarcodeProxyOut)
def barcode_proxy(
    body: schemas.BarcodeProxyIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    get_membership(db, user, body.house_id)  # 非成员 404
    if not re.fullmatch(r"[0-9A-Za-z-]{4,32}", body.barcode or ""):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="条码格式非法")
    # v1.13.13 第 3 项：纯数字 8/12/13 位必须过 EAN/UPC 校验位，抄错一位直接拒，
    # 不再白耗上游配额；含连字符/字母的旧条码与其它长度保持放行。
    if not barcode_checksum_ok(body.barcode):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="条码校验位不正确，请核对后重试",
        )
    key = user.id
    wait = barcode_limiter.remaining_lock(key)
    if wait > 0:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail=f"扫码查询过于频繁，请 {int(wait)} 秒后重试",
        )
    cfg = _load_cfg(db, body.house_id)
    if not (any(bool(v) for v in cfg["keys"].values()) or cfg["intl_enabled"] or cfg["upc_enabled"]):
        barcode_limiter.record_failure(key)
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="该家庭尚未配置公用扫码源")
    # v1.13.11 第 13 项：日配额闸放在真正打上游之前，被拦的请求不再消耗上游额度。
    daily_limit = barcode_daily_limit()
    if barcode_daily.hit() > daily_limit:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail=f"今日扫码查询已达上限（{daily_limit} 次），请明天再试",
        )
    try:
        res = _run_chain(cfg, body.barcode)
        failed = bool(res.pop("_upstream_failed", False))
        res.pop("_err", None)
    except Exception:  # noqa: BLE001
        barcode_limiter.record_failure(key)
        return schemas.BarcodeProxyOut(barcode=body.barcode, found=False, source="none")
    if res.get("found"):
        barcode_limiter.clear(key)
    elif failed:
        barcode_limiter.record_failure(key)
    return schemas.BarcodeProxyOut(barcode=body.barcode, **res)
