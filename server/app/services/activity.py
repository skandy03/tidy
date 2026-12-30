"""家庭动态留痕（v6 决策 7）：best-effort 独立事务，失败不阻断主操作。

- 写入时机：主操作 commit 之后调用，用独立 Session 落库（与主事务解耦，
  接受"极端情况漏一条日志"的代价；两全方案互斥，定稿选 best-effort）
- summary：中文摘要句在写入瞬间生成，是动态展示的唯一来源（不 join 用户表）
- target_name/summary 写入时快照完整，成员改名/删号不重算署名
- 滚动清理：每家庭 90 天 / 2000 条，超限删最旧（写日志时顺带执行，零额外任务）
"""
import json
import logging
from datetime import timedelta

from ..database import SessionLocal
from .. import models
from ..money import to_cents, to_yuan
from ..timeutil import utc_now_naive

logger = logging.getLogger("tidy.activity")

RETENTION_DAYS = 90
RETENTION_MAX_ROWS = 2000

# v1.13.13 第 2 项：补齐分类/品牌/计数方式/位置，避免关键改动不留痕
_KEY_FIELDS = (
    "name", "quantity", "unit", "price", "expire_date", "note",
    "category", "category_id", "brand", "tracking_mode", "space_id",
)

_FIELD_NAMES = {
    "name": "名称", "quantity": "数量", "unit": "单位",
    "price": "价格", "expire_date": "到期日", "note": "备注",
    "category": "分类", "category_id": "分类ID", "brand": "品牌",
    "tracking_mode": "计数方式", "space_id": "位置",
}


def display_names(db, user_ids, house_id: str | None = None) -> dict[str, str]:
    """批量署名（v1.13.13 第 8 项）：口径与 _display_name 完全一致，供列表/详情一次查完。"""
    ids = {u for u in user_ids if u}
    if not ids:
        return {}
    q = db.query(models.HouseMembership).filter(
        models.HouseMembership.user_id.in_(ids)
    )
    if house_id:
        q = q.filter(models.HouseMembership.house_id == house_id)
    named = {m.user_id: m.display_name for m in q.all() if m.display_name}
    out: dict[str, str] = {}
    for uid in ids:
        if uid in named:
            out[uid] = named[uid]
            continue
        user = db.get(models.User, uid)
        out[uid] = (user.nickname or user.username) if user else "有人"
    return out


def _display_name(db, user_id: str, house_id: str | None = None) -> str:
    """署名：目标家庭的 membership.display_name 优先，其次 nickname，最后 username。"""
    return display_names(db, [user_id], house_id).get(user_id, "有人")


def _space_name(db, space_id: str | None) -> str | None:
    if not space_id:
        return None
    s = db.get(models.Space, space_id)
    return s.name if s else None


# ---------- 摘要生成（服务端唯一展示来源） ----------

def summary_item_add(db, user_id: str, item) -> str:
    who = _display_name(db, user_id, item.house_id)
    where = _space_name(db, item.space_id) or "未知位置"
    return f"{who} 添加了「{item.name}」→ {where}"


def summary_item_update(db, user_id: str, item, changes: dict) -> str:
    """changes: {字段名: [旧值, 新值]}——仅关键字段。"""
    who = _display_name(db, user_id, item.house_id)
    if not changes:
        return f"{who} 更新了「{item.name}」"
    parts = []
    for f, (old, new) in changes.items():
        if f == "space_id":
            # v1.13.13 第 2 项：位置变动摘要显示空间名，不把内部 id 甩给用户
            old = _space_name(db, None if old in ("无", "None", "null") else old) or "未知位置"
            new = _space_name(db, None if new in ("无", "None", "null") else new) or "未知位置"
        parts.append(f"{_FIELD_NAMES.get(f, f)} {old} → {new}")
    return f"{who} 把「{item.name}」{'、'.join(parts)}"


def summary_item_delete(db, user_id: str, item) -> str:
    """软删（进回收站）：删除前快照名字 + 原位置。"""
    who = _display_name(db, user_id, item.house_id)
    where = _space_name(db, getattr(item, "original_space_id", None)) or "未知位置"
    return f"{who} 删除了「{item.name}」（原在 {where}）"


def summary_item_restore(db, user_id: str, item_name: str, space_name: str | None, house_id: str | None = None) -> str:
    who = _display_name(db, user_id, house_id)
    where = space_name or "原位置"
    return f"{who} 恢复了「{item_name}」→ {where}"


def summary_item_move(db, user_id: str, item_name: str, from_name: str | None, to_name: str | None, house_id: str | None = None) -> str:
    who = _display_name(db, user_id, house_id)
    return f"{who} 把「{item_name}」从 {from_name or '未知位置'} 移到 {to_name or '未知位置'}"


def summary_item_move_out(db, user_id: str, item_name: str, from_name: str | None,
                          to_house_name: str | None = None, house_id: str | None = None) -> str:
    """v1.13.13 第 2 项：跨家庭移动在源家庭留痕（此前只有目标家庭有 item_move）。"""
    who = _display_name(db, user_id, house_id)
    target = f"移出到「{to_house_name}」" if to_house_name else "移出家庭"
    return f"{who} 把「{item_name}」{target}（原在 {from_name or '未知位置'}）"


def summary_item_permanent_delete(db, user_id: str, item_name: str, house_id: str | None = None) -> str:
    who = _display_name(db, user_id, house_id)
    return f"{who} 彻底删除了「{item_name}」"


def summary_qty_change(db, user_id: str, item_name: str, before: int, after: int, house_id: str | None = None) -> str:
    who = _display_name(db, user_id, house_id)
    return f"{who} 把「{item_name}」数量 {before} → {after}"


def summary_space_add(db, user_id: str, space) -> str:
    who = _display_name(db, user_id, space.house_id)
    return f"{who} 添加了空间「{space.name}」"


def summary_space_update(db, user_id: str, old_name: str, new_name: str, house_id: str | None = None) -> str:
    who = _display_name(db, user_id, house_id)
    if old_name != new_name:
        return f"{who} 把空间「{old_name}」改名为「{new_name}」"
    return f"{who} 更新了空间「{new_name}」"


def summary_space_delete(db, user_id: str, space_name: str, items_moved: int, house_id: str | None = None) -> str:
    who = _display_name(db, user_id, house_id)
    suffix = f"，{items_moved} 件物品移入回收站" if items_moved else ""
    return f"{who} 删除了空间「{space_name}」{suffix}"


def summary_code_bind(db, user_id: str, target_name: str, code: str, house_id: str | None = None) -> str:
    who = _display_name(db, user_id, house_id)
    return f"{who} 把「{target_name}」绑定了物品码 {code}"


def summary_batch_import(db, user_id: str, house_name: str, items_created: int, house_id: str | None = None) -> str:
    who = _display_name(db, user_id, house_id)
    return f"{who} 批量导入 {items_created} 件物品到「{house_name}」"


def summary_undo(db, user_id: str, target_name: str, action: str, house_id: str | None = None) -> str:
    who = _display_name(db, user_id, house_id)
    action_names = {
        "item_trash": "删除", "item_move": "移动",
        "item_update": "编辑", "qty_change": "数量调整",
    }
    return f"{who} 撤销了「{target_name}」的{action_names.get(action, action)}"


def summary_member_leave(db, user_id: str, house_id: str, leaver_name: str | None = None) -> str:
    """v1.9.1：成员自助退出。leaver_name 由调用方在删除 membership 前快照。

    删除后 _display_name 查不到家庭显示名会回退 nickname/username，故必须传快照。
    """
    who = leaver_name or _display_name(db, user_id, house_id)
    return f"{who} 退出了家庭"


ROLE_LABELS = {"owner": "屋主", "editor": "可编辑", "viewer": "只读"}


def summary_member_remove(db, actor_id: str, target_id: str, house_id: str,
                          target_name: str | None = None) -> str:
    """v1.13.11 第 8 项（T427）：屋主移除成员。target_name 由调用方在删除前快照。"""
    who = _display_name(db, actor_id, house_id)
    victim = target_name or _display_name(db, target_id, house_id)
    return f"{who} 把 {victim} 移出了家庭"


def summary_member_role_change(db, actor_id: str, target_id: str, house_id: str,
                               old_role: str, new_role: str,
                               target_name: str | None = None) -> str:
    """v1.13.11 第 8 项（T428）：角色变更。两人显示名由调用方在改角色前快照。"""
    who = _display_name(db, actor_id, house_id)
    victim = target_name or _display_name(db, target_id, house_id)
    return (
        f"{who} 把 {victim} 的角色由「{ROLE_LABELS.get(old_role, old_role)}」"
        f"改为「{ROLE_LABELS.get(new_role, new_role)}」"
    )


def summary_owner_transfer(db, old_id: str, new_id: str, house_id: str,
                           old_name: str | None = None, new_name: str | None = None) -> str:
    """v1.9.1：屋主转移。两人显示名由调用方在改角色前快照。"""
    old = old_name or _display_name(db, old_id, house_id)
    new = new_name or _display_name(db, new_id, house_id)
    return f"屋主由 {old} 转移给 {new}"


def summary_owner_claim(db, user_id: str, house_id: str) -> str:
    """v1.13.13 第 4 项：无主家庭自救——最早加入的 editor 自动认领屋主。"""
    who = _display_name(db, user_id, house_id)
    return f"{who} 成为屋主（原屋主已离开，自动接手）"


# ---------- v8 家庭协作（A 盘点 / B 借出） ----------

def summary_inventory_create(db, user_id: str, title: str, assignee_count: int, house_id: str) -> str:
    who = _display_name(db, user_id, house_id)
    return f"{who} 发起了盘点「{title}」，分派 {assignee_count} 人"


def summary_inventory_close(db, user_id: str, title: str, house_id: str) -> str:
    who = _display_name(db, user_id, house_id)
    return f"{who} 关闭了盘点「{title}」"


def summary_maintenance_gc(
    db, user_id: str, deleted_count: int, deleted_bytes: int, house_id: str
) -> str:
    """v1.13.13 第 10 项：手动孤儿文件清理（仅 deleted_count > 0 时写动态）。"""
    who = _display_name(db, user_id, house_id)
    return f"{who} 手动清理了 {deleted_count} 个孤儿文件（{deleted_bytes} 字节）"


def summary_loan_create(db, user_id: str, item_name: str, borrower_name: str,
                       quantity: int, house_id: str) -> str:
    who = _display_name(db, user_id, house_id)
    return f"{who} 把「{item_name}」×{quantity} 借给 {borrower_name}"


def summary_loan_return(db, user_id: str, item_name: str, quantity: int, result: str,
                        house_id: str) -> str:
    who = _display_name(db, user_id, house_id)
    label = {"returned": "归还", "damaged": "损坏归还", "lost": "丢失"}.get(result, "归还")
    return f"{who} 处理「{item_name}」{quantity} 件：{label}"


def summary_loan_cancel(db, user_id: str, item_name: str, borrower_name: str, house_id: str) -> str:
    who = _display_name(db, user_id, house_id)
    return f"{who} 取消了「{item_name}」的借出（借用人 {borrower_name}）"


# ---------- 核心写入 ----------

def log_activity(
    house_id: str,
    user_id: str,
    action: str,
    target_type: str,
    target_name: str,
    summary: str,
    target_id: str | None = None,
    meta: dict | None = None,
    is_undo: bool = False,
) -> None:
    """best-effort 写入：独立 Session + 独立 commit，失败仅记日志不抛出。"""
    try:
        with SessionLocal() as db:
            db.add(
                models.HouseActivityLog(
                    house_id=house_id,
                    user_id=user_id,
                    action=action,
                    target_type=target_type,
                    target_id=target_id,
                    target_name=target_name,
                    summary=summary,
                    meta=json.dumps(meta, ensure_ascii=False) if meta else None,
                    is_undo=is_undo,
                    created_at=utc_now_naive(),
                )
            )
            db.commit()
            _enforce_retention(db, house_id)
    except Exception:
        logger.exception("activity log failed (house=%s action=%s)", house_id, action)


def _enforce_retention(db, house_id: str) -> None:
    """滚动保留：90 天前的全删 + 总量超 2000 条删最旧。"""
    cutoff = utc_now_naive() - timedelta(days=RETENTION_DAYS)
    db.query(models.HouseActivityLog).filter(
        models.HouseActivityLog.house_id == house_id,
        models.HouseActivityLog.created_at < cutoff,
    ).delete(synchronize_session=False)
    total = (
        db.query(models.HouseActivityLog)
        .filter(models.HouseActivityLog.house_id == house_id)
        .count()
    )
    if total > RETENTION_MAX_ROWS:
        excess = total - RETENTION_MAX_ROWS
        oldest_ids = [
            row[0]
            for row in db.query(models.HouseActivityLog.id)
            .filter(models.HouseActivityLog.house_id == house_id)
            .order_by(models.HouseActivityLog.created_at.asc(), models.HouseActivityLog.id.asc())
            .limit(excess)
            .all()
        ]
        db.query(models.HouseActivityLog).filter(
            models.HouseActivityLog.id.in_(oldest_ids)
        ).delete(synchronize_session=False)
    db.commit()


def redact_price_for_viewer(meta_raw: str | None, summary: str) -> tuple[str | None, str]:
    """v1.13.12 第 4 项（F1）：viewer 视图脱敏价格变更。

    写入侧不动（owner/editor 审计完整）；仅输出侧对 viewer：
    - meta 去掉 price 键（前后金额一并去掉），空了就返回 None；
    - 摘要里「价格 旧 → 新」改写成「价格已隐藏」（摘要由 key_changes 的同一格式生成）。
    """
    if not meta_raw:
        return meta_raw, summary
    try:
        meta = json.loads(meta_raw)
    except (ValueError, TypeError):
        return meta_raw, summary
    if not isinstance(meta, dict) or "price" not in meta:
        return meta_raw, summary
    pair = meta.pop("price")
    if isinstance(pair, (list, tuple)) and len(pair) == 2:
        summary = summary.replace(f"价格 {pair[0]} → {pair[1]}", "价格已隐藏")
    out = json.dumps(meta, ensure_ascii=False) if meta else None
    return out, summary


def key_changes(item, body, fields=_KEY_FIELDS) -> dict:
    """对比 ORM 对象与请求体，返回关键字段变化 {字段: [旧值, 新值]}。

    注意：必须在 setattr 之前调用（调用方先算 changes 再赋值）。
    """
    changes = {}
    for f in fields:
        old = getattr(item, f, None)
        new = getattr(body, f, None)
        if f == "price":
            # v12 M4：库内 price 是整数「分」，请求体仍是「元」浮点——
            # 比较前先换到同一口径（分），展示再还原为「元」，
            # 摘要「价格 10.0 → 20.0」与 viewer 脱敏替换口径保持不变
            old_c = old
            new_c = to_cents(new)
            if old_c != new_c:
                changes[f] = [
                    str(to_yuan(old_c)) if old_c is not None else "无",
                    str(to_yuan(new_c)) if new_c is not None else "无",
                ]
            continue
        if old != new:
            changes[f] = [str(old) if old is not None else "无", str(new) if new is not None else "无"]
    return changes
