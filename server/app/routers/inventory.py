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
from ..deps import RESOURCE_NOT_FOUND_DETAIL, get_db, get_db_write, require_house_role
from ..services import activity
from ..services.space_tree import descendant_ids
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


def _checked_by_names(db: Session, checks, house_id: str) -> dict[str, str]:
    """v1.13.13 第 8 项：盘点详情/差异行展示核验人显示名（口径同 activity._display_name）。"""
    return activity.display_names(db, [c.checked_by for c in checks], house_id)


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


def _effective_checks(db: Session, assign_ids: list[str]) -> dict[str, models.InventoryCheck]:
    """v1.13.7：一次批量查询，按 item_id 取「最后一次确认生效」的那条 check。

    排序 checked_at DESC, id DESC，首个命中即保留——list_sessions 与 session_diff 统一口径。
    """
    if not assign_ids:
        return {}
    rows = (
        db.query(models.InventoryCheck)
        .filter(models.InventoryCheck.assignment_id.in_(assign_ids))
        .order_by(
            models.InventoryCheck.checked_at.desc(),
            models.InventoryCheck.id.desc(),
        )
        .all()
    )
    out: dict[str, models.InventoryCheck] = {}
    for c in rows:
        if c.item_id not in out:
            out[c.item_id] = c
    return out


def _active_borrower_by_item(db: Session, item_ids: set[str]) -> dict[str, str | None]:
    """v1.13.7：一次批量查询，item_id -> 借用人名快照（有未归还 active 借单时）。"""
    if not item_ids:
        return {}
    loans = (
        db.query(models.ItemLoan)
        .filter(
            models.ItemLoan.item_id.in_(item_ids),
            models.ItemLoan.status == "active",
        )
        .all()
    )
    out: dict[str, str | None] = {}
    for loan in loans:
        if loan.quantity - loan.returned_quantity > 0 and loan.item_id not in out:
            out[loan.item_id] = loan.borrower_name_snapshot
    return out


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
        # v1.13.13 第 8 项：completed_at 只在「非 done → done」首次转档时写一次，
        # 重勾/改判不再刷新（旧实现每次勾选都覆盖完成时间，无法追溯首次盘完的时刻）
        if assignment.status != "done":
            assignment.status = "done"
            if assignment.completed_at is None:
                assignment.completed_at = utc_now_naive()
    else:
        assignment.status = "pending"


# ---------- 建任务 + 批量分派 ----------

@router.post(
    "/{house_id}/inventory/sessions",
    response_model=schemas.InventorySessionOut,
    status_code=status.HTTP_201_CREATED,
)
def create_session(
    house_id: str,
    body: schemas.InventorySessionIn,
    db: Session = Depends(get_db_write),
    m: models.HouseMembership = Depends(require_house_role("editor")),
):
    """建任务 + 批量分派。"自领"= 把自己 id 放进 assignee_user_ids（§2.2 B11）。"""
    space = db.get(models.Space, body.space_id)
    if not space or space.house_id != house_id:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=RESOURCE_NOT_FOUND_DETAIL)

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
        # v1.13.13 第 8 项：viewer 只读，分派过去永远 pending —— 建任务时直接拒绝
        if members[uid].role == "viewer":
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="只读成员不可承接盘点分派",
            )

    # 快照：该空间及其全部子空间的当前物品（v1.13.13 第 8 项：旧实现只取当前一层，
    # 子空间里的东西不算；空间删除/物品移出后不回填快照）
    subtree = descendant_ids(db, space.id, house_id)
    items = (
        db.query(models.Item)
        .filter(models.Item.house_id == house_id, models.Item.space_id.in_(subtree))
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
    if not sessions:
        return []
    # v1.13.7：批量取全部分派与 check（2 条查询），消除按 session 的嵌套查询
    session_ids = [x.id for x in sessions]
    all_assignments = (
        db.query(models.InventoryAssignment)
        .filter(models.InventoryAssignment.session_id.in_(session_ids))
        .all()
    )
    assign_by_session: dict[str, list[models.InventoryAssignment]] = {}
    for a in all_assignments:
        assign_by_session.setdefault(a.session_id, []).append(a)
    all_assign_ids = [a.id for a in all_assignments]
    # 全部 check 一次查询，再按 session 分组算「最后一次确认生效」（不让跨 session 的同物品互相覆盖）
    all_checks = (
        db.query(models.InventoryCheck)
        .filter(models.InventoryCheck.assignment_id.in_(all_assign_ids))
        .order_by(
            models.InventoryCheck.checked_at.desc(),
            models.InventoryCheck.id.desc(),
        )
        .all()
    )
    # v1.13.7：按 session 归组（同一物品被多个成员各自确认时，取全 session 里时间最新的那条，
    # 与 session_diff 的 _effective_checks 同口径——不能依赖 assignment 的遍历先后）
    checks_by_session: dict[str, list[models.InventoryCheck]] = {}
    for c in all_checks:
        checks_by_session.setdefault(c.session_id, []).append(c)
    out = []
    for sess in sessions:
        assignments = assign_by_session.get(sess.id, [])
        all_ids: set[str] = set()
        for a in assignments:
            all_ids.update(_snapshot_ids(a))
        # 已按 checked_at DESC, id DESC 排序，首个命中即该物品最后一次确认
        result_by_item: dict[str, str] = {}
        for c in checks_by_session.get(sess.id, []):
            if c.item_id not in result_by_item:
                result_by_item[c.item_id] = c.result
        found = sum(1 for i in all_ids if result_by_item.get(i) == "present")
        missing = sum(1 for i in all_ids if result_by_item.get(i) == "missing")
        skipped = sum(1 for i in all_ids if result_by_item.get(i) == "skipped")
        out.append(
            {
                **schemas.InventorySessionOut.model_validate(sess).model_dump(),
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
    force: bool = Query(False),
    db: Session = Depends(get_db_write),
    m: models.HouseMembership = Depends(require_house_role("editor")),
):
    s = _get_session_or_404(db, session_id)
    if s.house_id != house_id:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="盘点任务不存在")
    if s.status != "active":
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="任务已关闭")
    # v1.13.13 第 8 项：还有没盘完的分派 → 409 拦下；确需强关须显式 force=true 并留动态
    pending = (
        db.query(models.InventoryAssignment)
        .filter(
            models.InventoryAssignment.session_id == s.id,
            models.InventoryAssignment.status != "done",
        )
        .count()
    )
    if pending and not force:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"仍有未完成的盘点分派（{pending} 个）",
        )
    # v1.13.7：写事务 + 条件更新 rowcount 校验——关闭与另一管理员关闭竞争时只有一方成功
    now = utc_now_naive()
    updated = (
        db.query(models.InventorySession)
        .filter(
            models.InventorySession.id == s.id,
            models.InventorySession.status == "active",
        )
        .update(
            {
                models.InventorySession.status: "closed",
                models.InventorySession.closed_by: m.user_id,
                models.InventorySession.closed_at: now,
            },
            synchronize_session=False,
        )
    )
    if updated != 1:
        db.rollback()
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="任务已关闭")
    db.commit()
    db.expire_all()
    s = _get_session_or_404(db, session_id)
    summary = activity.summary_inventory_close(db, m.user_id, s.title, house_id)
    if pending:
        summary += f"（强制关闭，{pending} 个分派未完成）"
    activity.log_activity(
        house_id,
        m.user_id,
        "inventory_close",
        "inventory",
        s.title,
        summary,
        target_id=s.id,
        meta={"force": bool(force), "pending_assignments": pending},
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

    # 本次结果：统一走 _effective_checks（最后一次确认生效）
    assignments = (
        db.query(models.InventoryAssignment)
        .filter(models.InventoryAssignment.session_id == s.id)
        .all()
    )
    assign_ids = [a.id for a in assignments]
    current: dict[str, models.InventoryCheck] = _effective_checks(db, assign_ids)
    actor_names = _checked_by_names(db, list(current.values()), house_id)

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

    # v1.13.7：批量取物品与活跃借单，替代逐件 db.get / _active_loan_borrower（I-03）
    # v1.14.0 S7：盘点物品严格限定本家庭，历史跨户脏数据不得串入差异报告
    item_by_id = {
        it.id: it
        for it in db.query(models.Item)
        .filter(models.Item.id.in_(all_ids), models.Item.house_id == house_id)
        .all()
    } if all_ids else {}
    borrowers = _active_borrower_by_item(db, set(all_ids))
    found = missing = skipped = 0
    rows = []
    for iid in all_ids:
        chk = current.get(iid)
        if chk is not None:
            found += chk.result == "present"
            missing += chk.result == "missing"
            skipped += chk.result == "skipped"
        item = item_by_id.get(iid)
        on_loan = iid in borrowers
        borrower = borrowers.get(iid)
        p = prev_index.get(iid)
        rows.append(
            {
                "item_id": iid,
                "name": item.name if item else "原物品已删除",
                "deleted": item is None,
                "result": chk.result if chk else None,
                "on_loan": on_loan,
                "borrower_name": borrower if on_loan else None,
                "checked_by": chk.checked_by if chk else None,
                "checked_by_name": (
                    actor_names.get(chk.checked_by) if chk else None
                ),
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
    actor_names = _checked_by_names(db, list(checks.values()), house_id)
    items = []
    for iid in _snapshot_ids(a):
        item = db.get(models.Item, iid)
        # v1.14.0 S7：跨家庭物品视为不可见（与已删除同口径），不泄露别家名称/数量
        if item is not None and item.house_id != house_id:
            item = None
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
                "checked_by": chk.checked_by if chk else None,
                "checked_by_name": (
                    actor_names.get(chk.checked_by) if chk else None
                ),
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
    # v1.13.10 第 7 项（T418）：物品当前归属复核——物品被跨家庭移走后，旧家庭快照
    # 仍含其 id，不查则可在源家庭盘点里勾选他家物品（他家一律 404，不泄露存在性）。
    # 已删除（物理删）的物品仍允许勾 missing：快照行要计入分母并标失效，是既有语义
    # （test_z29::test_05_snapshot_item_moved_recycled_deleted_regression）。
    _item = db.get(models.Item, body.item_id)
    if _item is not None and _item.house_id != house_id:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=RESOURCE_NOT_FOUND_DETAIL)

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
