# -*- coding: utf-8 -*-
"""回收站 / 垃圾桶物品只读闸（v1.13.13 第 9 项，A2 定稿口径）。

- trash（数量清零自动移入）与 recycle（用户主动移入）里的物品视为归档只读：
  **禁止新绑短码、禁止上传附件**（借出闸已在 v1.13.10 第 5 项落地，沿用 loans.py 口径）。
- pending（待整理）不是归档态：保留可绑码、可传附件。
- 物品恢复出特殊空间后闸门自动解除（闸门只看当前所在空间的 type）。
"""
from fastapi import HTTPException, status

from .. import models

# 归档只读：垃圾桶 / 回收站（不含待整理）
ARCHIVE_TYPES = ("trash", "recycle")


def ensure_not_archived(db, item, action: str) -> None:
    """item 当前位于垃圾桶/回收站 → 409；action 为动作名（如「绑定短码」「上传附件」）。"""
    space = db.get(models.Space, item.space_id) if item.space_id else None
    if space is not None and space.type in ARCHIVE_TYPES:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"该物品已在回收站/垃圾桶，无法{action}",
        )
