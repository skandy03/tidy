# -*- coding: utf-8 -*-
"""借出生命周期共享逻辑（v8，B 组）。

- cancel_active_loans_for_item：物品删除/进回收站时联动——该物品所有 active 借出
  自动置 cancelled、写 loan_events(cancelled)、给有账号的借用人写说明通知（v7 C7）。
  与调用方同事务（不单独 commit），失败由调用方整体回滚。
- add_loan_notification：创建/取消借用时写 AppNotification（借用人可见）。
  仅在借用人为家庭成员（有 borrower_user_id）时写；外部借用人无账号不写（B9）。
"""
from sqlalchemy.orm import Session

from .. import models
from ..timeutil import utc_now_naive


def add_loan_notification(
    db: Session,
    owner_id: str | None,
    title: str,
    body: str,
    item_id: str | None = None,
) -> None:
    """写站内通知；owner_id 为空（外部借用人）则跳过。"""
    if not owner_id:
        return
    db.add(
        models.AppNotification(
            owner_id=owner_id,
            title=title,
            body=body,
            type="loan_due",
            item_id=item_id,
        )
    )


def cancel_active_loans_for_item(
    db: Session, item_id: str, item_name: str, actor_user_id: str, reason: str
) -> int:
    """该物品所有 active 借出 → cancelled（联动物品删除/进回收站，v7 C7）。

    返回取消的借用笔数。写 loan_events + 通知；调用方负责 commit/回滚。
    """
    loans = (
        db.query(models.ItemLoan)
        .filter(models.ItemLoan.item_id == item_id, models.ItemLoan.status == "active")
        .all()
    )
    now = utc_now_naive()
    for loan in loans:
        loan.status = "cancelled"
        loan.returned_at = now
        loan.note = ((loan.note + "；") if loan.note else "") + reason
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
    return len(loans)
