"""图书查询路由：复用 booksvc 纯业务模块，全部强制登录。

独立 booksvc（8631）并入主服务后的适配层。原 /covers/{name} 无鉴权端点
不保留——主服务所有图片都走 JWT，封面统一到 /api/books/covers/{name}。
"""
from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import FileResponse

from .. import deps, models
from ..booksvc import runtime

router = APIRouter(prefix="/api/books", tags=["books"])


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
        return await runtime.lookup(request.headers, isbn, refresh)
    except ValueError:
        raise HTTPException(status_code=400, detail="invalid ISBN-13")


@router.get("/search")
async def search(
    request: Request,
    q: str = "",
    limit: str = "20",
    user: models.User = Depends(deps.get_current_user),
):
    return await runtime.search(request.headers, q, limit)


@router.get("/subject/{subject_id}")
async def subject(
    subject_id: str,
    user: models.User = Depends(deps.get_current_user),
):
    result = await runtime.subject(subject_id)
    if result is None:
        raise HTTPException(status_code=404, detail="subject not found")
    return result


@router.get("/covers/{name}")
async def cover(
    name: str,
    user: models.User = Depends(deps.get_current_user),
):
    path = runtime.cover_file(name)
    if path is None:
        raise HTTPException(status_code=404, detail="not found")
    return FileResponse(path, media_type="image/jpeg")
