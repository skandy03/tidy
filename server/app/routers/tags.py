"""标签路由（v17：name 全局唯一）。"""
from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from .. import models, schemas
from ..deps import (
    conflict_http_error,
    get_current_user,
    get_db,
    require_instance_admin,
)

router = APIRouter(prefix="/api/tags", tags=["tags"])


def _require_editor(db: Session, user) -> None:
    """全局字典写闸（v1.13.9 第 2 项）：标签是实例级共享表，改由实例管理员裁决。"""
    require_instance_admin(db, user, detail="只有实例管理员可以管理全局标签")


@router.get("", response_model=list[schemas.TagOut])
def list_tags(
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    return db.query(models.Tag).order_by(models.Tag.sort_order, models.Tag.created_at).all()


@router.post("", response_model=schemas.TagOut, status_code=status.HTTP_201_CREATED)
def create_tag(
    body: schemas.TagIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    _require_editor(db, user)
    if db.query(models.Tag).filter(models.Tag.name == body.name).first():
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="标签已存在")
    tag = models.Tag(name=body.name, sort_order=body.sort_order)
    db.add(tag)
    try:
        db.commit()
    except IntegrityError:
        # v1.13.13 第 11 项：并发同名撞唯一索引 → 409（旧实现裸奔 500）
        db.rollback()
        raise conflict_http_error()
    db.refresh(tag)
    return tag


@router.put("/{tag_id}", response_model=schemas.TagOut)
def update_tag(
    tag_id: str,
    body: schemas.TagIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    _require_editor(db, user)
    tag = db.get(models.Tag, tag_id)
    if not tag:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="标签不存在")
    dup = db.query(models.Tag).filter(models.Tag.name == body.name, models.Tag.id != tag_id).first()
    if dup:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="标签已存在")
    tag.name = body.name
    tag.sort_order = body.sort_order
    db.commit()
    db.refresh(tag)
    return tag


@router.delete("/{tag_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_tag(
    tag_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    _require_editor(db, user)
    """items.tags 是逗号拼接冗余串，删标签只移除记录；串内残留由客户端下次编辑时自清。"""
    tag = db.get(models.Tag, tag_id)
    if not tag:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="标签不存在")
    db.delete(tag)
    db.commit()
    return None
