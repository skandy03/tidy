"""应用通知路由（上服务端，多端已读状态一致）。

v6：按用户归属过滤——每条通知 owner_id 记创建者，读写均只见自己的通知
（此前全裸：任何登录用户可读写全部通知）。
"""
from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session

from .. import models, schemas
from ..deps import get_current_user, get_db, user_house_ids
from ..timeutil import utc_now_naive

router = APIRouter(prefix="/api/notifications", tags=["notifications"])


def _now():
    return utc_now_naive()


@router.get("", response_model=list[schemas.NotificationOut])
def list_notifications(
    unread_only: bool = False,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    q = db.query(models.AppNotification).filter(models.AppNotification.owner_id == user.id)
    if unread_only:
        q = q.filter(models.AppNotification.is_read.is_(False))
    return q.order_by(models.AppNotification.created_at.desc()).all()


@router.post("", response_model=schemas.NotificationOut, status_code=status.HTTP_201_CREATED)
def create_notification(
    body: schemas.NotificationIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    # v1.13.9 第 1 项（T438）：item_id 非空必须校验存在且属于当前用户可访问的家庭，
    # 防止把通知挂到他人家庭的物品上
    if body.item_id:
        item = db.get(models.Item, body.item_id)
        if item is None or item.house_id not in user_house_ids(db, user.id):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="通知关联的物品不存在或无权访问",
            )
    n = models.AppNotification(
        title=body.title,
        body=body.body,
        type=body.type,
        item_id=body.item_id,
        owner_id=user.id,
    )
    db.add(n)
    db.commit()
    db.refresh(n)
    return n


def _get_own_notification(db: Session, notification_id: str, user: models.User) -> models.AppNotification:
    n = db.get(models.AppNotification, notification_id)
    if not n or n.owner_id != user.id:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="通知不存在")
    return n


@router.put("/{notification_id}/read", response_model=schemas.NotificationOut)
def mark_read(
    notification_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    n = _get_own_notification(db, notification_id, user)
    n.is_read = True
    db.commit()
    db.refresh(n)
    return n


@router.put("/read-all", status_code=status.HTTP_204_NO_CONTENT)
def mark_all_read(
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    db.query(models.AppNotification).filter(
        models.AppNotification.owner_id == user.id,
        models.AppNotification.is_read.is_(False),
    ).update({models.AppNotification.is_read: True})
    db.commit()
    return None


@router.delete("/{notification_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_notification(
    notification_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    n = _get_own_notification(db, notification_id, user)
    db.delete(n)
    db.commit()
    return None
