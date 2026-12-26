"""FastAPI 入口：/api 前缀、CORS、启动迁移。"""
import asyncio
import logging
import os
from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from .booksvc import runtime
from .database import SessionLocal
from .image_gc import scan_orphans
from .migrations import run_migrations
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
    run_migrations()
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


app = FastAPI(
    title="tidy server",
    description="tidy — 基于 NestBack 的家庭收纳管理，数据全在 NAS。",
    version="1.13.7",
    lifespan=lifespan,
)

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


@app.get("/api/health", tags=["meta"])
def health():
    return {"status": "ok"}
