"""统计路由：按天聚合的消耗数据（来自 quantity_logs 流水）。

口径（v1.13.13 第 7 项在 docs/API.md 同步明示）：
- 只统计 delta < 0 的记录（消耗）；**全源计入**——manual / scan / barcode / ai /
  import / loan 的负 delta 一视同仁（导入时的负 delta 也算消耗），不做来源过滤。
- PUT 全量编辑不产生流水，不计入；借出 / 归还不写数量流水，不计入。
- consumed = 当日 sum(-delta)，changes = 当日负流水条数；无消耗的日期补 0。
"""
from datetime import timedelta

from fastapi import APIRouter, Depends, Query
from sqlalchemy import func
from sqlalchemy.orm import Session

from .. import models, schemas
from ..deps import get_current_user, get_db, get_membership
from ..timeutil import utc_now_naive

router = APIRouter(prefix="/api/stats", tags=["stats"])


@router.get("/consumption", response_model=list[schemas.ConsumptionDayOut])
def consumption(
    house_id: str,
    days: int = Query(30, ge=1, le=365),
    tz_offset_minutes: int = Query(0, ge=-840, le=840),
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """按客户端日历日聚合近 N 天消耗；无消耗的日期补 0（便于客户端直接画图）。

    tz_offset_minutes：客户端本地时区偏移（东八区=480）。created_at 存 UTC，
    日界与分组统一按该偏移折算，消除「服务器 UTC、用户东八区」口径错位
    （此前 UTC 16:00-24:00 的消耗会被算进错误的一天）。
    """
    offset = timedelta(minutes=tz_offset_minutes)
    get_membership(db, user, house_id)  # v6：统计按成员资格过闸（viewer 可看）
    now_client = utc_now_naive() + offset
    today = now_client.replace(hour=0, minute=0, second=0, microsecond=0)
    since = today - timedelta(days=days - 1)

    rows = (
        db.query(
            func.date(
                models.QuantityLog.created_at,
                f"{tz_offset_minutes:+d} minutes",
            ).label("day"),
            func.sum(-models.QuantityLog.delta).label("consumed"),
            func.count(models.QuantityLog.id).label("changes"),
        )
        .join(models.Item, models.Item.id == models.QuantityLog.item_id)
        .filter(
            models.Item.house_id == house_id,
            models.QuantityLog.delta < 0,
            models.QuantityLog.created_at >= since - offset,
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
