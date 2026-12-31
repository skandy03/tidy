# -*- coding: utf-8 -*-
"""物品移入回收站的统一位置收敛（v1.14.0 S6 / 裁决 A）。

口径（2026-12-29 用户裁决，维持 v1.13.10 §3-G1 旧定稿）：
- 只收敛「记住原位置 + 切 space_id/house_id + 记 modifier_id」这段位置逻辑，
  供 items.delete_item 软删与 items.move_item 进回收站共用；
- **本函数不取消任何借单**，spaces.delete_space 批量移亦不自动销账（避免静默替用户销账）；
  409 建借闸（loans.py SPECIAL_TYPES）保留；
- 既有 v7 C7「显式删除入口联动取消借用」由调用方显式触发，不因抽 helper 改变。
"""
import logging
import os

from sqlalchemy import update
from sqlalchemy.orm import Session

from .. import models
from ..timeutil import utc_now_naive

log = logging.getLogger(__name__)


def move_item_to_recycle(
    db: Session, item: models.Item, *, user_id: str | None = None
) -> bool:
    """把物品移入本家庭回收站；返回 True 表示本次为首次进入（发生了原位置记忆）。

    找不到本家庭回收站时返回 False 且不改动物品（调用方需自行保证特殊空间存在）。

    v12 M1：用 Core `update()` 语句写入（软删时间 deleted_at + 位置记忆），
    **不触发 ORM onupdate，因此不动 `updated_at`**——否则软删会刷新 updated_at、
    让并发编辑（CAS 基准过期）误报 409（§10.1-4）。Core update 后 `db.refresh(item)`
    同步 ORM 状态，调用方读 `item.original_space_id` 等字段仍是新值。
    """
    recycle = (
        db.query(models.Space)
        .filter(models.Space.house_id == item.house_id, models.Space.type == "recycle")
        .first()
    )
    if recycle is None:
        return False
    first_entry = item.space_id != recycle.id
    values: dict = {
        models.Item.space_id: recycle.id,
        models.Item.house_id: recycle.house_id,
        models.Item.modifier_id: user_id,
        # 显式写回原 updated_at：列级 onupdate=_now 对 Core update 同样生效，
        # 不显式给值就会刷新 updated_at（与软删不动 updated_at 的约定冲突，§10.1-4）
        models.Item.updated_at: item.updated_at,
    }
    if first_entry:
        values[models.Item.original_space_id] = item.space_id
        values[models.Item.original_house_id] = item.house_id
        values[models.Item.deleted_at] = utc_now_naive()
    db.execute(update(models.Item).where(models.Item.id == item.id).values(values))
    db.refresh(item)
    return first_entry


# ---- v12 M1：回收站保留期 ----

# 保留期默认值（天）：回收站里 deleted_at 超过该天数的物品，启动时惰性彻底删除。
# 环境变量 TIDY_RECYCLE_RETENTION_DAYS 可覆盖；设为 0 表示关闭自动清理。
RECYCLE_RETENTION_DAYS_DEFAULT = 30


def recycle_retention_days() -> int:
    """回收站保留天数：环境变量优先，非法/缺省回退默认 30 天，0=关闭。"""
    raw = (os.environ.get("TIDY_RECYCLE_RETENTION_DAYS") or "").strip()
    if not raw:
        return RECYCLE_RETENTION_DAYS_DEFAULT
    try:
        val = int(raw)
    except ValueError:
        return RECYCLE_RETENTION_DAYS_DEFAULT
    return max(0, val)


def purge_expired_recycle(db: Session, days: int | None = None) -> int:
    """启动惰性清理：彻底删除回收站里超过保留期的物品，返回删除件数。

    与 DELETE ?permanent=true 同口径（取消活跃借单、删附件/属性/流水、图片按引用计数删盘），
    但操作者可能不在线——动态署名用「系统自动清理」，借单事件记屋主为 actor。
    无屋主的家庭跳过（无法归属事件）；单件失败整体回滚该件、不影响其余件与启动。
    """
    from datetime import timedelta

    from ..database import DOCUMENTS_DIR
    from ..images_utils import delete_image_files
    from . import activity
    from .loan_lifecycle import cancel_active_loans_for_item

    if days is None:
        days = recycle_retention_days()
    if days <= 0:
        return 0
    cutoff = utc_now_naive() - timedelta(days=days)
    # v1.15.4 A1：只扫「回收站」空间里的物品——必须 join 空间按 type 过滤：
    # ① 垃圾桶（type='trash'）数量归零入桶也写 deleted_at，旧实现会把桶里物品当过期件删掉；
    # ② 物品被移回普通空间后若残留 deleted_at（PUT/移出路径未清），旧实现会误删活物品。
    expired = (
        db.query(models.Item)
        .join(models.Space, models.Space.id == models.Item.space_id)
        .filter(
            models.Space.type == "recycle",
            models.Item.deleted_at.isnot(None),
            models.Item.deleted_at < cutoff,
        )
        .all()
    )
    purged = 0
    for item in expired:
        iid = item.id
        try:
            name, house_id, image_file = item.name, item.house_id, item.image_file
            owner = (
                db.query(models.HouseMembership.user_id)
                .filter(
                    models.HouseMembership.house_id == house_id,
                    models.HouseMembership.role == "owner",
                )
                .first()
            )
            if owner is None:
                continue
            actor_id = owner[0]
            ref_count = (
                db.query(models.Item)
                .filter(models.Item.image_file == image_file, models.Item.id != iid)
                .count()
                + db.query(models.Space).filter(models.Space.image_file == image_file).count()
                + db.query(models.User).filter(models.User.avatar_file == image_file).count()
                if image_file
                else 0
            )
            cancel_active_loans_for_item(db, iid, name, actor_id, "回收站保留期到期自动清理")
            doc_files = [
                r[0]
                for r in db.query(models.ItemDocument.filename)
                .filter(models.ItemDocument.item_id == iid)
                .all()
            ]
            db.query(models.ItemDocument).filter(models.ItemDocument.item_id == iid).delete()
            db.delete(item)  # item_attributes 级联
            db.query(models.QuantityLog).filter(models.QuantityLog.item_id == iid).delete()
            db.commit()
            activity.log_activity(
                house_id, actor_id, "item_delete", "item", name,
                f"回收站保留期到期（{days} 天），系统自动清理了「{name}」",
                target_id=iid,
            )
            if image_file and ref_count == 0:
                delete_image_files(image_file)
            for fname in doc_files:
                try:
                    (DOCUMENTS_DIR / fname).unlink(missing_ok=True)
                except OSError:
                    pass
            purged += 1
        except Exception:  # noqa: BLE001 — v1.15.4 A1：单件异常只回滚本件，不阻塞其余件与启动
            db.rollback()
            log.exception("recycle retention purge: item %s failed, skipped", iid)
            continue
    return purged
