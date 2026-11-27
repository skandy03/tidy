"""FastAPI 入口：/api 前缀、CORS、启动迁移。"""
from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from .migrations import run_migrations
from .routers import (
    attributes,
    auth,
    categories,
    export,
    houses,
    images,
    items,
    notifications,
    spaces,
    tags,
)


@asynccontextmanager
async def lifespan(app: FastAPI):
    run_migrations()
    yield


app = FastAPI(
    title="tidy server",
    description="tidy — 基于 NestBack 的家庭收纳管理，数据全在 NAS。",
    version="0.1.0",
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],  # 自托管局域网场景；外网部署建议反代收紧
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(auth.router)
app.include_router(houses.router)
app.include_router(spaces.router)
app.include_router(items.router)
app.include_router(categories.router)
app.include_router(categories.sub_router)
app.include_router(tags.router)
app.include_router(attributes.router)
app.include_router(attributes.bind_router)
app.include_router(notifications.router)
app.include_router(images.router)
app.include_router(export.router)


@app.get("/api/health", tags=["meta"])
def health():
    return {"status": "ok"}
