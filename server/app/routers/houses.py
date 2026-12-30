"""家庭路由（v6 家庭共享）：成员资格过滤 + 成员管理 + 邀请码 + 家庭动态。

- list/get 按 membership 过滤：非成员 404（不透露家庭存在性）
- create_house 建家即插 owner membership（防隐形家庭 bug，同事务）
- update/delete house 仅 owner；成员管理（改角色/移除）仅 owner 且目标 token_version+1
- POST /join 已登录用户凭邀请码加入（决策 2 范围定案）
- GET /{id}/activity 家庭动态：自增 id 游标分页（before=<id>）
"""
import json
from datetime import datetime, timedelta

from fastapi import APIRouter, Depends, HTTPException, Query, Request, status
from sqlalchemy import func, or_
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session, joinedload

from .. import auth, models, schemas
from ..deps import (
    RESOURCE_NOT_FOUND_DETAIL,
    bump_token_version,
    get_current_user,
    get_db,
    get_db_write,
    get_membership,
    require_house_role,
    user_house_ids,
)
from ..observability import audit_event
from ..services import activity as activity_svc
from ..services.activity import log_activity, summary_undo
from ..services.invites import (
    INVITE_FAIL_DETAIL,
    INVITE_LOCK_DETAIL,
    claim_invite,
    generate_code,
    invite_default_hours,
    invite_locked,
    record_invite_failure,
    validate_invite,
)
from ..timeutil import utc_now_naive

router = APIRouter(prefix="/api/houses", tags=["houses"])


def _now() -> datetime:
    return utc_now_naive()


def _clear_user_default_membership(db: Session, user_id: str) -> None:
    """v12 M3：清掉该用户在所有家庭上的 membership 默认标记（只影响本人，不动他人）。"""
    db.query(models.HouseMembership).filter(
        models.HouseMembership.user_id == user_id,
        models.HouseMembership.is_default == True,  # noqa: E712
    ).update({models.HouseMembership.is_default: False}, synchronize_session=False)


def _house_out(db: Session, house: models.House, user: models.User) -> schemas.HouseOut:
    """HouseOut 组装：my_role + member_count + member_avatars（首字符，最多 3 个）。"""
    memberships = (
        db.query(models.HouseMembership)
        .filter(models.HouseMembership.house_id == house.id)
        .all()
    )
    my_role = None
    my_default = False
    avatars: list[str] = []
    avatar_files: list[str] = []
    for m in memberships:
        if m.user_id == user.id:
            my_role = m.role
            my_default = bool(m.is_default)
        if len(avatars) < 3:
            u = db.get(models.User, m.user_id)
            name = m.display_name or (u.nickname if u else None) or (u.username if u else "") or "?"
            ch = name.strip()[:1] or "?"
            avatars.append(ch)
            avatar_files.append(u.avatar_file if u and u.avatar_file else "")
    return schemas.HouseOut(
        id=house.id,
        name=house.name,
        # v12 M3 双读兼容：membership.is_default 优先、回退 houses.is_default（迁移期一版）
        is_default=my_default or bool(house.is_default),
        created_at=house.created_at,
        updated_at=house.updated_at,
        my_role=my_role,
        member_count=len(memberships),
        member_avatars=avatars,
        member_avatar_files=avatar_files,
    )


def create_special_spaces(db: Session, house_id: str) -> None:
    for space_type, name in (("pending", "待整理"), ("trash", "垃圾桶"), ("recycle", "回收站")):
        db.add(
            models.Space(
                house_id=house_id,
                name=name,
                type=space_type,
            )
        )


# ---- join 必须声明在 /{house_id} 类路由之前（FastAPI 按声明序匹配） ----

@router.post("/join", response_model=schemas.HouseOut)
def join_house(
    body: schemas.JoinHouseIn,
    request: Request,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """已登录用户凭邀请码加入已有家庭（验收 14）：被移除成员用原账号重新加入、
    已注册用户加入他人家庭，均走此路径，不新建账号。"""
    invite = validate_invite(db, body.invite_code, request, user=user)
    existing = (
        db.query(models.HouseMembership)
        .filter(
            models.HouseMembership.house_id == invite.house_id,
            models.HouseMembership.user_id == user.id,
        )
        .first()
    )
    if existing:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST, detail="你已经是该家庭成员"
        )
    if not claim_invite(db, invite):
        db.rollback()
        # v1.8.1：占码失败同样计入限速失败（与 auth.py /join 行为一致，防并发抢码穷举）
        # v1.13.12 第 1 项：先判锁再计次 —— 第 5 次失败仍回 400（并就此落锁），
        # 第 6 次起回 429，与 validate_invite 的 400/429 口径保持一致
        if invite_locked(request, user=user):
            raise HTTPException(
                status_code=status.HTTP_429_TOO_MANY_REQUESTS, detail=INVITE_LOCK_DETAIL
            )
        record_invite_failure(request, user=user)
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=INVITE_FAIL_DETAIL,
        )
    db.add(
        models.HouseMembership(
            house_id=invite.house_id,
            user_id=user.id,
            role=invite.role,
            display_name=user.nickname or user.username,
        )
    )
    invite.used_at = _now()
    invite.used_by = user.id
    db.commit()
    # v1.14.0 S5：成功不无条件清零失败计数，保留 IP 防爆破计数
    house = db.get(models.House, invite.house_id)
    return _house_out(db, house, user)


@router.get("", response_model=list[schemas.HouseOut])
def list_houses(
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """只返回我是成员的家庭（v6 前返回全部，多账号后必须按 membership 过滤）。"""
    house_ids = (
        db.query(models.HouseMembership.house_id)
        .filter(models.HouseMembership.user_id == user.id)
        .all()
    )
    ids = [r[0] for r in house_ids]
    if not ids:
        return []
    houses = (
        db.query(models.House)
        .filter(models.House.id.in_(ids))
        .order_by(models.House.created_at)
        .all()
    )
    return [_house_out(db, h, user) for h in houses]


@router.post("", response_model=schemas.HouseOut, status_code=status.HTTP_201_CREATED)
def create_house(
    body: schemas.HouseIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    if not body.name.strip():
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="名称不能为空")
    house = models.House(name=body.name.strip(), is_default=body.is_default)
    if body.is_default:
        # v1.13.7：只清当前用户所属家庭的默认标记，不影响他人家庭
        db.query(models.House).filter(
            models.House.id.in_(user_house_ids(db, user.id))
        ).update({models.House.is_default: False}, synchronize_session=False)
    db.add(house)
    db.flush()
    create_special_spaces(db, house.id)
    if body.is_default:
        # v12 M3：默认标记同时落到本人 membership（双写一版，读侧 membership 优先）
        _clear_user_default_membership(db, user.id)
    # ★ 建家即插 owner membership：list_houses 按 membership 过滤后，
    # 不写归属 = 创建者自己都看不到新家（隐形家庭 bug）。同一事务。
    db.add(
        models.HouseMembership(
            house_id=house.id,
            user_id=user.id,
            role="owner",
            display_name=user.nickname or user.username,
            is_default=body.is_default,
        )
    )
    db.commit()
    db.refresh(house)
    return _house_out(db, house, user)


@router.get("/{house_id}", response_model=schemas.HouseOut)
def get_house(
    house_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    house = db.get(models.House, house_id)
    if not house:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=RESOURCE_NOT_FOUND_DETAIL)
    get_membership(db, user, house_id)  # 非成员 404
    return _house_out(db, house, user)


@router.put("/{house_id}", response_model=schemas.HouseOut)
def update_house(
    house_id: str,
    body: schemas.HouseIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    house = db.get(models.House, house_id)
    if not house:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=RESOURCE_NOT_FOUND_DETAIL)
    m = get_membership(db, user, house_id)
    if m.role != "owner":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="只有屋主可以修改家庭")
    house.name = body.name.strip()
    if body.is_default:
        # v1.13.7：同 create_house，仅清当前用户所属家庭（非本人家庭不受影响）
        db.query(models.House).filter(
            models.House.id.in_(user_house_ids(db, user.id))
        ).update({models.House.is_default: False}, synchronize_session=False)
        house.is_default = True
        # v12 M3：默认标记同时写本人 membership（双写一版；houses 列保留兼容旧客户端）
        _clear_user_default_membership(db, user.id)
        m.is_default = True
    db.commit()
    db.refresh(house)
    return _house_out(db, house, user)


@router.delete("/{house_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_house(
    house_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    house = db.get(models.House, house_id)
    if not house:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=RESOURCE_NOT_FOUND_DETAIL)
    m = get_membership(db, user, house_id)
    if m.role != "owner":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="只有屋主可以删除家庭")
    # 级联：spaces(cascade) + items 按归属删除；图片/附件文件清理由共享工具处理
    from ..images_utils import delete_document_files, delete_house_images  # 延迟导入避免循环

    item_rows = (
        db.query(models.Item.id, models.Item.image_file)
        .filter(models.Item.house_id == house_id)
        .all()
    )
    item_ids = [row[0] for row in item_rows]
    item_image_files = [row[1] for row in item_rows if row[1]]
    space_image_files = [
        row[0]
        for row in db.query(models.Space.image_file)
        .filter(models.Space.house_id == house_id, models.Space.image_file.isnot(None))
        .all()
    ]
    # v1.13.7：附件记录与文件随家庭一并清理（T401）
    if item_ids:
        doc_rows = (
            db.query(models.ItemDocument.filename)
            .filter(
                or_(
                    models.ItemDocument.house_id == house_id,
                    models.ItemDocument.item_id.in_(item_ids),
                )
            )
            .all()
        )
        db.query(models.ItemDocument).filter(
            or_(
                models.ItemDocument.house_id == house_id,
                models.ItemDocument.item_id.in_(item_ids),
            )
        ).delete(synchronize_session=False)
    else:
        doc_rows = (
            db.query(models.ItemDocument.filename)
            .filter(models.ItemDocument.house_id == house_id)
            .all()
        )
        db.query(models.ItemDocument).filter(
            models.ItemDocument.house_id == house_id
        ).delete(synchronize_session=False)
    doc_files = [row[0] for row in doc_rows if row[0]]
    # quantity_logs / app_notifications 无外键，应用层负责清理（防孤儿流水/通知）
    db.query(models.QuantityLog).filter(models.QuantityLog.house_id == house_id).delete(
        synchronize_session=False
    )
    if item_ids:
        db.query(models.AppNotification).filter(
            models.AppNotification.item_id.in_(item_ids)
        ).delete(synchronize_session=False)
    # v1.13.11 第 4 项（M-3）：借单三表同事务清理（item_loans 无 FK 挂 house，旧版删家庭留孤儿）。
    # 活跃借单先按「物品物理删除」同口径取消（写 cancelled 事件 + 通知借用人），再清三表。
    house_loans = (
        db.query(models.ItemLoan).filter(models.ItemLoan.house_id == house_id).all()
    )
    if house_loans:
        from ..services.loan_lifecycle import cancel_active_loans_for_item

        name_by_item = {
            r[0]: r[1]
            for r in db.query(models.Item.id, models.Item.name)
            .filter(models.Item.house_id == house_id)
            .all()
        }
        for it_id in {
            l.item_id
            for l in house_loans
            if l.status in ("active", "overdue", "partial")
        }:
            cancel_active_loans_for_item(
                db, it_id, name_by_item.get(it_id, "借出物品"), user.id, "所属家庭已删除"
            )
        # 先 flush 把上面的取消状态落到库：否则下面的批量 DELETE 之后，
        # ORM 提交时仍会对已删行发 UPDATE（StaleDataError）
        db.flush()
        loan_ids = [l.id for l in house_loans]
        db.query(models.LoanEvent).filter(models.LoanEvent.loan_id.in_(loan_ids)).delete(
            synchronize_session=False
        )
        db.query(models.LoanLine).filter(models.LoanLine.loan_id.in_(loan_ids)).delete(
            synchronize_session=False
        )
        db.query(models.ItemLoan).filter(models.ItemLoan.house_id == house_id).delete(
            synchronize_session=False
        )
    db.query(models.Item).filter(models.Item.house_id == house_id).delete(
        synchronize_session=False
    )
    db.delete(house)  # spaces / memberships / invites / activity_logs 级联
    db.commit()
    delete_house_images(item_image_files + space_image_files)
    delete_document_files(doc_files)
    return None


# ---------- 成员管理 ----------

@router.get("/{house_id}/members", response_model=list[schemas.MemberOut])
def list_members(
    house_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    get_membership(db, user, house_id)  # 全员可见（viewer 只读列表）
    rows = (
        db.query(models.HouseMembership, models.User)
        .join(models.User, models.User.id == models.HouseMembership.user_id)
        .filter(models.HouseMembership.house_id == house_id)
        .order_by(models.HouseMembership.joined_at)
        .all()
    )
    return [
        schemas.MemberOut(
            user_id=m.user_id,
            username=u.username,
            nickname=u.nickname,
            display_name=m.display_name,
            role=m.role,
            avatar_file=u.avatar_file,
            joined_at=m.joined_at,
        )
        for m, u in rows
    ]


def _role_before_owner(db: Session, house_id: str, user_id: str) -> str | None:
    """v1.13.13 第 4 项：该成员「当初升任屋主前」的角色（viewer/editor）。

    依据最近一条 owner_transfer 动态的 meta.roles_before 快照（零迁移，不新增列）。
    查无记录返回 None，调用方按默认 editor 处理。
    """
    rows = (
        db.query(models.HouseActivityLog)
        .filter(
            models.HouseActivityLog.house_id == house_id,
            models.HouseActivityLog.action == "owner_transfer",
        )
        .order_by(models.HouseActivityLog.id.desc())
        .all()
    )
    for row in rows:
        if not row.meta:
            continue
        try:
            meta = json.loads(row.meta)
        except (TypeError, ValueError):
            continue
        if meta.get("to_user_id") != user_id:
            continue
        prev = (meta.get("roles_before") or {}).get(user_id)
        return prev if prev in ("editor", "viewer") else None
    return None


def _active_borrowed_loans(db: Session, house_id: str, user_id: str) -> int:
    """v1.13.11 第 8 项（T427/T430）：该成员在本家庭名下仍未归还的借单数。

    只认 borrower_user_id（成员本人借的）；外部借用人（borrower_user_id 为空、
    仅 borrower_name_snapshot 留名）不受成员增删影响，不在此计数。
    """
    return (
        db.query(models.ItemLoan)
        .filter(
            models.ItemLoan.house_id == house_id,
            models.ItemLoan.borrower_user_id == user_id,
            models.ItemLoan.status == "active",
        )
        .count()
    )


@router.patch("/{house_id}/members/{user_id}", response_model=schemas.MemberOut)
def patch_member(
    house_id: str,
    user_id: str,
    body: schemas.MemberPatchIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db_write),
):
    """改角色/改显示名（仅 owner）。改角色后目标用户旧 token 立即失效（决策 4-A）。

    v1.9.1：成员可在自己条目上自助改家庭内显示名（不带 role、不改权限，不 bump token）；
    其余改角色/改他人显示名仍 owner-only。
    """
    m = get_membership(db, user, house_id)
    self_rename = (
        user_id == user.id
        and body.role is None
        and body.display_name is not None
    )
    if m.role != "owner" and not self_rename:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="只有屋主可以管理成员")
    target = (
        db.query(models.HouseMembership)
        .filter(
            models.HouseMembership.house_id == house_id,
            models.HouseMembership.user_id == user_id,
        )
        .first()
    )
    if not target:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="成员不存在")
    old_role = target.role  # 改角色前快照（T428 前后对比用）
    if body.role is not None:
        if user_id == user.id:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="不能修改自己的角色（防止家庭无人管理）",
            )
        if body.role not in ("editor", "viewer"):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST, detail="角色只能是 editor 或 viewer"
            )
        target.role = body.role
        bump_token_version(db, user_id)  # 降级/升级后旧 token 立即 401
    if body.display_name is not None:
        target.display_name = body.display_name.strip() or None
    # v1.13.11 第 8 项（T428）：改角色留痕，前后快照写进 meta
    target_name = activity_svc._display_name(db, user_id, house_id)
    db.commit()
    u = db.get(models.User, target.user_id)
    new_role = target.role
    if new_role != old_role:
        audit_event(
            "house.member_role_changed",
            house_id=house_id,
            actor_id=user.id,
            target_id=user_id,
            before_role=old_role,
            after_role=new_role,
        )
        log_activity(
            house_id, user.id, "member_role_change", "member", target_name,
            activity_svc.summary_member_role_change(
                db, user.id, user_id, house_id, old_role, new_role, target_name
            ),
            target_id=user_id,
            meta={"before": {"role": old_role}, "after": {"role": new_role}},
        )
    return schemas.MemberOut(
        user_id=target.user_id,
        username=u.username,
        nickname=u.nickname,
        display_name=target.display_name,
        role=target.role,
        avatar_file=u.avatar_file,
        joined_at=target.joined_at,
    )


@router.delete("/{house_id}/members/{user_id}", status_code=status.HTTP_204_NO_CONTENT)
def remove_member(
    house_id: str,
    user_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db_write),
):
    """移除成员（仅 owner）：目标旧 token 全端点立即 401（决策 5：移除立即生效）。"""
    m = get_membership(db, user, house_id)
    if m.role != "owner":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="只有屋主可以移除成员")
    if user_id == user.id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="不能移除自己（如需解散请删除家庭）",
        )
    target = (
        db.query(models.HouseMembership)
        .filter(
            models.HouseMembership.house_id == house_id,
            models.HouseMembership.user_id == user_id,
        )
        .first()
    )
    if not target:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="成员不存在")
    # v1.13.11 第 8 项（T427）：名下有未归还借单的成员不能直接移除，
    # 否则借单失去责任人（借用人账号已不在家庭里，归还/转交都无从操作）
    active = _active_borrowed_loans(db, house_id, user_id)
    if active:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"该成员名下有 {active} 笔未归还借单，请先归还或转移借用人",
        )
    removed_name = activity_svc._display_name(db, user_id, house_id)
    db.delete(target)
    bump_token_version(db, user_id)
    db.commit()
    log_activity(
        house_id, user.id, "member_remove", "member", removed_name,
        activity_svc.summary_member_remove(db, user.id, user_id, house_id, removed_name),
        target_id=user_id,
        meta={"removed_user_id": user_id, "display_name": removed_name},
    )
    return None


@router.post("/{house_id}/leave", status_code=status.HTTP_204_NO_CONTENT)
def leave_house(
    house_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db_write),
):
    """v1.9.1：成员自助退出家庭（非 owner）。owner 禁止退出（防家庭无主）。

    退出即 bump 本人 token（决策 4-A），独立 Session 写「XX 退出了家庭」动态。
    """
    m = get_membership(db, user, house_id)
    if m.role == "owner":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="屋主请先转移屋主或删除家庭",
        )
    # v1.13.11 第 8 项（T430）：名下有未归还借单不能退出（同上，借单需要责任人）
    active = _active_borrowed_loans(db, house_id, user.id)
    if active:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"你名下还有 {active} 笔未归还借单，请先归还后再退出",
        )
    # 删除前快照家庭内显示名，否则 _display_name 删除后回退 nickname/username
    leaver_name = activity_svc._display_name(db, user.id, house_id)
    db.delete(m)
    bump_token_version(db, user.id)
    db.commit()
    log_activity(
        house_id, user.id, "member_leave", "member", leaver_name,
        activity_svc.summary_member_leave(db, user.id, house_id, leaver_name),
    )
    return None


@router.post("/{house_id}/transfer-owner", response_model=schemas.MemberOut)
def transfer_owner(
    house_id: str,
    body: schemas.TransferOwnerIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db_write),
):
    """v1.9.1：屋主转移——须 owner 本人输入登录密码二次确认（防误触/越权）。

    密码校验在任何角色改写之前，错误一律 403、不写角色、不 bump token、不留动态。
    成功后两人各 bump token（操作者本人旧 token 也即刻失效，属预期）。
    """
    m = get_membership(db, user, house_id)
    if m.role != "owner":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="只有屋主可以转移屋主")
    # 密码二次确认前置：必须在任何写操作之前
    if not body.password or not auth.verify_password(body.password, user.hashed_password):
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="登录密码错误，转移已取消")
    if body.user_id == user.id:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="不能转移给自己")
    target = (
        db.query(models.HouseMembership)
        .filter(
            models.HouseMembership.house_id == house_id,
            models.HouseMembership.user_id == body.user_id,
        )
        .first()
    )
    if not target:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="目标成员不存在于本家庭")
    # 改角色前快照两人显示名
    old_name = activity_svc._display_name(db, user.id, house_id)
    new_name = activity_svc._display_name(db, body.user_id, house_id)
    # v1.13.13 第 4 项：快照双方转移前角色；旧屋主让位时还原其「当初的非屋主角色」，
    # 避免 viewer 升屋主再让位后被无条件降成 editor（原屋主查无记录仍降 editor）。
    roles_before = {user.id: m.role, body.user_id: target.role}
    restore_role = _role_before_owner(db, house_id, user.id) or "editor"
    target.role = "owner"
    m.role = restore_role
    bump_token_version(db, target.user_id)
    bump_token_version(db, user.id)
    db.commit()
    log_activity(
        house_id, user.id, "owner_transfer", "member", new_name,
        activity_svc.summary_owner_transfer(db, user.id, body.user_id, house_id, old_name, new_name),
        target_id=body.user_id,
        meta={
            "from_user_id": user.id,
            "to_user_id": body.user_id,
            "roles_before": roles_before,
            "restored_role": restore_role,
        },
    )
    db.refresh(target)
    u = db.get(models.User, target.user_id)
    return schemas.MemberOut(
        user_id=target.user_id,
        username=u.username,
        nickname=u.nickname,
        display_name=target.display_name,
        role=target.role,
        avatar_file=u.avatar_file,
        joined_at=target.joined_at,
    )


# ---------- 邀请码 ----------

@router.post("/{house_id}/invites", response_model=schemas.InviteOut, status_code=status.HTTP_201_CREATED)
def create_invite(
    house_id: str,
    body: schemas.InviteIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """生成邀请码（仅 owner）：默认 72h；viewer 码可设多次使用（如 5）。"""
    m = get_membership(db, user, house_id)
    if m.role != "owner":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="只有屋主可以生成邀请码")
    if body.role not in ("editor", "viewer"):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="邀请角色只能是 editor 或 viewer")
    # v1.15.0 P1-3：未显式传 expires_hours 时取服务端默认（TIDY_INVITE_DEFAULT_HOURS，默认 72h）
    hours = body.expires_hours if body.expires_hours is not None else invite_default_hours()
    if not 1 <= hours <= 24 * 7:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="有效期需在 1~168 小时之间")
    if not 1 <= body.max_uses <= 50:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="使用次数需在 1~50 之间")
    code = generate_code(db)
    invite = models.HouseInvite(
        code=code,
        house_id=house_id,
        role=body.role,
        expires_at=_now() + timedelta(hours=hours),
        max_uses=body.max_uses,
        created_by=user.id,
    )
    db.add(invite)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR, detail="邀请码生成冲突，请重试"
        )
    db.refresh(invite)
    return invite


@router.get("/{house_id}/invites", response_model=list[schemas.InviteOut])
def list_invites(
    house_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """邀请列表（仅 owner）：含 used_at/used_by 已加入回执 + 已撤销记录（App 区分状态）。"""
    m = get_membership(db, user, house_id)
    if m.role != "owner":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="只有屋主可以查看邀请")
    return (
        db.query(models.HouseInvite)
        .filter(models.HouseInvite.house_id == house_id)
        .order_by(models.HouseInvite.created_at.desc())
        .limit(50)
        .all()
    )


@router.delete("/{house_id}/invites/{code}", status_code=status.HTTP_204_NO_CONTENT)
def revoke_invite(
    house_id: str,
    code: str,
    purge: bool = Query(False, description="true=物理删除已失效记录；false=仅撤销有效码"),
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """邀请码撤销 / 删除（v1.8.1 F3）。

    - purge=false（默认）：撤销——仅把未失效码标记 revoked。
    - purge=true：物理删除——仅允许删除已失效记录（已撤销 / 已用完 / 已过期），
      有效码必须先撤销再删除，防误删未分发或仍可用的码。
    """
    m = get_membership(db, user, house_id)
    if m.role != "owner":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="只有屋主可以管理邀请码")
    invite = (
        db.query(models.HouseInvite)
        .filter(
            models.HouseInvite.house_id == house_id,
            models.HouseInvite.code == code.strip().upper(),
        )
        .first()
    )
    if not invite:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="邀请码不存在")
    if purge:
        is_invalid = (
            invite.revoked
            or invite.used_count >= invite.max_uses
            or invite.expires_at < _now()
        )
        if not is_invalid:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="有效邀请码不能删除，请先撤销",
            )
        db.delete(invite)
        db.commit()
        return None
    invite.revoked = True
    db.commit()
    return None


# ---------- 家庭动态 ----------

@router.get("/{house_id}/activity", response_model=list[schemas.ActivityLogOut])
def house_activity(
    house_id: str,
    limit: int = Query(50, ge=1, le=200),
    before: int | None = Query(None, description="游标：返回 id 小于该值的更早记录"),
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """家庭动态（成员均可见，决策 7）：自增 id 倒序游标分页，不重不漏。"""
    m = get_membership(db, user, house_id)
    q = db.query(models.HouseActivityLog).filter(
        models.HouseActivityLog.house_id == house_id
    )
    if before is not None:
        q = q.filter(models.HouseActivityLog.id < before)
    rows = q.order_by(models.HouseActivityLog.id.desc()).limit(limit).all()
    if m.role != "viewer":
        return rows
    # v1.13.12 第 4 项（F1）：viewer 视图去掉 meta.price 并把摘要里的价格变更隐藏；
    # 写入侧与 owner/editor 视图保持完整审计
    out: list[schemas.ActivityLogOut] = []
    for row in rows:
        item = schemas.ActivityLogOut.model_validate(row)
        meta, summary = activity_svc.redact_price_for_viewer(item.meta, item.summary)
        out.append(item.model_copy(update={"meta": meta, "summary": summary}))
    return out


def _protected_activity_filter():
    """v1.14.0 S11 / 裁决 B：owner_transfer 角色快照动态不可删（零迁移保护）。

    同时匹配 action=owner_transfer 与 meta 含 roles_before 的记录，
    使 _role_before_owner 读取的快照不可被屋主全清/指定删除后静默回退 editor 提权。
    """
    return or_(
        models.HouseActivityLog.action == "owner_transfer",
        func.coalesce(models.HouseActivityLog.meta, "").like("%roles_before%"),
    )


@router.delete("/{house_id}/activity")
def delete_house_activity(
    house_id: str,
    body: schemas.ActivityDeleteIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """v1.13.6 + v1.14.0 S11：屋主删除家庭动态，owner_transfer 角色快照受保护不可删。"""
    m = get_membership(db, user, house_id)  # 非成员 404（不透露家庭存在性）
    if m.role != "owner":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="只有屋主可以删除家庭动态",
        )
    q = db.query(models.HouseActivityLog).filter(
        models.HouseActivityLog.house_id == house_id
    )
    protected_q = q.filter(_protected_activity_filter())
    if body.all:
        protected = protected_q.count()
        # 全清时自动保留角色快照，只删其余动态，并在响应中明示受保护条数
        deleted = q.filter(~_protected_activity_filter()).delete(
            synchronize_session=False
        )
    elif body.ids:
        # 指定删除若命中受保护行 → 409 清晰报错，整批不执行，避免部分删除歧义
        if protected_q.filter(models.HouseActivityLog.id.in_(body.ids)).count():
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="屋主让位角色快照动态受保护，不可删除",
            )
        protected = 0
        deleted = q.filter(models.HouseActivityLog.id.in_(body.ids)).delete(
            synchronize_session=False
        )
    else:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="请指定要删除的动态或选择全部",
        )
    db.commit()
    return {"deleted": deleted, "protected": protected}
