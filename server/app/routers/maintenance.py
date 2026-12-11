"""维护接口：孤儿图片 GC 的预览与手动执行。

两个端点都是同步 def —— FastAPI 会放进线程池，扫描/删除不阻塞事件循环。
v6：owner-only（决策 4——运维端点不允许任何登录用户触发）。
"""
from fastapi import APIRouter, Depends, HTTPException, Query, status

from .. import models
from ..deps import get_current_user, get_db, user_owned_house_ids
from ..image_gc import scan_orphans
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
