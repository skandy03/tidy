"""自定义属性路由 + 分类绑定。"""
from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import func
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from .. import models, schemas
from ..deps import (
    conflict_http_error,
    get_current_user,
    get_db,
    require_instance_admin,
)

router = APIRouter(prefix="/api/attributes", tags=["attributes"])


def _require_editor(db: Session, user) -> None:
    """全局字典写闸（v1.13.9 第 2 项）：属性是实例级共享表，改由实例管理员裁决。"""
    require_instance_admin(db, user, detail="只有实例管理员可以管理全局属性")


def _attach_used_count(db: Session, attrs):
    """v1.15.0 S4：附加服务端权威影响数（item_attributes 表 distinct 物品数）。

    Item.customAttributes 字段存的是 NestBack 'warranty' 标记 / 模板 JSON，**不是**
    物品属性值；真实属性值在规范化 item_attributes 表（key=attribute_id）。删除确认
    文案的影响数只能由服务端聚合——客户端子串匹配 `(i.customAttributes??'').contains(name)`
    对 key=attribute_id 的 JSON 恒为 0（v1.14.0 F5 实现错误），此处给出正确口径。
    """
    ids = [a.id for a in attrs]
    counts: dict[str, int] = {}
    if ids:
        rows = (
            db.query(
                models.ItemAttribute.attribute_id,
                func.count(func.distinct(models.ItemAttribute.item_id)),
            )
            .filter(models.ItemAttribute.attribute_id.in_(ids))
            .group_by(models.ItemAttribute.attribute_id)
            .all()
        )
        counts = {rid: cnt for rid, cnt in rows}
    for a in attrs:
        a.used_count = counts.get(a.id, 0)
    return attrs


@router.get("", response_model=list[schemas.AttributeOut])
def list_attributes(
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    attrs = (
        db.query(models.Attribute)
        .order_by(models.Attribute.sort_order, models.Attribute.created_at)
        .all()
    )
    return _attach_used_count(db, attrs)


@router.post("", response_model=schemas.AttributeOut, status_code=status.HTTP_201_CREATED)
def create_attribute(
    body: schemas.AttributeIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    _require_editor(db, user)
    if db.query(models.Attribute).filter(models.Attribute.name == body.name).first():
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="属性已存在")
    attr = models.Attribute(
        name=body.name,
        type=body.type,
        hint=body.hint,
        options=body.options,
        required=body.required,
        sort_order=body.sort_order,
    )
    db.add(attr)
    try:
        db.commit()
    except IntegrityError:
        # v1.13.13 第 11 项：并发同名撞唯一索引 → 409（旧实现裸奔 500）
        db.rollback()
        raise conflict_http_error()
    db.refresh(attr)
    return _attach_used_count(db, [attr])[0]


@router.put("/{attribute_id}", response_model=schemas.AttributeOut)
def update_attribute(
    attribute_id: str,
    body: schemas.AttributeIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    _require_editor(db, user)
    attr = db.get(models.Attribute, attribute_id)
    if not attr:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="属性不存在")
    dup = (
        db.query(models.Attribute)
        .filter(models.Attribute.name == body.name, models.Attribute.id != attribute_id)
        .first()
    )
    if dup:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="属性已存在")
    attr.name = body.name
    attr.type = body.type
    attr.hint = body.hint
    attr.options = body.options
    attr.required = body.required
    attr.sort_order = body.sort_order
    db.commit()
    db.refresh(attr)
    return _attach_used_count(db, [attr])[0]


@router.delete("/{attribute_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_attribute(
    attribute_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    _require_editor(db, user)
    attr = db.get(models.Attribute, attribute_id)
    if not attr:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="属性不存在")
    db.query(models.CategoryAttribute).filter(
        models.CategoryAttribute.attribute_id == attribute_id
    ).delete()
    db.query(models.ItemAttribute).filter(
        models.ItemAttribute.attribute_id == attribute_id
    ).delete()
    db.delete(attr)
    db.commit()
    return None


# ---------- 分类绑定 ----------

bind_router = APIRouter(prefix="/api/attributes/bind", tags=["attributes"])


@bind_router.get("/{category_id}", response_model=list[schemas.AttributeOut])
def list_bound(
    category_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    bindings = (
        db.query(models.CategoryAttribute)
        .filter(models.CategoryAttribute.category_id == category_id)
        .order_by(models.CategoryAttribute.sort_order)
        .all()
    )
    ids = [b.attribute_id for b in bindings]
    if not ids:
        return []
    attrs = (
        db.query(models.Attribute)
        .filter(models.Attribute.id.in_(ids))
        .all()
    )
    return _attach_used_count(db, attrs)


@bind_router.put("/{category_id}", status_code=status.HTTP_204_NO_CONTENT)
def bind(
    category_id: str,
    body: schemas.BindIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """整体替换该分类绑定的属性列表（对齐客户端删后重插）。"""
    # v1.13.8 第 3 项（H-5）：全局分类写闸 + 属性去重/存在性校验
    _require_editor(db, user)
    if not db.get(models.Category, category_id):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="分类不存在")
    ids = list(dict.fromkeys(body.attribute_ids))
    # v1.13.9 第 6 项：允许空列表——语义 = 清空该分类全部属性绑定
    # （此前 400 会打断客户端「取消全部勾选保存」，且无提示）
    found = {r[0] for r in db.query(models.Attribute.id).filter(models.Attribute.id.in_(ids)).all()}
    if len(found) != len(ids):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="属性不存在")
    db.query(models.CategoryAttribute).filter(
        models.CategoryAttribute.category_id == category_id
    ).delete()
    for sort_order, attribute_id in enumerate(ids):
        db.add(
            models.CategoryAttribute(
                category_id=category_id, attribute_id=attribute_id, sort_order=sort_order
            )
        )
    db.commit()
    return None
