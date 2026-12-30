# -*- coding: utf-8 -*-
"""B 借出归还路由（v8）：借出 / 列表 / 详情 / 逐行归还 / 延期 / 取消。

权限矩阵（§3.3 v7 C4，house_id 入路径统一走 require_house_role）：
- 写操作（建/还/延期/取消）：editor+（viewer 全只读 403）
- 读操作：viewer 可读
- 外部借用人（仅填名字、无账号）：不产生 AppNotification，只能由 owner/editor 代还（B9）

关键口径：
- v7 C1：借出/普通归还**不写 quantity_logs**（该表无 note/ref/user_id，且借出不改 items.quantity
  时 before/after 语义不成立）；流水只记 loan_events。
- v1.13.8 第 8 项：result=lost 归还时同事务扣减 items.quantity 并补写一条
  quantity_logs(source='lost_writeoff')，防止丢失物库存复活可再借。
- §2.2 A2：借出不改 items.quantity；借出时同事务校验「未归还之和 + 本次 ≤ items.quantity」；
  可用量 = items.quantity − 未归还借出量（实时算）。
- v7 C8：qty 型部分归还出现混合结果按 result 拆行，单行 status 只承载一种结果。
- §2.2 A4：到期用日历日期 due_date（YYYY-MM-DD），按本地日期比较——当天 Due today、次日起逾期。
- §2.2 A6：tracking_mode=serial 强制 quantity=1。
"""
import re
from datetime import timedelta

from fastapi import APIRouter, Depends, Header, HTTPException, Query, status
from sqlalchemy.orm import Session

from .. import idempotency, models, schemas
from ..deps import RESOURCE_NOT_FOUND_DETAIL, get_db, get_db_write, require_house_role
from ..services import activity
from ..services.loan_lifecycle import add_loan_notification, cancel_active_loans_for_item
from ..timeutil import to_date_string, utc_now_naive

router = APIRouter(prefix="/api/houses", tags=["loans"])

_DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
_RESULTS = ("returned", "damaged", "lost")


# ---------- helpers ----------

def _get_loan_or_404(db: Session, loan_id: str, house_id: str) -> models.ItemLoan:
    loan = db.get(models.ItemLoan, loan_id)
    if not loan or loan.house_id != house_id:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="借用不存在")
    return loan


def _get_item_or_404(db: Session, item_id: str, house_id: str) -> models.Item:
    item = db.get(models.Item, item_id)
    if not item or item.house_id != house_id:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=RESOURCE_NOT_FOUND_DETAIL)
    return item


def _validate_due_date(due_date: str | None) -> str | None:
    if due_date is None:
        return None
    d = to_date_string(due_date)
    if not d or not _DATE_RE.match(d):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST, detail="due_date 格式应为 YYYY-MM-DD"
        )
    return d


def _unreturned(db: Session, item_id: str) -> int:
    """该物品当前未归还借出总量（跨所有 active 借单）。"""
    loans = (
        db.query(models.ItemLoan)
        .filter(models.ItemLoan.item_id == item_id, models.ItemLoan.status == "active")
        .all()
    )
    return sum(l.quantity - l.returned_quantity for l in loans)


def _borrower_display_name(db: Session, user_id: str, house_id: str) -> str:
    m = (
        db.query(models.HouseMembership)
        .filter(
            models.HouseMembership.house_id == house_id,
            models.HouseMembership.user_id == user_id,
        )
        .first()
    )
    if m and m.display_name:
        return m.display_name
    user = db.get(models.User, user_id)
    if not user:
        return "未知成员"
    return user.nickname or user.username


def _loan_dict(db: Session, loan: models.ItemLoan, item_by_id: dict | None = None) -> dict:
    # v1.13.7：可选批量索引，列表查询避免逐条 db.get（消除 N+1）
    item = item_by_id.get(loan.item_id) if item_by_id is not None else db.get(models.Item, loan.item_id)
    return {
        "id": loan.id,
        "house_id": loan.house_id,
        "item_id": loan.item_id,
        "item_name": item.name if item else None,
        "borrower_user_id": loan.borrower_user_id,
        "borrower_name_snapshot": loan.borrower_name_snapshot,
        "quantity": loan.quantity,
        "returned_quantity": loan.returned_quantity,
        "loaned_at": loan.loaned_at,
        "due_date": loan.due_date,
        "returned_at": loan.returned_at,
        "loaned_by": loan.loaned_by,
        "status": loan.status,
        "note": loan.note,
    }


def _clear_loan_notifications(db: Session, loan: models.ItemLoan) -> None:
    """归还/取消后清理陈旧提醒（借用人未读的 loan_due 标记已读）。

    v1.13.7：若该借用人对本物品仍有其它 active 借单，**不清理**——
    AppNotification 无 loan_id 列，早退可避免误清另一笔未归还借单的提醒。
    """
    if not loan.borrower_user_id:
        return
    other_active = (
        db.query(models.ItemLoan.id)
        .filter(
            models.ItemLoan.house_id == loan.house_id,
            models.ItemLoan.item_id == loan.item_id,
            models.ItemLoan.borrower_user_id == loan.borrower_user_id,
            models.ItemLoan.status == "active",
            models.ItemLoan.id != loan.id,
        )
        .first()
    )
    if other_active:
        return
    db.query(models.AppNotification).filter(
        models.AppNotification.owner_id == loan.borrower_user_id,
        models.AppNotification.type == "loan_due",
        models.AppNotification.item_id == loan.item_id,
        models.AppNotification.is_read.is_(False),
    ).update({models.AppNotification.is_read: True})


def _local_today(tz_offset_minutes: int) -> str:
    """客户端本地日期（A4：到期按本地日期比较）。UTC + offset 取日期，不做跨日换算。"""
    return (utc_now_naive() + timedelta(minutes=tz_offset_minutes)).date().isoformat()


# ---------- 建借出 ----------

@router.post("/{house_id}/loans", response_model=schemas.LoanOut, status_code=status.HTTP_201_CREATED)
def create_loan(
    house_id: str,
    body: schemas.LoanCreateIn,
    idempotency_key: str | None = Header(
        None, alias="Idempotency-Key", description="可选幂等键（≤64 位可见 ASCII），重放返回首次结果"
    ),
    # v1.11.7 D1=B：写事务（读前 BEGIN IMMEDIATE）——可用量校验与插入同处一个写事务
    db: Session = Depends(get_db_write),
    m: models.HouseMembership = Depends(require_house_role("editor")),
):
    # v1.13.11 第 3 项（T303）：网络重试不得重复建单——同 key 重放直接回首次响应
    idem = idempotency.normalize_key(idempotency_key)
    idem_ep = f"loans.create:{house_id}"
    if idem is not None:
        cached = idempotency.replay(db, m.user_id, idem_ep, idem, request_body=body.model_dump(mode="json"))
        if cached is not None:
            return cached
    item = _get_item_or_404(db, body.item_id, house_id)

    # v1.13.10 第 5 项（T422/G1 最小口径）：垃圾桶/回收站/pending 里的物品不可借出。
    # 只挡新建借出，不强制取消既有借单（避免静默销账）；物品恢复出特殊空间后可再借。
    _item_space = db.get(models.Space, item.space_id)
    if _item_space is not None and _item_space.type in models.Space.SPECIAL_TYPES:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="该物品已在特殊空间，无法借出",
        )

    # A6：serial 型逐件，强制 quantity=1
    quantity = body.quantity
    if quantity < 1:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="借出数量至少 1")
    if item.tracking_mode == "serial" and quantity != 1:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="逐件计数物品一次只能借出 1 件",
        )

    # 借用人：家庭成员 或 仅填名字（B9）
    borrower_user_id = body.borrower_user_id
    if borrower_user_id:
        mm = (
            db.query(models.HouseMembership)
            .filter(
                models.HouseMembership.house_id == house_id,
                models.HouseMembership.user_id == borrower_user_id,
            )
            .first()
        )
        if not mm:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST, detail="借用人不是家庭成员"
            )
        name = _borrower_display_name(db, borrower_user_id, house_id)
    elif body.borrower_name and body.borrower_name.strip():
        name = body.borrower_name.strip()[:100]
    else:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST, detail="借用人不能为空"
        )

    # A2：在库量校验（借出中不可重复借出）
    used = _unreturned(db, item.id)
    available = item.quantity - used
    if quantity > available:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"可用 {available} 件（在库 {item.quantity}，借出中 {used}），不能借出 {quantity} 件",
        )

    due_date = _validate_due_date(body.due_date)
    loan = models.ItemLoan(
        house_id=house_id,
        item_id=item.id,
        borrower_user_id=borrower_user_id,
        borrower_name_snapshot=name,
        quantity=quantity,
        returned_quantity=0,
        loaned_at=utc_now_naive(),
        due_date=due_date,
        loaned_by=m.user_id,
        status="active",
        note=body.note,
    )
    db.add(loan)
    db.flush()
    # serial 型一行一件；qty 型一行一批（A1：按 line_id 逐行还）
    line = models.LoanLine(
        loan_id=loan.id, item_id=item.id, quantity=quantity, returned_quantity=0, status="active"
    )
    db.add(line)
    db.add(
        models.LoanEvent(
            loan_id=loan.id,
            line_id=line.id,
            event_type="created",
            actor_user_id=m.user_id,
            quantity=quantity,
            note=body.note,
        )
    )
    # 站内通知：仅家庭成员（外部借用人无账号不写，B9）
    # v1.13.11 第 9 项（M-12）：只在「到期日 − 3 天 ≤ 今天」时写；无到期日不写提醒
    if borrower_user_id and due_date:
        add_loan_notification(
            db,
            borrower_user_id,
            "借用到期提醒",
            f"「{item.name}」×{quantity} 将于 {due_date} 到期",
            item_id=item.id,
            due_date=due_date,
        )
    db.flush()
    if idem is not None:
        idempotency.save(
            db, m.user_id, idem_ep, idem, 201,
            schemas.LoanOut.model_validate(_loan_dict(db, loan)).model_dump(mode="json"),
            request_body=body.model_dump(mode="json"),
        )
    db.commit()
    db.refresh(loan)
    activity.log_activity(
        house_id,
        m.user_id,
        "loan_create",
        "item",
        item.name,
        activity.summary_loan_create(db, m.user_id, item.name, name, quantity, house_id),
        target_id=loan.id,
    )
    return _loan_dict(db, loan)


# ---------- 列表 ----------

@router.get("/{house_id}/loans", response_model=list[schemas.LoanOut])
def list_loans(
    house_id: str,
    status_filter: str | None = Query(None, alias="status"),
    mine: bool = Query(False),
    overdue: bool = Query(False),
    tz_offset_minutes: int = Query(0, ge=-840, le=840),
    db: Session = Depends(get_db),
    m: models.HouseMembership = Depends(require_house_role("viewer")),
):
    """列表；可用量由服务端实时算（items.quantity − 未归还借出量）。

    overdue：due_date 早于客户端本地日期（A4，次日起逾期）。
    """
    q = db.query(models.ItemLoan).filter(models.ItemLoan.house_id == house_id)
    if status_filter:
        q = q.filter(models.ItemLoan.status == status_filter)
    if mine:
        q = q.filter(models.ItemLoan.borrower_user_id == m.user_id)
    if overdue:
        q = q.filter(
            models.ItemLoan.status == "active",
            models.ItemLoan.due_date.isnot(None),
            models.ItemLoan.due_date < _local_today(tz_offset_minutes),
        )
    loans = q.order_by(models.ItemLoan.loaned_at.desc()).all()
    item_by_id = (
        {
            it.id: it
            for it in db.query(models.Item)
            .filter(models.Item.id.in_({l.item_id for l in loans}))
            .all()
        }
        if loans
        else {}
    )
    return [_loan_dict(db, l, item_by_id) for l in loans]


# ---------- 详情 ----------

@router.get("/{house_id}/loans/{loan_id}", response_model=schemas.LoanDetailOut)
def get_loan(
    loan_id: str,
    house_id: str,
    db: Session = Depends(get_db),
    m: models.HouseMembership = Depends(require_house_role("viewer")),
):
    loan = _get_loan_or_404(db, loan_id, house_id)
    lines = (
        db.query(models.LoanLine)
        .filter(models.LoanLine.loan_id == loan.id)
        .order_by(models.LoanLine.id.asc())
        .all()
    )
    events = (
        db.query(models.LoanEvent)
        .filter(models.LoanEvent.loan_id == loan.id)
        .order_by(models.LoanEvent.created_at.asc(), models.LoanEvent.id.asc())
        .all()
    )
    return {"loan": _loan_dict(db, loan), "lines": lines, "events": events}


# ---------- 逐行归还（v7 C8 按结果拆行） ----------

@router.post("/{house_id}/loans/{loan_id}/return", response_model=schemas.LoanDetailOut)
def return_loan_line(
    loan_id: str,
    house_id: str,
    body: schemas.LoanReturnIn,
    idempotency_key: str | None = Header(
        None, alias="Idempotency-Key", description="可选幂等键（≤64 位可见 ASCII），重放返回首次结果"
    ),
    # v1.11.7 D1=B：写事务——剩余量校验与结清/拆行同处一个写事务，防重复结算
    db: Session = Depends(get_db_write),
    m: models.HouseMembership = Depends(require_house_role("editor")),
):
    """按 line_id 逐行还（A1）；qty 型混合结果按 result 拆行（C8）。

    - 本次量 == 该行剩余 → 整行结清（status 直接改）
    - 本次量 < 该行剩余 → 拆出「结清行」（一种结果），原行扣减后保持 active
    全部行结清 → 主单 status=returned。

    v1.13.11 第 3 项（T303）：可选 `Idempotency-Key`——重放不二次扣库存/不翻倍拆行。
    """
    idem = idempotency.normalize_key(idempotency_key)
    idem_ep = f"loans.return:{loan_id}"
    if idem is not None:
        cached = idempotency.replay(db, m.user_id, idem_ep, idem, request_body=body.model_dump(mode="json"))
        if cached is not None:
            return cached
    loan = _get_loan_or_404(db, loan_id, house_id)
    if loan.status != "active":
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="借单已结清或已取消")
    if body.result not in _RESULTS:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="result 只能是 returned / damaged / lost",
        )
    if body.quantity < 1:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="归还数量至少 1")

    line = db.get(models.LoanLine, body.line_id)
    if not line or line.loan_id != loan.id:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="借出明细行不存在")
    remaining = line.quantity - line.returned_quantity
    if remaining < 1:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="该行已结清")
    if body.quantity > remaining:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"该行剩余 {remaining} 件，不能还 {body.quantity} 件",
        )

    now = utc_now_naive()
    if body.quantity == remaining:
        # 整行结清：不改结构，单行承载单结果
        line.status = body.result
        line.returned_quantity = line.quantity
        line.returned_at = now
        line.returned_by = m.user_id
        if body.note:
            line.note = body.note
        settled = line
    else:
        # C8 拆行：新增「结清行」（承载本次结果），原行扣减保持 active
        settled = models.LoanLine(
            loan_id=loan.id,
            item_id=line.item_id,
            quantity=body.quantity,
            returned_quantity=body.quantity,
            status=body.result,
            returned_at=now,
            returned_by=m.user_id,
            note=body.note,
        )
        db.add(settled)
        db.flush()
        line.quantity -= body.quantity
        line.status = "active"

    event_type = "lost" if body.result == "lost" else "returned"
    event_note = body.note
    if body.result == "damaged":
        event_note = "损坏归还" + (f"；{body.note}" if body.note else "")
    db.add(
        models.LoanEvent(
            loan_id=loan.id,
            line_id=settled.id,
            event_type=event_type,
            actor_user_id=m.user_id,
            quantity=body.quantity,
            note=event_note,
        )
    )

    # v1.13.8 第 8 项（H-6）：lost 归还同事务核销对应物品库存，避免「已丢失可再借」
    # v1.13.9 第 3 项：damaged 同口径核销（source=damaged_writeoff），损坏件库存不扣
    # 会导致全量再借；returned 行为不变
    if body.result in ("lost", "damaged"):
        item = db.get(models.Item, loan.item_id)
        if item is not None:
            before = item.quantity
            after = max(0, before - body.quantity)
            delta = after - before
            item.quantity = after
            if delta != 0:
                db.add(
                    models.QuantityLog(
                        item_id=item.id,
                        house_id=house_id,
                        delta=delta,
                        before=before,
                        after=after,
                        source="lost_writeoff" if body.result == "lost" else "damaged_writeoff",
                        # v12 M2：流水归属实际操作者（历史行为 NULL 兼容）
                        actor_id=m.user_id,
                    )
                )

    # 主单汇总 + 全结清判定
    lines = (
        db.query(models.LoanLine).filter(models.LoanLine.loan_id == loan.id).all()
    )
    loan.returned_quantity = sum(l.returned_quantity for l in lines)
    all_settled = all(l.quantity - l.returned_quantity < 1 for l in lines)
    if all_settled:
        loan.status = "returned"
        loan.returned_at = now
        _clear_loan_notifications(db, loan)
    db.flush()
    if idem is not None:
        idempotency.save(
            db, m.user_id, idem_ep, idem, 200,
            schemas.LoanDetailOut.model_validate(_loan_detail(db, loan)).model_dump(mode="json"),
            request_body=body.model_dump(mode="json"),
        )
    db.commit()
    db.refresh(loan)

    item = db.get(models.Item, loan.item_id)
    item_name = item.name if item else loan.borrower_name_snapshot
    activity.log_activity(
        house_id,
        m.user_id,
        "loan_return",
        "item",
        item_name,
        activity.summary_loan_return(
            db, m.user_id, item_name, body.quantity, body.result, house_id
        ),
        target_id=loan.id,
    )
    return _loan_detail(db, loan)


# ---------- 延期 / 取消 ----------

@router.post("/{house_id}/loans/{loan_id}/extend", response_model=schemas.LoanOut)
def extend_loan(
    loan_id: str,
    house_id: str,
    body: schemas.LoanExtendIn,
    idempotency_key: str | None = Header(
        None, alias="Idempotency-Key", description="可选幂等键（≤64 位可见 ASCII），重放返回首次结果"
    ),
    # v1.11.7 D1=B：写事务——status 判定与改期同处一个写事务
    db: Session = Depends(get_db_write),
    m: models.HouseMembership = Depends(require_house_role("editor")),
):
    # v1.13.11 第 3 项（T303）：重放不改到期日、不再追加事件
    idem = idempotency.normalize_key(idempotency_key)
    idem_ep = f"loans.extend:{loan_id}"
    if idem is not None:
        cached = idempotency.replay(db, m.user_id, idem_ep, idem, request_body=body.model_dump(mode="json"))
        if cached is not None:
            return cached
    loan = _get_loan_or_404(db, loan_id, house_id)
    if loan.status != "active":
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="借单已结清或已取消")
    due_date = _validate_due_date(body.due_date)
    # v1.13.15 G1：内部直调或未来 schema 放宽时 due_date 可能为 None，禁止直接比较抛 TypeError。
    # HTTP 正常入口 LoanExtendIn.due_date: str 必填，null 在 schema 层已 422。
    if due_date is None:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="延期日期不能为空")
    today = _local_today(body.tz_offset_minutes)  # v1.11.8 B1：按客户端本地时区算「今天」下限（旧客户端缺省 0 = UTC，行为不变）
    if due_date < today:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="延期日期不能早于今天")
    loan.due_date = due_date
    if body.note:
        loan.note = ((loan.note + "；") if loan.note else "") + body.note
    db.add(
        models.LoanEvent(
            loan_id=loan.id, event_type="extended", actor_user_id=m.user_id,
            quantity=0, note=body.note,
        )
    )
    # v1.13.7（第四轮 §五 2）：延期同步站内 loan_due 提醒到新到期日。
    # 与其它 active 借单并存时仅新增一条、不清理旧提醒（AppNotification 无 loan_id 列）。
    item = db.get(models.Item, loan.item_id)
    if loan.borrower_user_id:
        other_active = (
            db.query(models.ItemLoan.id)
            .filter(
                models.ItemLoan.item_id == loan.item_id,
                models.ItemLoan.borrower_user_id == loan.borrower_user_id,
                models.ItemLoan.status == "active",
                models.ItemLoan.id != loan.id,
            )
            .first()
        )
        if not other_active:
            db.query(models.AppNotification).filter(
                models.AppNotification.owner_id == loan.borrower_user_id,
                models.AppNotification.type == "loan_due",
                models.AppNotification.item_id == loan.item_id,
                models.AppNotification.is_read.is_(False),
            ).update({models.AppNotification.is_read: True})
        # v1.13.11 第 9 项（M-12）：延期到很远时也不再即时提醒，统一走 3 天窗口
        add_loan_notification(
            db,
            loan.borrower_user_id,
            "借用到期提醒",
            f"「{item.name if item else '借出物品'}」×{loan.quantity} 将于 {due_date} 到期",
            item_id=loan.item_id,
            due_date=due_date,
            today=today,
        )
    db.flush()
    if idem is not None:
        idempotency.save(
            db, m.user_id, idem_ep, idem, 200,
            schemas.LoanOut.model_validate(_loan_dict(db, loan)).model_dump(mode="json"),
            request_body=body.model_dump(mode="json"),
        )
    db.commit()
    db.refresh(loan)
    activity.log_activity(
        house_id, m.user_id, "loan_extend", "item", item.name if item else "借出物品",
        f"{_borrower_display_name(db, m.user_id, house_id)} 把借用到期延到 {due_date}",
        target_id=loan.id,
    )
    return _loan_dict(db, loan)


@router.post("/{house_id}/loans/{loan_id}/cancel", response_model=schemas.LoanOut)
def cancel_loan(
    loan_id: str,
    house_id: str,
    body: schemas.LoanCancelIn | None = None,
    # v1.11.7 D1=B：写事务——status 判定与取消同处一个写事务，防与归还并发错乱
    db: Session = Depends(get_db_write),
    m: models.HouseMembership = Depends(require_house_role("editor")),
):
    """未归还前取消：主单 cancelled，明细行保留（不追还，不改行状态）。"""
    loan = _get_loan_or_404(db, loan_id, house_id)
    if loan.status != "active":
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="借单已结清或已取消")
    unreturned = loan.quantity - loan.returned_quantity
    reason = (body.note if body and body.note else "借出已取消")[:200]
    loan.status = "cancelled"
    loan.returned_at = utc_now_naive()
    loan.note = ((loan.note + "；") if loan.note else "") + reason
    db.add(
        models.LoanEvent(
            loan_id=loan.id, event_type="cancelled", actor_user_id=m.user_id,
            quantity=unreturned, note=f"取消：{unreturned} 件未归还",
        )
    )
    _clear_loan_notifications(db, loan)
    db.commit()
    db.refresh(loan)
    item = db.get(models.Item, loan.item_id)
    activity.log_activity(
        house_id, m.user_id, "loan_cancel", "item",
        item.name if item else "借出物品",
        activity.summary_loan_cancel(
            db, m.user_id, item.name if item else "借出物品", loan.borrower_name_snapshot, house_id
        ),
        target_id=loan.id,
    )
    return _loan_dict(db, loan)


def _loan_detail(db: Session, loan: models.ItemLoan) -> dict:
    lines = (
        db.query(models.LoanLine)
        .filter(models.LoanLine.loan_id == loan.id)
        .order_by(models.LoanLine.id.asc())
        .all()
    )
    events = (
        db.query(models.LoanEvent)
        .filter(models.LoanEvent.loan_id == loan.id)
        .order_by(models.LoanEvent.created_at.asc(), models.LoanEvent.id.asc())
        .all()
    )
    return {"loan": _loan_dict(db, loan), "lines": lines, "events": events}
