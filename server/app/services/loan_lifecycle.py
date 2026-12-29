# -*- coding: utf-8 -*-
"""借出生命周期共享逻辑（v8，B 组）。

- cancel_active_loans_for_item：显式核销/物理删除联动——覆盖 active/overdue/partial 借出
  自动置 cancelled、写 loan_events(cancelled)、给有账号的借用人写说明通知（v7 C7）。
  与调用方同事务（不单独 commit），失败由调用方整体回滚。
- add_loan_notification：创建/取消借用时写 AppNotification（借用人可见）。
  仅在借用人为家庭成员（有 borrower_user_id）时写；外部借用人无账号不写（B9）。
"""
from datetime import date, timedelta

from sqlalchemy import update
from sqlalchemy.orm import Session

from .. import models
from ..timeutil import utc_now_naive

# v1.13.11 第 9 项（M-12）：到期前多少天起才写「即将到期」站内提醒
LOAN_DUE_LEAD_DAYS = 3


def add_loan_notification(
    db: Session,
    owner_id: str | None,
    title: str,
    body: str,
    item_id: str | None = None,
    due_date: str | None = None,
    today: str | None = None,
) -> bool:
    """写站内通知；owner_id 为空（外部借用人）则跳过。

    v1.13.11 第 9 项（M-12）：只有「到期日 − 提前量（3 天）≤ 今天」才写 `loan_due`。
    旧行为在借出/延期当下无条件写提醒——借 30 天的东西当场收到「即将到期」，
    提醒也就失去了提醒的意义。返回是否真的写入。

    due_date 传 None 表示不做到期窗口判断（取消说明等非到期类通知沿用原行为）。
    """
    if not owner_id:
        return False
    if due_date is not None:
        try:
            due = date.fromisoformat(due_date)
        except ValueError:
            return False
        if today is None:
            today = utc_now_naive().date().isoformat()
        if (due - timedelta(days=LOAN_DUE_LEAD_DAYS)).isoformat() > today:
            return False
    db.add(
        models.AppNotification(
            owner_id=owner_id,
            title=title,
            body=body,
            type="loan_due",
            item_id=item_id,
        )
    )
    return True


def cancel_active_loans_for_item(
    db: Session, item_id: str, item_name: str, actor_user_id: str, reason: str
) -> int:
    """该物品 active/overdue/partial 借出 → cancelled（v1.14.0 S6 / 裁决 A）。

    裁决 A：仅由显式核销/物理删除路径触发；move_item 进回收站与删空间批量移
    **不调用本函数**，避免静默替用户销账。条件 UPDATE 保障并发下只取消一次；
    返回实际取消的借用笔数，写 loan_events + 通知；调用方负责 commit/回滚。
    """
    statuses = ("active", "overdue", "partial")
    loans = (
        db.query(models.ItemLoan)
        .filter(models.ItemLoan.item_id == item_id, models.ItemLoan.status.in_(statuses))
        .all()
    )
    now = utc_now_naive()
    cancelled = 0
    for loan in loans:
        # 条件更新防并发：若已被归还/核销改走状态，rowcount=0 则不写事件/通知
        res = db.execute(
            update(models.ItemLoan)
            .where(models.ItemLoan.id == loan.id, models.ItemLoan.status.in_(statuses))
            .values(
                status="cancelled",
                returned_at=now,
                note=((loan.note + "；") if loan.note else "") + reason,
            )
        )
        if res.rowcount != 1:
            continue
        db.add(
            models.LoanEvent(
                loan_id=loan.id,
                event_type="cancelled",
                actor_user_id=actor_user_id,
                quantity=0,
                note=reason,
            )
        )
        # 有账号的借用人收到说明通知；外部借用人只记名字不通知（B9）
        if loan.borrower_user_id:
            add_loan_notification(
                db,
                loan.borrower_user_id,
                "借用已取消",
                f"「{item_name}」的借用已取消：{reason}",
                item_id=item_id,
            )
        cancelled += 1
    return cancelled
