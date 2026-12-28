"""维护接口：孤儿图片 GC 的预览、手动执行、只读图片查看。

三个端点都是同步 def —— FastAPI 会放进线程池，扫描/删除不阻塞事件循环。
v6：owner-only（决策 4——运维端点不允许任何登录用户触发）。
v1.9.7：新增 /image-gc/image 屋主只读预览端点（孤儿白名单双闸）。
v10：orphans[].kind 现可能为 documents（仅列文件名/大小，不提供预览）。
"""
from fastapi import APIRouter, Depends, HTTPException, Query, status

from .. import models
from ..deps import get_current_user, get_db, require_instance_admin
from ..image_gc import scan_orphans
from ..services import activity
from . import images as images_router
from sqlalchemy.orm import Session

router = APIRouter(prefix="/api/maintenance", tags=["maintenance"])


def _require_owner(user: models.User, db: Session) -> None:
    # v1.13.9 第 2 项（H-2 残留）：GC 是全实例操作，闸从「任意自建家庭屋主」
    # 收窄为实例管理员（TIDY_ADMIN_USERNAMES 优先，未配置回退最早注册屋主）。
    require_instance_admin(db, user, detail="只有实例管理员可以执行维护操作")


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
    result = scan_orphans(db, grace_hours=grace_hours, dry_run=False)
    # v1.13.13 第 10 项（B2）：仅手动入口写 maintenance_gc 动态（定时入口只记服务端日志，
    # 否则会周期性刷动态）；且只在真的删了东西时写，meta 记操作者与清理量。
    if result.get("deleted_count", 0) > 0:
        _log_manual_gc(db, user, result)
    return result


def _log_manual_gc(db: Session, user: models.User, result: dict) -> None:
    """手动 GC 动态：落到管理员最早加入的家庭动态流（无家庭则只记日志不写）。"""
    row = (
        db.query(models.House.id)
        .join(models.HouseMembership, models.HouseMembership.house_id == models.House.id)
        .filter(models.HouseMembership.user_id == user.id)
        .order_by(models.House.created_at.asc())
        .first()
    )
    if row is None:
        return
    house_id = row[0]
    count = int(result.get("deleted_count", 0))
    size = int(result.get("deleted_bytes", 0))
    activity.log_activity(
        house_id,
        user.id,
        "maintenance_gc",
        "maintenance",
        "孤儿文件清理",
        activity.summary_maintenance_gc(db, user.id, count, size, house_id),
        meta={"actor_id": user.id, "deleted_count": count, "deleted_bytes": size},
    )


@router.get("/image-gc/image")
def get_orphan_image(
    name: str = Query(..., description="孤儿清单内的图片文件名"),
    tier: str = Query("thumb", pattern="^(thumb|medium)$"),
    db: Session = Depends(get_db),
    user: models.User = Depends(get_current_user),
):
    """孤儿图只读预览（v1.9.7 O 组）：仅屋主可读，且文件名必须在当前孤儿清单内。

    双闸：_require_owner（屋主）+ 孤儿白名单（防屋主借端点探测任意 uuid 图片）。
    取文件委托 images 路由的内部取文件函数（_serve_medium/_serve_thumb）——孤儿图按定义
    无任何物品/空间引用，走三档路由的归属闸（v1.13.10 第 1 项）会被 404；本端点自带
    「屋主 + 白名单」双闸，故走不含归属闸的内部取文件函数（仍含 _safe_stem、_stem
    归一化、_ensure_derived 懒生成与 FileResponse media_type），不重复造轮子。
    """
    _require_owner(user, db)
    report = scan_orphans(db, grace_hours=24, dry_run=True)
    if name not in {o["name"] for o in report["orphans"]}:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="图片不存在或已被清理"
        )
    if tier == "medium":
        return images_router._serve_medium(name)
    return images_router._serve_thumb(name)
