"""应用通知路由（上服务端，多端已读状态一致）。"""
from datetime import datetime, timezone

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session

from .. import models, schemas
from ..deps import get_current_user, get_db

router = APIRouter(prefix="/api/notifications", tags=["notifications"])


@router.get("", response_model=list[schemas.NotificationOut])
def list_notifications(
    unread_only: bool = False,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    q = db.query(models.AppNotification)
    if unread_only:
        q = q.filter(models.AppNotification.is_read.is_(False))
    return q.order_by(models.AppNotification.created_at.desc()).all()


@router.post("", response_model=schemas.NotificationOut, status_code=status.HTTP_201_CREATED)
def create_notification(
    body: schemas.NotificationIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    n = models.AppNotification(
        title=body.title,
        body=body.body,
        type=body.type,
        item_id=body.item_id,
    )
    db.add(n)
    db.commit()
    db.refresh(n)
    return n


@router.put("/{notification_id}/read", response_model=schemas.NotificationOut)
def mark_read(
    notification_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    n = db.get(models.AppNotification, notification_id)
    if not n:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="通知不存在")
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
        models.AppNotification.is_read.is_(False)
    ).update({models.AppNotification.is_read: True})
    db.commit()
    return None


@router.delete("/{notification_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_notification(
    notification_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    n = db.get(models.AppNotification, notification_id)
    if not n:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="通知不存在")
    db.delete(n)
    db.commit()
    return None
