"""分类 + 二级分类路由（v17：分类 name 全局唯一）。"""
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

router = APIRouter(prefix="/api/categories", tags=["categories"])


def _validate_name(name: str) -> str:
    """v1.13.8 第 9 项 9.4：分类/二级分类名 ≤20 字、禁换行与控制字符、非空。"""
    v = (name or "").strip()
    if not v or len(v) > 20 or any(ord(c) < 32 or ord(c) == 127 for c in v):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="分类名称须为 1~20 字且不含换行或控制字符",
        )
    return v


def _require_editor(db: Session, user) -> None:
    """全局字典写闸（v1.13.9 第 2 项）：分类/二级分类是实例级共享表，自建家庭
    不再自动解锁写权限，改由实例管理员裁决（H-2「自建即解锁全局特权」收口）。"""
    require_instance_admin(db, user, detail="只有实例管理员可以管理全局分类")


@router.get("", response_model=list[schemas.CategoryOut])
def list_categories(
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    return db.query(models.Category).order_by(models.Category.sort_order, models.Category.created_at).all()


@router.post("", response_model=schemas.CategoryOut, status_code=status.HTTP_201_CREATED)
def create_category(
    body: schemas.CategoryIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    _require_editor(db, user)
    body.name = _validate_name(body.name)
    if db.query(models.Category).filter(models.Category.name == body.name).first():
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="分类已存在")
    cat = models.Category(
        name=body.name, icon=body.icon, description=body.description,
        sort_order=body.sort_order,
    )
    db.add(cat)
    try:
        db.commit()
    except IntegrityError:
        # v1.13.13 第 11 项：并发同名撞唯一索引 → 409（旧实现裸奔 500）
        db.rollback()
        raise conflict_http_error()
    db.refresh(cat)
    return cat


@router.put("/{category_id}", response_model=schemas.CategoryOut)
def update_category(
    category_id: str,
    body: schemas.CategoryIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    _require_editor(db, user)
    body.name = _validate_name(body.name)
    cat = db.get(models.Category, category_id)
    if not cat:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="分类不存在")
    dup = (
        db.query(models.Category)
        .filter(models.Category.name == body.name, models.Category.id != category_id)
        .first()
    )
    if dup:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="分类已存在")
    cat.name = body.name
    cat.icon = body.icon
    cat.description = body.description
    cat.sort_order = body.sort_order
    db.commit()
    db.refresh(cat)
    return cat


@router.delete("/{category_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_category(
    category_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    _require_editor(db, user)
    cat = db.get(models.Category, category_id)
    if not cat:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="分类不存在")
    db.query(models.Subcategory).filter(models.Subcategory.category_id == category_id).delete()
    db.query(models.CategoryAttribute).filter(
        models.CategoryAttribute.category_id == category_id
    ).delete()
    # 引用该分类的物品：只清 id 引用，保留冗余 category 名称字符串
    db.query(models.Item).filter(models.Item.category_id == category_id).update(
        {models.Item.category_id: None, models.Item.subcategory_id: None}
    )
    db.delete(cat)
    db.commit()
    return None


# ---------- 二级分类 ----------

sub_router = APIRouter(prefix="/api/subcategories", tags=["subcategories"])


@sub_router.get("", response_model=list[schemas.SubcategoryOut])
def list_subcategories(
    category_id: str | None = None,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    q = db.query(models.Subcategory)
    if category_id:
        q = q.filter(models.Subcategory.category_id == category_id)
    return q.order_by(models.Subcategory.sort_order, models.Subcategory.created_at).all()


@sub_router.post("", response_model=schemas.SubcategoryOut, status_code=status.HTTP_201_CREATED)
def create_subcategory(
    body: schemas.SubcategoryIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    _require_editor(db, user)
    body.name = _validate_name(body.name)
    if not db.get(models.Category, body.category_id):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="分类不存在")
    dup = (
        db.query(models.Subcategory)
        .filter(
            models.Subcategory.category_id == body.category_id,
            models.Subcategory.name == body.name,
        )
        .first()
    )
    if dup:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="二级分类已存在")
    sub = models.Subcategory(
        category_id=body.category_id, name=body.name, sort_order=body.sort_order
    )
    db.add(sub)
    try:
        db.commit()
    except IntegrityError:
        # v1.13.13 第 11 项：并发同名撞唯一索引 → 409（旧实现裸奔 500）
        db.rollback()
        raise conflict_http_error()
    db.refresh(sub)
    return sub


@sub_router.put("/{subcategory_id}", response_model=schemas.SubcategoryOut)
def update_subcategory(
    subcategory_id: str,
    body: schemas.SubcategoryIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    _require_editor(db, user)
    body.name = _validate_name(body.name)
    sub = db.get(models.Subcategory, subcategory_id)
    if not sub:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="二级分类不存在")
    if not db.get(models.Category, body.category_id):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="分类不存在")
    dup = (
        db.query(models.Subcategory)
        .filter(
            models.Subcategory.category_id == body.category_id,
            models.Subcategory.name == body.name,
            models.Subcategory.id != subcategory_id,
        )
        .first()
    )
    if dup:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="二级分类已存在")
    sub.category_id = body.category_id
    sub.name = body.name
    sub.sort_order = body.sort_order
    db.commit()
    db.refresh(sub)
    return sub


@sub_router.delete("/{subcategory_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_subcategory(
    subcategory_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    _require_editor(db, user)
    sub = db.get(models.Subcategory, subcategory_id)
    if not sub:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="二级分类不存在")
    db.query(models.Item).filter(models.Item.subcategory_id == subcategory_id).update(
        {models.Item.subcategory_id: None}
    )
    db.delete(sub)
    db.commit()
    return None
