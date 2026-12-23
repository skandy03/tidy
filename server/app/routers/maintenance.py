"""维护接口：孤儿图片 GC 的预览、手动执行、只读图片查看。

三个端点都是同步 def —— FastAPI 会放进线程池，扫描/删除不阻塞事件循环。
v6：owner-only（决策 4——运维端点不允许任何登录用户触发）。
v1.9.7：新增 /image-gc/image 屋主只读预览端点（孤儿白名单双闸）。
v10：orphans[].kind 现可能为 documents（仅列文件名/大小，不提供预览）。
"""
from fastapi import APIRouter, Depends, HTTPException, Query, status

from .. import models
from ..deps import get_current_user, get_db, user_owned_house_ids
from ..image_gc import scan_orphans
from . import images as images_router
from sqlalchemy.orm import Session

router = APIRouter(prefix="/api/maintenance", tags=["maintenance"])


def _require_owner(user: models.User, db: Session) -> None:
    if not user_owned_house_ids(db, user.id):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN, detail="只有屋主可以执行维护操作"
        )


@router.get("/image-gc/preview")
def preview_image_gc(
    grace_hours: int = Query(24, ge=1, le=720),
    db: Session = Depends(get_db),
    user: models.User = Depends(get_current_user),
):
    _require_owner(user, db)
    return scan_orphans(db, grace_hours=grace_hours, dry_run=True)


@router.post("/image-gc/run")
def run_image_gc(
    grace_hours: int = Query(24, ge=1, le=720),
    db: Session = Depends(get_db),
    user: models.User = Depends(get_current_user),
):
    _require_owner(user, db)
    return scan_orphans(db, grace_hours=grace_hours, dry_run=False)


@router.get("/image-gc/image")
def get_orphan_image(
    name: str = Query(..., description="孤儿清单内的图片文件名"),
    tier: str = Query("thumb", pattern="^(thumb|medium)$"),
    db: Session = Depends(get_db),
    user: models.User = Depends(get_current_user),
):
    """孤儿图只读预览（v1.9.7 O 组）：仅屋主可读，且文件名必须在当前孤儿清单内。

    双闸：_require_owner（屋主）+ 孤儿白名单（防屋主借端点探测任意 uuid 图片）。
    取文件委托 images 路由的 get_thumb/get_medium——它们已含 _safe_stem 校验、
    _stem 归一化、_ensure_derived 懒生成、FileResponse media_type，不重复造轮子。
    """
    _require_owner(user, db)
    report = scan_orphans(db, grace_hours=24, dry_run=True)
    if name not in {o["name"] for o in report["orphans"]}:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="图片不存在或已被清理"
        )
    if tier == "medium":
        return images_router.get_medium(name, user)
    return images_router.get_thumb(name, user)
