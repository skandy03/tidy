"""家庭路由。建 house 时自动生成 pending/trash/recycle 三个不可删特殊空间（对齐 NestBack）。"""
from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session

from .. import models, schemas
from ..deps import get_current_user, get_db

router = APIRouter(prefix="/api/houses", tags=["houses"])


def create_special_spaces(db: Session, house_id: str) -> None:
    for space_type, name in (("pending", "待整理"), ("trash", "垃圾桶"), ("recycle", "回收站")):
        db.add(
            models.Space(
                house_id=house_id,
                name=name,
                type=space_type,
            )
        )


@router.get("", response_model=list[schemas.HouseOut])
def list_houses(
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    return db.query(models.House).order_by(models.House.created_at).all()


@router.post("", response_model=schemas.HouseOut, status_code=status.HTTP_201_CREATED)
def create_house(
    body: schemas.HouseIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    if not body.name.strip():
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="名称不能为空")
    house = models.House(name=body.name.strip(), is_default=body.is_default)
    if body.is_default:
        db.query(models.House).update({models.House.is_default: False})
    db.add(house)
    db.flush()
    create_special_spaces(db, house.id)
    db.commit()
    db.refresh(house)
    return house


@router.get("/{house_id}", response_model=schemas.HouseOut)
def get_house(
    house_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    house = db.get(models.House, house_id)
    if not house:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="家庭不存在")
    return house


@router.put("/{house_id}", response_model=schemas.HouseOut)
def update_house(
    house_id: str,
    body: schemas.HouseIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    house = db.get(models.House, house_id)
    if not house:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="家庭不存在")
    house.name = body.name.strip()
    if body.is_default:
        db.query(models.House).update({models.House.is_default: False})
        house.is_default = True
    db.commit()
    db.refresh(house)
    return house


@router.delete("/{house_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_house(
    house_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    house = db.get(models.House, house_id)
    if not house:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="家庭不存在")
    # 级联：spaces(cascade) + items 按归属删除；图片文件清理由 export/images 路由的共享工具处理
    from ..images_utils import delete_house_images  # 延迟导入避免循环

    item_rows = (
        db.query(models.Item.id, models.Item.image_file)
        .filter(models.Item.house_id == house_id)
        .all()
    )
    item_ids = [row[0] for row in item_rows]
    item_image_files = [row[1] for row in item_rows if row[1]]
    space_image_files = [
        row[0]
        for row in db.query(models.Space.image_file)
        .filter(models.Space.house_id == house_id, models.Space.image_file.isnot(None))
        .all()
    ]
    # quantity_logs / app_notifications 无外键，应用层负责清理（防孤儿流水/通知）
    db.query(models.QuantityLog).filter(models.QuantityLog.house_id == house_id).delete(
        synchronize_session=False
    )
    if item_ids:
        db.query(models.AppNotification).filter(
            models.AppNotification.item_id.in_(item_ids)
        ).delete(synchronize_session=False)
    db.query(models.Item).filter(models.Item.house_id == house_id).delete(
        synchronize_session=False
    )
    db.delete(house)  # spaces 级联
    db.commit()
    delete_house_images(item_image_files + space_image_files)
    return None
