# -*- coding: utf-8 -*-
"""A 轻盘点路由（v8）：任务 + 分派快照 + 三态确认 + 差异报告。

权限矩阵（§3.3 / v7 C6，house_id 入路径统一走 require_house_role）：
- 建任务 / 关闭 / 勾选：editor+（viewer 全只读 403）
- check 追加裁决：非 owner 只能勾自己分派（防误改别人的结果）；owner 可代勾
- 查看（列表/详情/diff/mine/快照）：viewer 可读

快照口径（§2.1）：expected_item_ids 在创建分派时冻结；物品增删改移不污染本次进度。
三态（§3.2.1）：present / missing / skipped；upsert 按 (assignment_id, item_id) 覆盖。
v7 C7：回收站是移动空间不是软删——快照物品移回收站视为缺失；物理删除标失效行。
v7 C9：借出中物品计入 skipped_count 不占 found_count，标记 on_loan + 借用人名。
"""
import json

from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy.orm import Session
from sqlalchemy.exc import IntegrityError

from .. import models, schemas
from ..deps import get_db, get_db_write, require_house_role
from ..services import activity
from ..timeutil import utc_now_naive

router = APIRouter(prefix="/api/houses", tags=["inventory"])

_RESULTS = ("present", "missing", "skipped")


# ---------- helpers ----------

def _get_session_or_404(db: Session, session_id: str) -> models.InventorySession:
    s = db.get(models.InventorySession, session_id)
    if not s:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="盘点任务不存在")
    return s


def _get_assignment_or_404(db: Session, assignment_id: str) -> models.InventoryAssignment:
    a = db.get(models.InventoryAssignment, assignment_id)
    if not a:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="分派不存在")
    return a


def _snapshot_ids(assignment: models.InventoryAssignment) -> list[str]:
    try:
        return json.loads(assignment.expected_item_ids or "[]")
    except (TypeError, ValueError):
        return []


def _active_loan_borrower(db: Session, item_id: str) -> tuple[bool, str | None]:
    """该物品是否有活跃（未结清）借用；有则返回 (True, 借用人名快照)。"""
    loans = (
        db.query(models.ItemLoan)
        .filter(models.ItemLoan.item_id == item_id, models.ItemLoan.status == "active")
        .all()
    )
    for loan in loans:
        if loan.quantity - loan.returned_quantity > 0:
            return True, loan.borrower_name_snapshot
    return False, None


def _recount(db: Session, assignment: models.InventoryAssignment) -> None:
    """按快照口径重算 found/missing/skipped + done 判定。

    - total = 快照数（含已删项，v7 C7 仍占分母）
    - 已检查数 == total → status=done（首次完成时写 completed_at）
    """
    db.flush()  # 让调用方刚 add/改过的 check 对本次查询可见
    checks = (
        db.query(models.InventoryCheck)
        .filter(models.InventoryCheck.assignment_id == assignment.id)
        .all()
    )
    found = missing = skipped = 0
    for c in checks:
        if c.result == "present":
            found += 1
        elif c.result == "missing":
            missing += 1
        elif c.result == "skipped":
            skipped += 1
    assignment.found_count = found
    assignment.missing_count = missing
    assignment.skipped_count = skipped
    if assignment.total_count > 0 and len(checks) >= assignment.total_count:
        assignment.status = "done"
        assignment.completed_at = utc_now_naive()
    else:
        assignment.status = "pending"
        assignment.completed_at = None


# ---------- 建任务 + 批量分派 ----------

@router.post(
    "/{house_id}/inventory/sessions",
    response_model=schemas.InventorySessionOut,
    status_code=status.HTTP_201_CREATED,
)
def create_session(
    house_id: str,
    body: schemas.InventorySessionIn,
    db: Session = Depends(get_db),
    m: models.HouseMembership = Depends(require_house_role("editor")),
):
    """建任务 + 批量分派。"自领"= 把自己 id 放进 assignee_user_ids（§2.2 B11）。"""
    space = db.get(models.Space, body.space_id)
    if not space or space.house_id != house_id:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="空间不存在")

    assignees = sorted(set(body.assignee_user_ids))
    if not assignees:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="至少指派一个成员")
    members = {
        r.user_id: r
        for r in db.query(models.HouseMembership)
        .filter(models.HouseMembership.house_id == house_id)
        .all()
    }
    for uid in assignees:
        if uid not in members:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="指派对象不是家庭成员")

    # 快照：该空间当前全部物品（空间删除/物品移出后不回填快照）
    items = (
        db.query(models.Item)
        .filter(models.Item.house_id == house_id, models.Item.space_id == space.id)
        .all()
    )
    expected = json.dumps([i.id for i in items], ensure_ascii=False)

    session = models.InventorySession(
        house_id=house_id,
        space_id=space.id,
        title=body.title,
        status="active",
        due_date=body.due_date,
        created_by=m.user_id,
        note=body.note,
    )
    db.add(session)
    db.flush()
    for uid in assignees:
        db.add(
            models.InventoryAssignment(
                session_id=session.id,
                house_id=house_id,
                assignee_user_id=uid,
                space_id=space.id,
                expected_item_ids=expected,
                total_count=len(items),
            )
        )
    db.commit()
    db.refresh(session)
    activity.log_activity(
        house_id,
        m.user_id,
        "inventory_create",
        "space",
        space.name,
        activity.summary_inventory_create(db, m.user_id, session.title, len(assignees), house_id),
        target_id=session.id,
    )
    return session


# ---------- 任务列表 / 详情 / 关闭 ----------

@router.get("/{house_id}/inventory/sessions", response_model=list[schemas.InventorySessionListItem])
def list_sessions(
    house_id: str,
    status_filter: str | None = Query(None, alias="status"),
    db: Session = Depends(get_db),
    m: models.HouseMembership = Depends(require_house_role("viewer")),
):
    q = db.query(models.InventorySession).filter(models.InventorySession.house_id == house_id)
    if status_filter:
        q = q.filter(models.InventorySession.status == status_filter)
    sessions = q.order_by(models.InventorySession.created_at.desc()).all()
    out = []
    for s in sessions:
        assignments = (
            db.query(models.InventoryAssignment)
            .filter(models.InventoryAssignment.session_id == s.id)
            .all()
        )
        # 进度按「快照 item 去重」统计：一个 session 一个空间、多人分到同一批物品，
        # 跨分派求和会重复计数。任一 present 优先，其次 missing，再其次 skipped。
        all_ids: set[str] = set()
        result_by_item: dict[str, str] = {}
        for a in assignments:
            all_ids.update(_snapshot_ids(a))
            for c in db.query(models.InventoryCheck).filter(
                models.InventoryCheck.assignment_id == a.id
            ).all():
                cur = result_by_item.get(c.item_id)
                if cur != "present":
                    result_by_item[c.item_id] = c.result
        found = sum(1 for v in result_by_item.values() if v == "present")
        missing = sum(1 for v in result_by_item.values() if v == "missing")
        skipped = sum(1 for v in result_by_item.values() if v == "skipped")
        out.append(
            {
                **schemas.InventorySessionOut.model_validate(s).model_dump(),
                "progress": {
                    "total": len(all_ids),
                    "found": found,
                    "missing": missing,
                    "skipped": skipped,
                    "done": sum(1 for a in assignments if a.status == "done"),
                    "assignees": len(assignments),
                },
            }
        )
    return out


@router.get("/{house_id}/inventory/sessions/{session_id}", response_model=schemas.InventorySessionOut)
def get_session(
    session_id: str,
    house_id: str,
    db: Session = Depends(get_db),
    m: models.HouseMembership = Depends(require_house_role("viewer")),
):
    s = _get_session_or_404(db, session_id)
    if s.house_id != house_id:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="盘点任务不存在")
    return s


@router.post("/{house_id}/inventory/sessions/{session_id}/close", response_model=schemas.InventorySessionOut)
def close_session(
    session_id: str,
    house_id: str,
    db: Session = Depends(get_db),
    m: models.HouseMembership = Depends(require_house_role("editor")),
):
    s = _get_session_or_404(db, session_id)
    if s.house_id != house_id:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="盘点任务不存在")
    if s.status != "active":
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="任务已关闭")
    s.status = "closed"
    s.closed_by = m.user_id
    s.closed_at = utc_now_naive()
    db.commit()
    db.refresh(s)
    activity.log_activity(
        house_id,
        m.user_id,
        "inventory_close",
        "inventory",
        s.title,
        activity.summary_inventory_close(db, m.user_id, s.title, house_id),
        target_id=s.id,
    )
    return s


# ---------- 差异报告（含与上次快照对比，§2.2 B8） ----------

@router.get("/{house_id}/inventory/sessions/{session_id}/diff", response_model=schemas.InventorySessionDiffOut)
def session_diff(
    session_id: str,
    house_id: str,
    db: Session = Depends(get_db),
    m: models.HouseMembership = Depends(require_house_role("viewer")),
):
    """差异报告 + 与上次对比。

    "上次" = 同家庭同空间最近一个 status=closed 的 session（v7 C2，靠 sessions.space_id）；
    没有则 first_inventory=True，客户端显示「首次盘点」。
    """
    s = _get_session_or_404(db, session_id)
    if s.house_id != house_id:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="盘点任务不存在")

    prev = (
        db.query(models.InventorySession)
        .filter(
            models.InventorySession.house_id == house_id,
            models.InventorySession.space_id == s.space_id,
            models.InventorySession.status == "closed",
            models.InventorySession.id != s.id,
        )
        .order_by(models.InventorySession.closed_at.desc(), models.InventorySession.id.desc())
        .first()
    )

    # 上次结果索引：item_id -> {result, closed_at}
    prev_index: dict[str, dict] = {}
    if prev:
        prev_assign_ids = [
            a.id
            for a in db.query(models.InventoryAssignment)
            .filter(models.InventoryAssignment.session_id == prev.id)
            .all()
        ]
        for c in db.query(models.InventoryCheck).filter(
            models.InventoryCheck.assignment_id.in_(prev_assign_ids)
        ).all():
            prev_index[c.item_id] = {"result": c.result, "closed_at": prev.closed_at}

    # 本次结果：取同 item 多个分派中最后一个（按 checked_at）
    assignments = (
        db.query(models.InventoryAssignment)
        .filter(models.InventoryAssignment.session_id == s.id)
        .all()
    )
    assign_ids = [a.id for a in assignments]
    checks = (
        db.query(models.InventoryCheck)
        .filter(models.InventoryCheck.assignment_id.in_(assign_ids))
        .order_by(models.InventoryCheck.checked_at.asc(), models.InventoryCheck.id.asc())
        .all()
        if assign_ids
        else []
    )
    current: dict[str, models.InventoryCheck] = {}
    for c in checks:
        current[c.item_id] = c

    # 并集：本次所有分派快照 ∪ 上次快照（新增/消失都要能看见）
    all_ids: list[str] = []
    seen: set[str] = set()
    for a in assignments:
        for iid in _snapshot_ids(a):
            if iid not in seen:
                seen.add(iid)
                all_ids.append(iid)
    if prev:
        for iid in prev_index:
            if iid not in seen:
                seen.add(iid)
                all_ids.append(iid)

    found = missing = skipped = 0
    rows = []
    for iid in all_ids:
        chk = current.get(iid)
        if chk is not None:
            found += chk.result == "present"
            missing += chk.result == "missing"
            skipped += chk.result == "skipped"
        item = db.get(models.Item, iid)
        on_loan, borrower = (False, None)
        if item is not None:
            on_loan, borrower = _active_loan_borrower(db, iid)
        p = prev_index.get(iid)
        rows.append(
            {
                "item_id": iid,
                "name": item.name if item else "原物品已删除",
                "deleted": item is None,
                "result": chk.result if chk else None,
                "on_loan": on_loan,
                "borrower_name": borrower,
                "last_seen": p,
            }
        )

    return {
        "session": s,
        "first_inventory": prev is None,
        "previous_session": (
            {"id": prev.id, "title": prev.title, "closed_at": prev.closed_at} if prev else None
        ),
        "rows": rows,
        "summary": {"found": found, "missing": missing, "skipped": skipped, "total": len(all_ids)},
    }


# ---------- 我的分派（C3：扫空间码定位激活分派） ----------

@router.get("/{house_id}/inventory/assignments/mine", response_model=list[schemas.InventoryAssignmentOut])
def my_assignments(
    house_id: str,
    db: Session = Depends(get_db),
    m: models.HouseMembership = Depends(require_house_role("viewer")),
):
    """我收到的分派（含已完成，客户端按 status/space_id 筛）。

    v7 C3：客户端扫 space 码后拿 space_id 筛「我的 + active + 空间匹配」；
    唯一则用之，多个提示选择，没有则提示「该空间无你的进行中分派」。
    """
    return (
        db.query(models.InventoryAssignment)
        .filter(
            models.InventoryAssignment.house_id == house_id,
            models.InventoryAssignment.assignee_user_id == m.user_id,
        )
        .order_by(models.InventoryAssignment.started_at.asc(), models.InventoryAssignment.id.desc())
        .all()
    )


@router.get("/{house_id}/inventory/assignments/{assignment_id}", response_model=schemas.InventoryAssignmentDetailOut)
def assignment_detail(
    assignment_id: str,
    house_id: str,
    db: Session = Depends(get_db),
    m: models.HouseMembership = Depends(require_house_role("viewer")),
):
    """快照物品清单 + 已检查结果（§3.2.1 路径③ 清单勾选的主数据）。"""
    a = _get_assignment_or_404(db, assignment_id)
    if a.house_id != house_id:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="分派不存在")
    checks = {
        c.item_id: c
        for c in db.query(models.InventoryCheck)
        .filter(models.InventoryCheck.assignment_id == a.id)
        .all()
    }
    items = []
    for iid in _snapshot_ids(a):
        item = db.get(models.Item, iid)
        on_loan, borrower = (False, None)
        if item is not None:
            on_loan, borrower = _active_loan_borrower(db, iid)
        chk = checks.get(iid)
        items.append(
            {
                "item_id": iid,
                "name": item.name if item else "原物品已删除",
                "quantity": item.quantity if item else 0,
                "unit": item.unit if item else "",
                "result": chk.result if chk else None,
                "on_loan": on_loan,
                "borrower_name": borrower if on_loan else None,
                "deleted": item is None,  # v7 C7：物理删除标失效行，仍占分母
                "checked_note": chk.note if chk else None,
            }
        )
    return {"assignment": a, "items": items}


# ---------- 三态确认（upsert） ----------

@router.post("/{house_id}/inventory/assignments/{assignment_id}/check", response_model=schemas.InventoryCheckOut)
def check_item(
    assignment_id: str,
    house_id: str,
    body: schemas.InventoryCheckIn,
    db: Session = Depends(get_db_write),
    m: models.HouseMembership = Depends(require_house_role("editor")),
):
    """按 (assignment_id, item_id) upsert；重复确认以最后一次为准。

    裁决顺序：editor+（viewer 只读）→ 分派归属（非 owner 只能勾自己）→ 任务未关闭 → 在快照内。
    """
    if body.result not in _RESULTS:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="result 只能是 present / missing / skipped",
        )
    a = _get_assignment_or_404(db, assignment_id)
    if a.house_id != house_id:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="分派不存在")
    session = _get_session_or_404(db, a.session_id)
    if session.status != "active":
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="任务已关闭，不能继续确认")

    if m.role != "owner" and a.assignee_user_id != m.user_id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="不能修改别人的盘点结果")

    ids = _snapshot_ids(a)
    if body.item_id not in ids:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST, detail="这件不在本次任务范围内"
        )

    chk = (
        db.query(models.InventoryCheck)
        .filter(
            models.InventoryCheck.assignment_id == a.id,
            models.InventoryCheck.item_id == body.item_id,
        )
        .first()
    )
    now = utc_now_naive()
    if chk:
        chk.result = body.result
        chk.checked_by = m.user_id
        chk.checked_at = now
        chk.note = body.note
    else:
        chk = models.InventoryCheck(
            assignment_id=a.id,
            session_id=a.session_id,
            item_id=body.item_id,
            result=body.result,
            checked_by=m.user_id,
            checked_at=now,
            note=body.note,
        )
        db.add(chk)
    if not a.started_at:
        a.started_at = now
    _recount(db, a)
    try:
        db.commit()
    except IntegrityError:
        # v1.11.8 B3 幂等兜底：并发双插撞唯一索引 uq_inv_check（写锁已把这类竞态
        # 降到极端罕见，此处仍兜底）——回滚后重读最新行覆盖，保持「以最后一次为准」，
        # 不把 IntegrityError 直抛成 500。
        db.rollback()
        a = _get_assignment_or_404(db, assignment_id)
        latest = (
            db.query(models.InventoryCheck)
            .filter(
                models.InventoryCheck.assignment_id == a.id,
                models.InventoryCheck.item_id == body.item_id,
            )
            .first()
        )
        if latest is None:
            raise  # 冲突来自其它约束，按原样抛出
        latest.result = body.result
        latest.checked_by = m.user_id
        latest.checked_at = now
        latest.note = body.note
        _recount(db, a)
        db.commit()
        db.refresh(latest)
        return latest
    db.refresh(chk)
    return chk
