"""统计路由：按天聚合的消耗数据（来自 quantity_logs 流水）。

口径：只统计 delta < 0 的记录（消耗）；PUT 全量编辑不产生流水，不计入。
"""
from datetime import datetime, timedelta

from fastapi import APIRouter, Depends, Query
from sqlalchemy import func
from sqlalchemy.orm import Session

from .. import models, schemas
from ..deps import get_current_user, get_db

router = APIRouter(prefix="/api/stats", tags=["stats"])


@router.get("/consumption", response_model=list[schemas.ConsumptionDayOut])
def consumption(
    house_id: str,
    days: int = Query(30, ge=1, le=365),
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """按本地日历日聚合近 N 天消耗；无消耗的日期补 0（便于客户端直接画图）。"""
    today = datetime.now().replace(hour=0, minute=0, second=0, microsecond=0)
    since = today - timedelta(days=days - 1)

    rows = (
        db.query(
            func.date(models.QuantityLog.created_at, "localtime").label("day"),
            func.sum(-models.QuantityLog.delta).label("consumed"),
            func.count(models.QuantityLog.id).label("changes"),
        )
        .join(models.Item, models.Item.id == models.QuantityLog.item_id)
        .filter(
            models.Item.house_id == house_id,
            models.QuantityLog.delta < 0,
            models.QuantityLog.created_at >= since,
        )
        .group_by("day")
        .all()
    )
    by_day = {row.day: (int(row.consumed or 0), int(row.changes or 0)) for row in rows}

    result = []
    for i in range(days):
        day = (since + timedelta(days=i)).date().isoformat()
        consumed, changes = by_day.get(day, (0, 0))
        result.append(schemas.ConsumptionDayOut(date=day, consumed=consumed, changes=changes))
    return result
