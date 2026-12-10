"""物品路由：CRUD + 原子数量增减 + 移动 + 软删/物理删 + 批量属性替换。

- DELETE 默认软删（移入回收站）；?permanent=true 物理删并清理图片（引用计数）
- quantity 原子增减在服务端做（防多端丢失更新）；减至 0 移入垃圾桶并重置为 1（对齐 NestBack）
"""
from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import select, update
from sqlalchemy.orm import Session

from .. import models, schemas
from ..deps import get_current_user, get_db
from ..images_utils import delete_image_files, is_safe_filename

router = APIRouter(prefix="/api/items", tags=["items"])


def _validate_image_file(image_file: str | None) -> None:
    """image_file 由客户端传入，必须校验：防删除路径穿越（delete_image_files 直 join）。"""
    if image_file and not is_safe_filename(image_file):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="image_file 格式非法")


def _get_item_or_404(db: Session, item_id: str) -> models.Item:
    item = db.get(models.Item, item_id)
    if not item:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="物品不存在")
    return item


def _special_space(db: Session, house_id: str, space_type: str) -> models.Space | None:
    return (
        db.query(models.Space)
        .filter(models.Space.house_id == house_id, models.Space.type == space_type)
        .first()
    )


@router.get("", response_model=list[schemas.ItemOut])
def list_items(
    house_id: str | None = None,
    space_id: str | None = None,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    q = db.query(models.Item)
    if house_id:
        q = q.filter(models.Item.house_id == house_id)
    if space_id:
        q = q.filter(models.Item.space_id == space_id)
    return q.order_by(models.Item.created_at.desc()).all()


@router.get("/attributes", response_model=list[schemas.ItemAttributeOut])
def list_all_attributes(
    house_id: str | None = None,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """批量拉取扩展属性：一次请求带回整个家庭的属性（消除客户端 N+1）。

    注意：必须注册在 GET /{item_id} 之前，否则 "attributes" 会被当成 item_id。
    """
    q = (
        db.query(models.ItemAttribute)
        .join(models.Item, models.Item.id == models.ItemAttribute.item_id)
    )
    if house_id:
        q = q.filter(models.Item.house_id == house_id)
    return q.all()


@router.get("/{item_id}", response_model=schemas.ItemOut)
def get_item(
    item_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    return _get_item_or_404(db, item_id)


@router.post("", response_model=schemas.ItemOut, status_code=status.HTTP_201_CREATED)
def create_item(
    body: schemas.ItemIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    if not body.name.strip():
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="名称不能为空")
    _validate_image_file(body.image_file)
    if not db.get(models.Space, body.space_id):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="空间不存在")
    item = models.Item(
        id=body.id or models._uuid(),
        house_id=body.house_id,
        space_id=body.space_id,
        name=body.name.strip(),
        quantity=body.quantity,
        unit=body.unit,
        price=body.price,
        production_date=body.production_date,
        shelf_life=body.shelf_life,
        expire_date=body.expire_date,
        category=body.category,
        category_id=body.category_id,
        subcategory_id=body.subcategory_id,
        tags=body.tags,
        image_file=body.image_file,
        note=body.note,
        custom_attributes=body.custom_attributes,
        barcode=body.barcode,
        brand=body.brand,
        color=body.color,
        min_stock=body.min_stock,
        storage_method=body.storage_method,
        opened_date=body.opened_date,
        purchase_date=body.purchase_date,
        warranty_months=body.warranty_months,
        creator_id=body.creator_id or user.id,
        modifier_id=user.id,
    )
    db.add(item)
    db.commit()
    db.refresh(item)
    return item


@router.put("/{item_id}", response_model=schemas.ItemOut)
def update_item(
    item_id: str,
    body: schemas.ItemIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    item = _get_item_or_404(db, item_id)
    _validate_image_file(body.image_file)
    # last-write-wins：以 updatedAt 判新（V1 约定，家庭场景冲突概率低）
    for field in (
        "name", "quantity", "unit", "price", "production_date", "shelf_life",
        "expire_date", "category", "category_id", "subcategory_id", "tags",
        "image_file", "note", "custom_attributes", "barcode", "brand", "color",
        "min_stock", "storage_method", "opened_date", "purchase_date",
        "warranty_months",
    ):
        setattr(item, field, getattr(body, field))
    if body.space_id:
        # H0 堵洞：PUT 全量编辑不允许把物品挪到别家庭的空间（跨家庭只走 /move 端点）
        target_space = db.get(models.Space, body.space_id)
        if not target_space or target_space.house_id != item.house_id:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="目标空间不属于该物品所在家庭，跨家庭请使用移动接口",
            )
        item.space_id = body.space_id
    item.modifier_id = user.id
    db.commit()
    db.refresh(item)
    return item


_ALLOWED_SOURCES = {"manual", "barcode", "ai", "import"}


@router.post("/{item_id}/quantity", response_model=schemas.ItemOut)
def change_quantity(
    item_id: str,
    body: schemas.QuantityIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """服务端原子增减：单条 UPDATE quantity = quantity + delta（数据库行级原子），
    并发多端不会互相覆盖丢失更新。减至 ≤0 移入垃圾桶并重置为 1（对齐 NestBack 语义）。

    同时写入 quantity_logs 流水（PUT 全量编辑不计流水，只有该端点记）。
    """
    if body.delta == 0:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="delta 不能为 0")
    source = (body.source or "manual").strip().lower()
    if source not in _ALLOWED_SOURCES:
        source = "manual"
    item = _get_item_or_404(db, item_id)
    house_id = item.house_id
    trash = _special_space(db, house_id, "trash") if body.delta < 0 else None

    if body.delta < 0:
        # 条件更新：quantity + delta > 0 才落增减；不满足则走清零分支
        stmt = (
            update(models.Item)
            .where(models.Item.id == item_id, models.Item.quantity + body.delta > 0)
            .values(quantity=models.Item.quantity + body.delta, modifier_id=user.id)
            .returning(models.Item.quantity)
        )
    else:
        stmt = (
            update(models.Item)
            .where(models.Item.id == item_id)
            .values(quantity=models.Item.quantity + body.delta, modifier_id=user.id)
            .returning(models.Item.quantity)
        )
    row = db.execute(stmt).first()

    if row is not None:
        after = int(row[0])
        before = after - body.delta
    else:
        # 仅当 delta<0 且 quantity+delta<=0：重置为 1 并移入垃圾桶
        # before 显式从 DB 取当前值——item.quantity 可能是 ORM 会话缓存的陈旧值，
        # 并发增减时流水会记错（SQLite 单写者下 SELECT+UPDATE 足够原子）
        before = db.execute(
            select(models.Item.quantity).where(models.Item.id == item_id)
        ).scalar_one_or_none()
        if before is None:
            before = item.quantity
        db.execute(
            update(models.Item)
            .where(models.Item.id == item_id)
            .values(
                quantity=1,
                space_id=trash.id if trash else models.Item.space_id,
                modifier_id=user.id,
            )
        )
        after = 1

    db.add(
        models.QuantityLog(
            item_id=item_id,
            house_id=house_id,
            delta=body.delta,
            before=before,
            after=after,
            source=source,
        )
    )
    db.commit()
    db.refresh(item)
    return item


@router.get("/{item_id}/quantity-logs", response_model=list[schemas.QuantityLogOut])
def list_quantity_logs(
    item_id: str,
    limit: int = Query(50, ge=1, le=200),
    offset: int = Query(0, ge=0),
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """数量变更流水（新→旧）。"""
    _get_item_or_404(db, item_id)
    return (
        db.query(models.QuantityLog)
        .filter(models.QuantityLog.item_id == item_id)
        .order_by(models.QuantityLog.created_at.desc(), models.QuantityLog.id.desc())
        .offset(offset)
        .limit(limit)
        .all()
    )


@router.post("/{item_id}/move", response_model=schemas.ItemOut)
def move_item(
    item_id: str,
    body: schemas.MoveIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    item = _get_item_or_404(db, item_id)
    target = db.get(models.Space, body.space_id)
    if not target:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="目标空间不存在")
    current = db.get(models.Space, item.space_id)
    target_is_recycle = target.type == "recycle"
    current_is_recycle = current is not None and current.type == "recycle"
    if target_is_recycle and not current_is_recycle:
        # 进回收站：记住原位置（服务端管理字段）
        item.original_space_id = item.space_id
        item.original_house_id = item.house_id
    elif current_is_recycle and not target_is_recycle:
        # 移出回收站：清空记忆，避免陈旧数据
        item.original_space_id = None
        item.original_house_id = None
    item.space_id = target.id
    item.house_id = target.house_id
    item.modifier_id = user.id
    db.commit()
    db.refresh(item)
    return item


@router.put("/{item_id}/attributes", response_model=list[schemas.ItemAttributeOut])
def replace_attributes(
    item_id: str,
    body: schemas.AttributesReplaceIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """整体替换物品属性（对齐客户端删后重插模式）。"""
    _get_item_or_404(db, item_id)
    db.query(models.ItemAttribute).filter(models.ItemAttribute.item_id == item_id).delete()
    for attr in body.attributes:
        db.add(models.ItemAttribute(item_id=item_id, attribute_id=attr.attribute_id, value=attr.value))
    db.commit()
    return (
        db.query(models.ItemAttribute)
        .filter(models.ItemAttribute.item_id == item_id)
        .all()
    )


@router.get("/{item_id}/attributes", response_model=list[schemas.ItemAttributeOut])
def list_attributes(
    item_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    _get_item_or_404(db, item_id)
    return db.query(models.ItemAttribute).filter(models.ItemAttribute.item_id == item_id).all()


@router.delete("/{item_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_item(
    item_id: str,
    permanent: bool = Query(False, description="true=物理删除并清理图片；默认移入回收站"),
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    item = _get_item_or_404(db, item_id)
    if not permanent:
        recycle = _special_space(db, item.house_id, "recycle")
        if recycle:
            if item.space_id != recycle.id:
                # 首次进回收站：记住原位置；重复软删不覆盖（防止记成回收站自己）
                item.original_space_id = item.space_id
                item.original_house_id = item.house_id
                item.space_id = recycle.id
                item.house_id = recycle.house_id
            db.commit()
        return None
    # 物理删除：image_file 引用计数检查（复制/拆分物品会共享同一文件）
    image_file = item.image_file
    ref_count = (
        db.query(models.Item)
        .filter(models.Item.image_file == image_file, models.Item.id != item.id)
        .count()
        + db.query(models.Space)
        .filter(models.Space.image_file == image_file)
        .count()
        if image_file
        else 0
    )
    db.delete(item)  # item_attributes 级联
    # 数量流水无 FK，手动清理避免孤儿
    db.query(models.QuantityLog).filter(models.QuantityLog.item_id == item_id).delete()
    db.commit()
    if image_file and ref_count == 0:
        delete_image_files(image_file)
    return None
