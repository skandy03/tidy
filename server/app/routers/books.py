"""图书查询路由：复用 booksvc 纯业务模块，全部强制登录。

独立 booksvc（8631）并入主服务后的适配层。原 /covers/{name} 无鉴权端点
不保留——主服务所有图片都走 JWT，封面统一到 /api/books/covers/{name}。
"""
import html

from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import FileResponse

from .. import deps, models
from ..booksvc import runtime

router = APIRouter(prefix="/api/books", tags=["books"])


def _esc(value):
    """v1.13.13 第 3 项：上游文本统一做 HTML 转义（防 XSS）。

    客户端按纯文本渲染，本层是给任何「把字段拼进 HTML」的下游兜底；
    缓存里存的是原文，只在本层出口转义，不会二次转义。
    """
    if isinstance(value, str):
        return html.escape(value, quote=True)
    if isinstance(value, dict):
        return {k: _esc(v) for k, v in value.items()}
    if isinstance(value, (list, tuple)):
        return [_esc(v) for v in value]
    return value


@router.get("/health")
def books_health():
    """无鉴权健康检查：仅暴露 offline 布尔值，供 CI smoke 与 NAS 探活。"""
    return runtime.health()


@router.get("/lookup")
async def lookup(
    request: Request,
    isbn: str = "",
    refresh: str = "0",
    user: models.User = Depends(deps.get_current_user),
):
    try:
        return _esc(await runtime.lookup(request.headers, isbn, refresh))
    except ValueError:
        raise HTTPException(status_code=400, detail="invalid ISBN-13")


@router.get("/search")
async def search(
    request: Request,
    q: str = "",
    limit: str = "20",
    user: models.User = Depends(deps.get_current_user),
):
    try:
        return _esc(await runtime.search(request.headers, q, limit))
    except runtime.QuotaExceeded:
        # v1.13.11 第 13 项：搜索/主题此前完全无配额，改包可无限刷上游。
        raise HTTPException(status_code=429, detail="今日图书查询已达上限，请明天再试")


@router.get("/subject/{subject_id}")
async def subject(
    subject_id: str,
    user: models.User = Depends(deps.get_current_user),
):
    try:
        result = await runtime.subject(subject_id)
    except runtime.QuotaExceeded:
        raise HTTPException(status_code=429, detail="今日图书查询已达上限，请明天再试")
    if result is None:
        raise HTTPException(status_code=404, detail="subject not found")
    return _esc(result)


@router.get("/covers/{name}")
async def cover(
    name: str,
    user: models.User = Depends(deps.get_current_user),
):
    path = runtime.cover_file(name)
    if path is None:
        raise HTTPException(status_code=404, detail="not found")
    # v1.13.12 第 3 项：封面按真实格式落 .jpg/.png/.webp，媒体类型随之变化
    media_type = {
        ".png": "image/png",
        ".webp": "image/webp",
    }.get(path.suffix.lower(), "image/jpeg")
    return FileResponse(path, media_type=media_type)
