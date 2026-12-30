"""FastAPI 入口：/api 前缀、CORS、启动迁移。"""
import asyncio
import logging
import os
import sqlite3
import time
import uuid
from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.gzip import GZipMiddleware
from fastapi.responses import JSONResponse
from sqlalchemy.exc import OperationalError, TimeoutError as PoolTimeoutError
from starlette.exceptions import HTTPException as StarletteHTTPException

from .booksvc import runtime
from .database import SessionLocal
from .deps import BUSY_DETAIL, BUSY_RETRY_AFTER
from .image_gc import scan_orphans
from .migrations import SCHEMA_VERSION, run_migrations
from .observability import (
    REQUEST_ID_HEADER,
    configure_logging,
    reset_context,
    set_context,
)
from .routers import (
    ai,
    attributes,
    auth,
    barcode,
    books,
    categories,
    codes,
    documents,
    export,
    houses,
    images,
    inventory,
    items,
    loans,
    maintenance,
    notifications,
    spaces,
    stats,
    tags,
)

log = logging.getLogger("tidy.gc")


async def _periodic_image_gc() -> None:
    """定时孤儿图片清理：默认关闭，开启后每 N 小时扫一次（24h 宽限期）。"""
    interval_hours = max(1.0, float(os.environ.get("TIDY_GC_INTERVAL_HOURS", "24")))
    grace_hours = max(1, int(os.environ.get("TIDY_GC_GRACE_HOURS", "24")))
    while True:
        await asyncio.sleep(interval_hours * 3600)
        try:
            def _sweep():
                with SessionLocal() as db:
                    return scan_orphans(db, grace_hours=grace_hours, dry_run=False)

            report = await asyncio.to_thread(_sweep)
            if report["deleted_count"]:
                log.info(
                    "image GC deleted %d files (%d bytes)",
                    report["deleted_count"], report["deleted_bytes"],
                )
        except Exception:
            log.exception("image GC failed")

@asynccontextmanager
async def lifespan(app: FastAPI):
    configure_logging()
    run_migrations()
    # v12 M1：回收站保留期到期物品的启动惰性清理（默认 30 天，TIDY_RECYCLE_RETENTION_DAYS 可调）
    try:
        from .services.recycle import purge_expired_recycle, recycle_retention_days

        days = recycle_retention_days()
        if days > 0:
            with SessionLocal() as db:
                purged = purge_expired_recycle(db, days)
            if purged:
                log.info("recycle retention purge: %d expired item(s) removed (%d days)", purged, days)
    except Exception:  # 清理失败不得阻断启动
        log.exception("recycle retention purge failed")
    # v1.13.9 第 2 项：启动时打一条实例管理员认定日志（隐式权力可观察）
    try:
        from . import models as _models
        from .deps import instance_admin_user_ids

        with SessionLocal() as db:
            ids = instance_admin_user_ids(db)
            if ids == ["*"]:
                log.warning(
                    "instance admin: TIDY_ADMIN_USERNAMES='*' — 闸已关闭（仅限单用户/测试环境）"
                )
            elif ids:
                names = [
                    u.username
                    for u in db.query(_models.User).filter(_models.User.id.in_(ids)).all()
                ]
                via = "env" if (os.environ.get("TIDY_ADMIN_USERNAMES") or "").strip() else "fallback-earliest-owner"
                log.info("instance admin resolved: %s (via %s)", ",".join(names), via)
            else:
                log.warning(
                    "instance admin unresolved: GC 与全局字典写已锁定（无可认定的屋主）"
                )
    except Exception:  # 认定日志不得影响启动
        log.exception("instance admin resolution log failed")
    # 图书查询子服务（原独立 booksvc）：建目录、建缓存表、开 HTTP 客户端
    await runtime.init()
    gc_task = None
    if os.environ.get("TIDY_GC_ENABLED", "false").strip().lower() in ("1", "true", "yes"):
        gc_task = asyncio.create_task(_periodic_image_gc())
        log.info("image GC scheduler enabled")
    try:
        yield
    finally:
        if gc_task is not None:
            gc_task.cancel()
            try:
                await gc_task
            except asyncio.CancelledError:
                pass
        await runtime.shutdown()


# v1.13.8 第 4 项：/docs 默认关闭，仅显式设置 TIDY_DOCS_ENABLED=1 时开放
_docs_enabled = os.environ.get("TIDY_DOCS_ENABLED", "false").strip().lower() in ("1", "true", "yes")
app = FastAPI(
    title="tidy server",
    description="tidy — 基于 NestBack 的家庭收纳管理，数据全在 NAS。",
    version="1.15.2",
    lifespan=lifespan,
    docs_url="/docs" if _docs_enabled else None,
    redoc_url="/redoc" if _docs_enabled else None,
    openapi_url="/openapi.json" if _docs_enabled else None,
)

# v1.13.8 第 6 项：6.7× 压缩收益（最小 1KB 起压）
app.add_middleware(GZipMiddleware, minimum_size=1024)

# v1.13.9 第 10 项：可缓存的只读字节路由前缀（仅 GET + 200 生效）
# v1.13.13 第 10 项（B6）：图片三档与文档下载分开取缓存时长——图片收紧到 60 秒，
# 换图后的陈旧窗口从 1 天压到 1 分钟；文档内容按 stem 不变，仍保持 1 天 immutable。
_IMAGE_BYTE_PREFIXES = (
    "/api/images/original/",
    "/api/images/medium/",
    "/api/images/thumb/",
)
_DOC_BYTE_PREFIXES = ("/api/documents/",)
IMAGE_CACHE_CONTROL = "private, max-age=60"
DOC_CACHE_CONTROL = "private, max-age=86400, immutable"


@app.middleware("http")
async def _security_headers(request, call_next):
    response = await call_next(request)
    response.headers.setdefault("X-Content-Type-Options", "nosniff")
    response.headers.setdefault("X-Frame-Options", "DENY")
    response.headers.setdefault("Referrer-Policy", "no-referrer")
    # v1.13.9 第 10 项：图片三档与文档下载的内容按 stem 不变，改 private+immutable
    # 让客户端与反代能缓存；其余 API/HTML 动态响应维持 no-store。
    path = request.url.path
    readable = request.method == "GET" and response.status_code == 200
    if readable and path.startswith(_IMAGE_BYTE_PREFIXES):
        response.headers.setdefault("Cache-Control", IMAGE_CACHE_CONTROL)
    elif readable and path.startswith(_DOC_BYTE_PREFIXES):
        response.headers.setdefault("Cache-Control", DOC_CACHE_CONTROL)
    else:
        response.headers.setdefault("Cache-Control", "no-store")
    return response


@app.middleware("http")
async def _request_logging(request, call_next):
    # v1.15.1 E-8：请求 ID 贯穿响应头与全部 JSON 日志行，user_id 仅从已验签 token 关联
    from . import auth as _auth

    rid = request.headers.get(REQUEST_ID_HEADER, "")
    if not (rid and len(rid) <= 64 and all(c.isalnum() or c in "-_" for c in rid)):
        rid = uuid.uuid4().hex[:16]
    uid = "-"
    bearer = request.headers.get("authorization", "")
    if bearer.lower().startswith("bearer "):
        payload = _auth.decode_token(bearer[7:].strip())
        if payload and payload.get("sub"):
            uid = str(payload["sub"])
    tokens = set_context(rid, uid)
    start = time.perf_counter()
    status_code = 500
    try:
        response = await call_next(request)
        status_code = response.status_code
        response.headers.setdefault(REQUEST_ID_HEADER, rid)
        return response
    except Exception:
        status_code = 500
        raise
    finally:
        logging.getLogger("tidy.request").info(
            "request completed",
            extra={
                "event": "request",
                "method": request.method,
                "path": request.url.path,
                "status": status_code,
                "duration_ms": round((time.perf_counter() - start) * 1000, 2),
                "request_id": rid,
                "user_id": uid,
            },
        )
        reset_context(tokens)

@app.exception_handler(RequestValidationError)
async def _validation_exception_handler(request, exc: RequestValidationError):
    # v1.13.8 第 4 项：422 只回 loc+msg，剥掉 input（防密码/API Key 回显）
    return JSONResponse(
        status_code=422,
        content={"detail": [
            {"loc": list(e.get("loc", [])), "msg": e.get("msg", "参数错误")}
            for e in exc.errors()
        ]},
    )

@app.exception_handler(StarletteHTTPException)
async def _http_exception_handler(request, exc: StarletteHTTPException):
    headers = dict(exc.headers or {})
    if exc.status_code == 429 and "Retry-After" not in headers:
        headers["Retry-After"] = "300"
    return JSONResponse(status_code=exc.status_code, content={"detail": exc.detail}, headers=headers)

@app.exception_handler(Exception)
async def _unhandled_exception_handler(request, exc: Exception):
    # v1.13.8 §7.2-9：锁库/只读目录/派生图失败不再裸奔 500
    # v1.13.9 第 4 项：只读/权限类必须**先判 503**——SQLite 只读库抛的
    # 「attempt to write a readonly database」本身也是 OperationalError，
    # 先判 409 会让只读库永远被误报为「数据库繁忙」；两分支补 warning 日志。
    msg = str(exc).lower()
    path = getattr(getattr(request, "url", None), "path", "")
    if (
        "read-only" in msg
        or "readonly" in msg
        or "permission denied" in msg
        or "attempt to write a readonly" in msg
    ):
        log.warning("storage not writable on %s: %s", path, exc)
        return JSONResponse(status_code=503, content={"detail": "存储目录不可写，请检查挂载权限"})
    if isinstance(exc, (sqlite3.OperationalError, OperationalError)) or "database is locked" in msg:
        # v1.13.13 第 6 项：锁等待超时统一 503 + Retry-After: 2（与 deps.get_db_write 同口径）
        log.warning("database busy on %s: %s", path, exc)
        return JSONResponse(
            status_code=503,
            content={"detail": BUSY_DETAIL},
            headers={"Retry-After": BUSY_RETRY_AFTER},
        )
    if isinstance(exc, PoolTimeoutError):
        # v1.13.13 第 6 项：连接池等待超时（并发突发）→ 503 + Retry-After，不裸奔 500
        log.warning("connection pool exhausted on %s: %s", path, exc)
        return JSONResponse(
            status_code=503,
            content={"detail": BUSY_DETAIL},
            headers={"Retry-After": BUSY_RETRY_AFTER},
        )
    log.exception("unhandled error")
    return JSONResponse(status_code=500, content={"detail": "服务器内部错误，请查看服务端日志"})

# v1.13.6：CORS 来源白名单（导入时绑定）；默认保留 * 兜底但不与 credentials 同开。
allowed_origins = [
    o.strip() for o in os.environ.get("TIDY_CORS_ORIGINS", "").split(",") if o.strip()
]

app.add_middleware(
    CORSMiddleware,
    allow_origins=allowed_origins or ["*"],  # 配置白名单时仅放行所列来源；未配置保留 * 兜底
    allow_credentials=bool(allowed_origins),
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(auth.router)
app.include_router(ai.router)
app.include_router(houses.router)
app.include_router(spaces.router)
app.include_router(items.router)
app.include_router(codes.router)
app.include_router(barcode.router)
app.include_router(stats.router)
app.include_router(categories.router)
app.include_router(categories.sub_router)
app.include_router(tags.router)
app.include_router(attributes.router)
app.include_router(attributes.bind_router)
app.include_router(notifications.router)
app.include_router(images.router)
app.include_router(documents.router)
app.include_router(export.router)
app.include_router(books.router)
app.include_router(maintenance.router)
app.include_router(inventory.router)
app.include_router(loans.router)


@app.api_route("/api/health", methods=["GET", "HEAD"], tags=["meta"])
def health():
    # v1.13.8 第 6 项：health 带服务端版本与 schema，HEAD 型监控也支持
    return {
        "status": "ok",
        "version": app.version,
        "schema_version": SCHEMA_VERSION,
        "min_client_version": "1.15.0",  # v1.15.0：M4 price 整数化，旧 APK 显示错 100 倍（不加 426 硬拒，裁决 A）
    }
