"""空间路由：树查询（平铺，客户端组装）/增删改。

- 特殊空间（pending/trash/recycle）不可删除、不可改类型
- 删空间：后代空间级联删除；其中的物品移入该家庭回收站（不丢数据）
- v6：全端点过 membership 闸（path/house 反查）；写操作 editor+；跨家庭转移两端都过闸；
  写操作 commit 后 best-effort 留痕家庭动态（决策 7）
"""
import re

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from .. import models, schemas
from ..deps import (
    conflict_http_error,
    get_current_user,
    get_db,
    get_db_write,
    get_membership,
    RESOURCE_NOT_FOUND_DETAIL,
    user_house_ids,
)
from ..images_utils import is_safe_filename
from ..services import activity
from ..services.space_tree import descendant_ids

router = APIRouter(prefix="/api/spaces", tags=["spaces"])

_ROLE_ORDER = {"viewer": 0, "editor": 1, "owner": 2}


def _validate_image_file(image_file: str | None) -> None:
    """image_file 由客户端传入，必须校验：防删除路径穿越。"""
    if image_file and not is_safe_filename(image_file):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="image_file 格式非法")


def _validate_box_no(box_no: str | None) -> None:
    """v10 箱号：人类可读标签，1~16 位大写字母/数字/-（校验规范化后的值）。

    小写输入合法（调用方会 .upper() 规范化）；空值合法（清除箱号）。
    """
    if box_no is None:
        return
    norm = box_no.strip().upper()
    if norm and not re.fullmatch(r"[0-9A-Z-]{1,16}", norm):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="箱号格式非法（1~16 位大写字母/数字/-）",
        )


def _get_space_or_404(db: Session, space_id: str) -> models.Space:
    space = db.get(models.Space, space_id)
    if not space:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail=RESOURCE_NOT_FOUND_DETAIL
        )
    return space


def _gate_space(db: Session, user: models.User, space: models.Space, min_role: str = "viewer"):
    m = get_membership(db, user, space.house_id)
    if _ROLE_ORDER.get(m.role, -1) < _ROLE_ORDER[min_role]:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="没有编辑权限")
    return m


@router.get("", response_model=list[schemas.SpaceOut])
def list_spaces(
    house_id: str | None = None,
    parent_id: str | None = None,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    if house_id:
        get_membership(db, user, house_id)
        ids = [house_id]
    else:
        ids = user_house_ids(db, user.id)
    q = db.query(models.Space).filter(models.Space.house_id.in_(ids))
    if parent_id:
        q = q.filter(models.Space.parent_id == parent_id)
    return q.order_by(models.Space.created_at).all()


@router.post("", response_model=schemas.SpaceOut, status_code=status.HTTP_201_CREATED)
def create_space(
    body: schemas.SpaceIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    get_membership(db, user, body.house_id)
    m = (
        db.query(models.HouseMembership)
        .filter(
            models.HouseMembership.house_id == body.house_id,
            models.HouseMembership.user_id == user.id,
        )
        .first()
    )
    if _ROLE_ORDER.get(m.role, -1) < _ROLE_ORDER["editor"]:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="没有编辑权限")
    if not db.get(models.House, body.house_id):
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail=RESOURCE_NOT_FOUND_DETAIL
        )
    _validate_image_file(body.image_file)
    if body.type in models.Space.SPECIAL_TYPES:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="不能手动创建特殊空间")
    if not body.name.strip():
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="名称不能为空")
    if "box_no" in body.model_fields_set:
        _validate_box_no(body.box_no)
    if body.parent_id:
        parent = db.get(models.Space, body.parent_id)
        if not parent or parent.house_id != body.house_id:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="父空间无效")
    space = models.Space(
        house_id=body.house_id,
        name=body.name.strip(),
        icon=body.icon,
        image_file=body.image_file,
        parent_id=body.parent_id,
        type=body.type,
        position=body.position,
        default_category_id=body.default_category_id,
        # v10 搬家箱双字段：新建时按请求体透传（默认非箱）
        is_box=bool(body.is_box) if "is_box" in body.model_fields_set else False,
        box_no=((body.box_no or "").strip().upper() or None)
        if "box_no" in body.model_fields_set
        else None,
    )
    db.add(space)
    try:
        db.commit()
    except IntegrityError:
        # v1.13.13 第 11 项：短码/唯一索引撞车 → 409（旧实现裸奔 500）
        db.rollback()
        raise conflict_http_error()
    db.refresh(space)
    summary = activity.summary_space_add(db, user.id, space)
    activity.log_activity(
        space.house_id, user.id, "space_add", "space", space.name, summary, target_id=space.id
    )
    return space


@router.put("/{space_id}", response_model=schemas.SpaceOut)
def update_space(
    space_id: str,
    body: schemas.SpaceIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    space = _get_space_or_404(db, space_id)
    _gate_space(db, user, space, min_role="editor")
    _validate_image_file(body.image_file)
    old_name = space.name
    if space.type in models.Space.SPECIAL_TYPES and body.type != space.type:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="特殊空间不可修改类型")
    if body.type in models.Space.SPECIAL_TYPES:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="不能改为特殊空间类型")
    space.name = body.name.strip() or space.name
    space.icon = body.icon
    space.image_file = body.image_file
    space.position = body.position
    space.default_category_id = body.default_category_id
    # v10 搬家箱：旧 App PUT 不带这两个字段 → Pydantic 默认 False/None 会静默清掉标记；
    # 仅当字段确实出现在请求体（model_fields_set）才赋值（旧 App 写保护，A 批硬要求）。
    if "is_box" in body.model_fields_set:
        space.is_box = bool(body.is_box)
    if "box_no" in body.model_fields_set:
        _validate_box_no(body.box_no)
        space.box_no = (body.box_no or "").strip().upper() or None
    # 允许移动到其他父空间（同家庭）
    if body.parent_id != space.parent_id:
        if body.parent_id:
            parent = db.get(models.Space, body.parent_id)
            if not parent or parent.house_id != space.house_id:
                raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="父空间无效")
            # 禁止把自己挂到自己的后代下（成环）
            seen, cur = {space.id}, body.parent_id
            while cur:
                if cur in seen:
                    raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="不能移动到自己的子空间下")
                seen.add(cur)
                cur = db.get(models.Space, cur).parent_id if db.get(models.Space, cur) else None
        space.parent_id = body.parent_id
    db.commit()
    db.refresh(space)
    summary = activity.summary_space_update(db, user.id, old_name, space.name, space.house_id)
    activity.log_activity(
        space.house_id, user.id, "space_update", "space", space.name, summary, target_id=space.id
    )
    return space


@router.post("/{space_id}/move-house", response_model=schemas.MoveHouseOut)
def move_space_house(
    space_id: str,
    body: schemas.MoveHouseIn,
    user: models.User = Depends(get_current_user),
    # v1.13.10 第 8 项（T419）：整棵子树跨家庭转移是长读-改-写，需读前持写锁
    db: Session = Depends(get_db_write),
):
    """空间（含整棵子树）跨家庭转移：子树空间与物品的 house_id 一并改写。

    - 特殊空间（pending/trash/recycle）本身、其子树及祖先链上的空间均不可转移
    - 子树内物品 space_id 不变（空间 id 跟着走），只改 house_id
    - v6：源家庭与目标家庭都要过 editor 闸
    - F1：目标家庭同码条目先解绑短码（含并发重试），动态留痕 + 响应返回重置数
    """
    space = _get_space_or_404(db, space_id)
    _gate_space(db, user, space, min_role="editor")
    source_house_id = space.house_id  # bulk update 后 ORM 对象可能仍持旧值，留痕用此快照
    if space.type in models.Space.SPECIAL_TYPES:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST, detail="特殊空间不支持跨家庭转移"
        )
    if body.house_id == space.house_id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST, detail="目标家庭与当前家庭相同"
        )
    # v1.13.12 第 5 项（F1）：目标家庭「不存在」与「非成员」同文案 404
    # （此前 get_membership 先抛「家庭不存在」，与目标家庭 404 文案不一）
    tm = (
        db.query(models.HouseMembership)
        .filter(
            models.HouseMembership.house_id == body.house_id,
            models.HouseMembership.user_id == user.id,
        )
        .first()
    )
    if tm is None or not db.get(models.House, body.house_id):
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail=RESOURCE_NOT_FOUND_DETAIL
        )
    if _ROLE_ORDER.get(tm.role, -1) < _ROLE_ORDER["editor"]:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="没有编辑权限")
    subtree = _descendant_ids(db, space_id, space.house_id)
    special = (
        db.query(models.Space)
        .filter(
            models.Space.id.in_(subtree),
            models.Space.type.in_(models.Space.SPECIAL_TYPES),
        )
        .first()
    )
    if special:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="子树内含特殊空间（待整理/垃圾桶/回收站），不支持跨家庭转移",
        )
    cur = space.parent_id
    while cur:
        parent = db.get(models.Space, cur)
        if parent and parent.type in models.Space.SPECIAL_TYPES:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="该空间挂载在特殊空间下，不支持跨家庭转移",
            )
        cur = parent.parent_id if parent else None
    # F1：目标家庭已占用的短码（spaces/items 各自命名空间独立），转移前先解绑冲突短码，
    # 避免 (house_id, short_code) 唯一索引 IntegrityError → 500。
    def _conflicting_codes(model) -> dict[str, str]:
        """返回 {id: short_code}：子树里 short_code 会与目标家庭同码冲突的条目。"""
        occupied = {
            row[0]
            for row in db.query(model.short_code)
            .filter(
                model.house_id == body.house_id,
                model.short_code.isnot(None),
            )
            .all()
        }
        if not occupied:
            return {}
        return {
            row[0]: row[1]
            for row in db.query(model.id, model.short_code)
            .filter(
                model.id.in_(subtree if model is models.Space else item_ids),
                model.short_code.in_(occupied),
            )
            .all()
        }

    item_ids = [
        row[0]
        for row in db.query(models.Item.id).filter(models.Item.space_id.in_(subtree)).all()
    ]

    # v1.13.7 第 4 项：T402 跨家庭转移业务边界——有未归还借单或未完成盘点时拒绝转移，
    # 避免「物品已属目标家庭、借单/盘点仍属源家庭」的归属分裂（第一阶段保守策略）。
    if item_ids:
        active_loan = (
            db.query(models.ItemLoan.id)
            .filter(
                models.ItemLoan.status == "active",
                models.ItemLoan.item_id.in_(item_ids),
            )
            .first()
        )
        if active_loan:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="子树内物品存在未归还借单，请先归还或取消借单后再转移家庭",
            )
    active_inv = (
        db.query(models.InventorySession.id)
        .filter(
            models.InventorySession.house_id == source_house_id,
            models.InventorySession.status == "active",
            models.InventorySession.space_id.in_(subtree),
        )
        .first()
    )
    if active_inv:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="源家庭存在未完成的盘点任务，请先关闭盘点后再转移家庭",
        )

    def _clear_codes(conflicts: dict[str, str], model) -> int:
        if not conflicts:
            return 0
        db.query(model).filter(model.id.in_(conflicts.keys())).update(
            {model.short_code: None}, synchronize_session=False
        )
        return len(conflicts)

    space_conflicts = _conflicting_codes(models.Space)
    item_conflicts = _conflicting_codes(models.Item)
    reset_count = _clear_codes(space_conflicts, models.Space) + _clear_codes(item_conflicts, models.Item)

    def _do_transfer() -> tuple[int, int]:
        items_count = (
            db.query(models.Item)
            .filter(models.Item.space_id.in_(subtree))
            .update({models.Item.house_id: body.house_id}, synchronize_session=False)
        )
        spaces_count = (
            db.query(models.Space)
            .filter(models.Space.id.in_(subtree))
            .update({models.Space.house_id: body.house_id}, synchronize_session=False)
        )
        # v1.13.11 第 5 项（M-4）：根空间换家庭后不能仍指向源家庭的父节点
        # （否则目标家庭树形里挂着一个不存在的 parent，层级显示错乱）。
        # 子树内部的 parent 关系随 id 一起搬，无需处理；历史流水/借单事件按定稿
        # 不迁移（保留源家庭历史真实性，目标家庭统计从转移时点起算，见 docs/API.md）。
        db.query(models.Space).filter(models.Space.id == space.id).update(
            {models.Space.parent_id: None}, synchronize_session=False
        )
        if item_ids:
            # v10：整树跨家庭转移时，附件冗余归属随物品同步（文件按 uuid 落盘，不搬盘）
            db.query(models.ItemDocument).filter(
                models.ItemDocument.item_id.in_(item_ids)
            ).update({models.ItemDocument.house_id: body.house_id}, synchronize_session=False)
        db.commit()
        return spaces_count, items_count

    try:
        spaces_count, items_count = _do_transfer()
    except IntegrityError:
        # 并发窗口：他人在我们预检后绑了同码 → rollback、重新解绑、再试一次。
        db.rollback()
        space_conflicts = _conflicting_codes(models.Space)
        item_conflicts = _conflicting_codes(models.Item)
        reset_count += _clear_codes(space_conflicts, models.Space) + _clear_codes(item_conflicts, models.Item)
        try:
            spaces_count, items_count = _do_transfer()
        except IntegrityError:
            db.rollback()
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="转移时短码冲突，请重试或先解绑相关标签码",
            )

    # 留痕：动态摘要注明被重置的短码数（源家庭动态，告知为何标签失效）。
    if reset_count:
        who = activity._display_name(db, user.id, source_house_id)
        summary = (
            f"{who} 把空间「{space.name}」转移到其他家庭，"
            f"{reset_count} 个条目的短码因与目标家庭冲突已重置，可重新绑码"
        )
        activity.log_activity(
            source_house_id, user.id, "space_update", "space", space.name,
            summary, target_id=space.id,
        )
    return schemas.MoveHouseOut(
        spaces=spaces_count, items=items_count, reset_short_codes=reset_count
    )


def _descendant_ids(db: Session, root_id: str, house_id: str) -> set[str]:
    """收集 root 的全部后代空间 id（含 root）。

    v1.13.13 第 8 项：实现移到 services/space_tree.py（盘点快照也要按子树收集），
    此处保留同名包装，调用方与既有测试无需改动。
    """
    return descendant_ids(db, root_id, house_id)


@router.delete("/{space_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_space(
    space_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    space = _get_space_or_404(db, space_id)
    _gate_space(db, user, space, min_role="editor")
    if space.type in models.Space.SPECIAL_TYPES:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="特殊空间不可删除")
    house_id = space.house_id
    space_name = space.name
    doomed = _descendant_ids(db, space_id, house_id)  # 含 root：root 下的物品也要进回收站
    # 物品移入回收站；首次进回收站的记住原位置（恢复语义完整）。
    # v1.14.0 S6 / 裁决 A：删空间批量移**不强制取消借单**（维持 v1.13.10 §3-G1 定稿，
    # 避免静默替用户销账；409 建借闸保持），仅由用户显式核销路径触发。
    # SQL 单语句 SET 里 original_space_id=space_id 取的是行旧值，顺序安全；
    # 已在回收站的物品排除在外，防止原位置被记成回收站自己（对齐 items.delete_item）。
    recycle = (
        db.query(models.Space)
        .filter(models.Space.house_id == house_id, models.Space.type == "recycle")
        .first()
    )
    items_moved = 0
    if recycle:
        items_moved = (
            db.query(models.Item)
            .filter(models.Item.space_id.in_(doomed), models.Item.space_id != recycle.id)
            .count()
        )
        db.query(models.Item).filter(
            models.Item.space_id.in_(doomed), models.Item.space_id != recycle.id
        ).update(
            {
                models.Item.space_id: recycle.id,
                # v1.13.13 第 9 项：待删子树里的物品，原位置就在 doomed 里，删完必然悬空
                # （客户端「恢复到原位置」查不到空间 → 404）→ 置 NULL，
                # 恢复时由用户手动选位置（可回退到家庭「待整理」空间）
                models.Item.original_space_id: None,
                models.Item.original_house_id: models.Item.house_id,
            },
            synchronize_session=False,
        )
        # 极端情况：待删子树里嵌着回收站自己的物品——只修空间归属，不动原位置记忆
        db.query(models.Item).filter(models.Item.space_id.in_(doomed)).update(
            {models.Item.space_id: recycle.id}, synchronize_session=False
        )
    db.query(models.Space).filter(models.Space.id.in_(doomed)).delete(synchronize_session=False)
    db.commit()
    summary = activity.summary_space_delete(db, user.id, space_name, items_moved, house_id)
    activity.log_activity(house_id, user.id, "space_delete", "space", space_name, summary)
    return None
