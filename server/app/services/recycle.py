# -*- coding: utf-8 -*-
"""物品移入回收站的统一位置收敛（v1.14.0 S6 / 裁决 A）。

口径（2026-12-29 用户裁决，维持 v1.13.10 §3-G1 旧定稿）：
- 只收敛「记住原位置 + 切 space_id/house_id + 记 modifier_id」这段位置逻辑，
  供 items.delete_item 软删与 items.move_item 进回收站共用；
- **本函数不取消任何借单**，spaces.delete_space 批量移亦不自动销账（避免静默替用户销账）；
  409 建借闸（loans.py SPECIAL_TYPES）保留；
- 既有 v7 C7「显式删除入口联动取消借用」由调用方显式触发，不因抽 helper 改变。
"""
from sqlalchemy.orm import Session

from .. import models


def move_item_to_recycle(
    db: Session, item: models.Item, *, user_id: str | None = None
) -> bool:
    """把物品移入本家庭回收站；返回 True 表示本次为首次进入（发生了原位置记忆）。

    找不到本家庭回收站时返回 False 且不改动物品（调用方需自行保证特殊空间存在）。
    """
    recycle = (
        db.query(models.Space)
        .filter(models.Space.house_id == item.house_id, models.Space.type == "recycle")
        .first()
    )
    if recycle is None:
        return False
    first_entry = item.space_id != recycle.id
    if first_entry:
        item.original_space_id = item.space_id
        item.original_house_id = item.house_id
    item.space_id = recycle.id
    item.house_id = recycle.house_id
    if user_id is not None:
        item.modifier_id = user_id
    return first_entry
