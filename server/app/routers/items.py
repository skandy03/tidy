"""物品路由：CRUD + 原子数量增减 + 移动 + 软删/物理删 + 批量属性替换。

- DELETE 默认软删（移入回收站）；?permanent=true 物理删并清理图片（引用计数，owner-only）
- quantity 原子增减在服务端做（防多端丢失更新）；减至 0 移入垃圾桶并重置为 1（对齐 NestBack）
- v6：全端点过 membership 闸（path/item 反查 house_id）；写操作 editor+；
  写操作 commit 后 best-effort 留痕家庭动态（决策 7）
- v6 CAS：PUT/move 支持 expected_updated_at，不一致 409（撤销与并发编辑同口径，决策 8）
"""
from datetime import datetime, timezone
import uuid

from fastapi import APIRouter, Depends, Header, HTTPException, Query, status
from sqlalchemy import select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from .. import idempotency, models, schemas
from ..deps import (
    conflict_http_error,
    get_current_user,
    get_db,
    get_db_write,
    get_membership,
    RESOURCE_NOT_FOUND_DETAIL,
    ROLE_ORDER,
    user_house_ids,
)
from ..database import DOCUMENTS_DIR
from ..images_utils import delete_image_files, is_safe_filename
from ..money import to_cents
from ..timeutil import utc_now_naive
from ..services import activity
from ..services.loan_lifecycle import cancel_active_loans_for_item
from ..services.recycle import move_item_to_recycle

router = APIRouter(prefix="/api/items", tags=["items"])


def _validate_image_file(image_file: str | None) -> None:
    """image_file 由客户端传入，必须校验：防删除路径穿越（delete_image_files 直 join）。"""
    if image_file and not is_safe_filename(image_file):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="image_file 格式非法")


def _get_item_or_404(db: Session, item_id: str) -> models.Item:
    item = db.get(models.Item, item_id)
    if not item:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail=RESOURCE_NOT_FOUND_DETAIL
        )
    return item


def _gate_item(db: Session, user: models.User, item: models.Item, min_role: str = "viewer"):
    """按 item 归属反查家庭并过 membership 闸。"""
    get_membership(db, user, item.house_id)
    m = (
        db.query(models.HouseMembership)
        .filter(
            models.HouseMembership.house_id == item.house_id,
            models.HouseMembership.user_id == user.id,
        )
        .first()
    )
    order = {"viewer": 0, "editor": 1, "owner": 2}
    if order.get(m.role, -1) < order[min_role]:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="没有编辑权限")
    return m


def _special_space(db: Session, house_id: str, space_type: str) -> models.Space | None:
    return (
        db.query(models.Space)
        .filter(models.Space.house_id == house_id, models.Space.type == space_type)
        .first()
    )


def _unreturned_loan_qty(db: Session, item_id: str) -> int:
    """未归还借出总量（与 loans._unreturned 同口径：active 借单的 quantity-returned_quantity 之和）。"""
    loans = (
        db.query(models.ItemLoan)
        .filter(models.ItemLoan.item_id == item_id, models.ItemLoan.status == "active")
        .all()
    )
    return sum(l.quantity - l.returned_quantity for l in loans)


def _validate_item_refs(db: Session, body: schemas.ItemIn) -> None:
    """v1.13.8 第 9 项 9.2：分类/二级分类必须存在，杜绝悬空引用落库。"""
    if body.category_id and not db.get(models.Category, body.category_id):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="分类不存在")
    if body.subcategory_id:
        sub = db.get(models.Subcategory, body.subcategory_id)
        if not sub:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="二级分类不存在")
        if body.category_id and sub.category_id != body.category_id:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="二级分类不属于该分类")


def _parse_cas(expected: str | None, current: datetime) -> None:
    """CAS 校验：expected_updated_at 与当前 updated_at 不一致 → 409（决策 8）。

    v1.11.7：兼容三种输入口径（对齐 docs/API.md:7）——naive 按 UTC 解释直接用；
    aware（Z 或 ±hh:mm）先换算 UTC 再剥时区。此前一律剥时区，+08:00 会把墙上
    时间当 UTC 比对，与库中 naive UTC 相差 8 小时 → 假 409。
    """
    # v1.13.13 第 1 项：Python 侧直接调用端点函数（单测）时，缺省参数仍是
    # Query(None) 默认对象——非字符串一律按「未提供」处理，避免 AttributeError。
    if not expected or not isinstance(expected, str):
        return
    try:
        exp = datetime.fromisoformat(expected.replace("Z", "+00:00"))
    except ValueError:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="expected_updated_at 格式非法")
    if exp.tzinfo is not None:
        exp = exp.astimezone(timezone.utc).replace(tzinfo=None)
    if current != exp:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT, detail="物品已被他人修改，请刷新后重试"
        )


@router.get("", response_model=list[schemas.ItemOut])
def list_items(
    house_id: str | None = None,
    space_id: str | None = None,
    updated_since: str | None = Query(
        None, description="v1.13.14 第 4 项：ISO8601 naive UTC，仅返回 updated_at 晚于该时刻的物品（增量拉取）"
    ),
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """列表按成员资格过滤：不传 house_id = 我所有家庭的物品；传则过闸。

    v1.13.14 第 4 项：updated_since（ISO8601，naive UTC）仅返回 updated_at > 该时刻的物品，
    供客户端写后增量拉取（替代全量重载）；不传则返回全量（旧行为不变）。
    """
    if house_id:
        get_membership(db, user, house_id)
        ids = [house_id]
    else:
        ids = user_house_ids(db, user.id)
    q = db.query(models.Item).filter(models.Item.house_id.in_(ids))
    if space_id:
        q = q.filter(models.Item.space_id == space_id)
    if updated_since:
        try:
            since = datetime.fromisoformat(updated_since)
        except ValueError:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST, detail="updated_since 格式非法"
            )
        q = q.filter(models.Item.updated_at > since)
    return q.order_by(models.Item.created_at.desc()).all()


@router.get("/changes", response_model=dict)
def item_changes(
    house_id: str,
    updated_since: str = Query(..., description="v1.13.14 第 4 项：ISO8601 naive UTC"),
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """v1.13.14 第 4 项：删除墓碑——返回 updated_since 之后被物理删除的物品 id。

    墓碑取自家庭动态流水（item_delete）：软删进回收站的物品仍存在于 items 表（走增量列表），
    物理删除才需客户端从本地缓存移除。动态流水保留 90 天，超出窗口请回落全量。
    """
    get_membership(db, user, house_id)
    try:
        since = datetime.fromisoformat(updated_since)
    except ValueError:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST, detail="updated_since 格式非法"
        )
    rows = db.query(models.HouseActivityLog).filter(
        models.HouseActivityLog.house_id == house_id,
        models.HouseActivityLog.action == "item_delete",
        models.HouseActivityLog.target_type == "item",
        models.HouseActivityLog.created_at > since,
    ).all()
    ids = {r.target_id for r in rows if r.target_id}
    # 软删进回收站的物品仍在 items 表（回收站空间同属本家庭）→ 不算墓碑；
    # 只有物理删除（行已消失）才返回给客户端从本地缓存移除。
    live = set(
        r[0]
        for r in db.query(models.Item.id)
        .filter(models.Item.house_id == house_id)
        .all()
    )
    return {"deleted_ids": sorted(i for i in ids if i not in live)}


@router.get("/attributes", response_model=list[schemas.ItemAttributeOut])
def list_all_attributes(
    house_id: str | None = None,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """批量拉取扩展属性：一次请求带回整个家庭的属性（消除客户端 N+1）。

    注意：必须注册在 GET /{item_id} 之前，否则 "attributes" 会被当成 item_id。
    """
    if house_id:
        get_membership(db, user, house_id)
        ids = [house_id]
    else:
        ids = user_house_ids(db, user.id)
    q = (
        db.query(models.ItemAttribute)
        .join(models.Item, models.Item.id == models.ItemAttribute.item_id)
        .filter(models.Item.house_id.in_(ids))
    )
    return q.all()


@router.get("/{item_id}", response_model=schemas.ItemOut)
def get_item(
    item_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    item = _get_item_or_404(db, item_id)
    _gate_item(db, user, item)
    return item


@router.post("", response_model=schemas.ItemOut, status_code=status.HTTP_201_CREATED)
def create_item(
    body: schemas.ItemIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    if not body.name.strip():
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="名称不能为空")
    if body.id:
        # v1.13.10 第 3 项（F1）：客户端可自带 id（本地 Uuid().v4()），但必须是合法 UUID。
        # 此前任意字符串都能当主键（实测 predictable-1 创建成功、可抢注他人 id），
        # 空/缺省仍走服务端 _uuid()。
        try:
            uuid.UUID(str(body.id))
        except (ValueError, AttributeError, TypeError):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST, detail="物品 id 非法"
            )
    _validate_image_file(body.image_file)
    get_membership(db, user, body.house_id)
    m = (
        db.query(models.HouseMembership)
        .filter(
            models.HouseMembership.house_id == body.house_id,
            models.HouseMembership.user_id == user.id,
        )
        .first()
    )
    if {"viewer": 0, "editor": 1, "owner": 2}.get(m.role, -1) < 1:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="没有编辑权限")
    space = db.get(models.Space, body.space_id)
    if not space:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail=RESOURCE_NOT_FOUND_DETAIL
        )
    if space.house_id != body.house_id:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="目标空间不属于该家庭")
    _validate_item_refs(db, body)
    tracking_mode = body.tracking_mode or "qty"  # v8：默认 qty（A6）
    if tracking_mode not in ("qty", "serial"):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST, detail="计数方式只能是 qty 或 serial"
        )
    item = models.Item(
        id=body.id or models._uuid(),
        house_id=body.house_id,
        space_id=body.space_id,
        name=body.name.strip(),
        quantity=body.quantity,
        unit=body.unit,
        price=to_cents(body.price),  # v12 M4：元 → 分
        currency=body.currency or "CNY",
        production_date=body.production_date,
        shelf_life=body.shelf_life,
        expire_date=body.expire_date,
        category=body.category,
        category_id=body.category_id,
        subcategory_id=body.subcategory_id,
        tags=body.tags,
        image_file=body.image_file,
        note=body.note,
        custom_attributes=body.custom_attributes,
        barcode=body.barcode,
        brand=body.brand,
        color=body.color,
        min_stock=body.min_stock,
        storage_method=body.storage_method,
        opened_date=body.opened_date,
        purchase_date=body.purchase_date,
        warranty_months=body.warranty_months,
        tracking_mode=body.tracking_mode or "qty",  # v8：默认 qty（A6）
        creator_id=user.id,
        modifier_id=user.id,
    )
    db.add(item)
    try:
        db.commit()
    except IntegrityError:
        # v1.13.13 第 11 项：重复 id / 唯一索引冲突 → 409（旧实现裸奔 500）
        db.rollback()
        raise conflict_http_error()
    db.refresh(item)
    house_id = item.house_id
    summary = activity.summary_item_add(db, user.id, item)
    activity.log_activity(
        house_id, user.id, "item_add", "item", item.name, summary, target_id=item.id
    )
    return item


@router.put("/{item_id}", response_model=schemas.ItemOut)
def update_item(
    item_id: str,
    body: schemas.ItemIn,
    expected_updated_at: str | None = Query(None, description="CAS：预期更新时间，不一致 409"),
    is_undo: bool = Query(False, description="撤销产生的反向写，动态条目不再显示撤销按钮"),
    user: models.User = Depends(get_current_user),
    # v1.13.11 第 1 项（M-1）：PUT 改数量/切换计数方式都要先读借出量再判，
    # 与 change_quantity 同用写事务，读前持写锁与借出创建串行（对齐 v1.13.10 第 8 项 T419）。
    db: Session = Depends(get_db_write),
):
    item = _get_item_or_404(db, item_id)
    _gate_item(db, user, item, min_role="editor")
    _validate_image_file(body.image_file)
    _validate_item_refs(db, body)
    # v1.13.13 第 2 项：位置改动也要进动态；body.space_id 为空表示「不改位置」，不算变更
    old_space_id = item.space_id
    changes = activity.key_changes(item, body)
    if not body.space_id:
        changes.pop("space_id", None)
    # tracking_mode 同理：PUT 未传表示保持原值，不是「改成无」
    if not body.tracking_mode:
        changes.pop("tracking_mode", None)
    _parse_cas(expected_updated_at, item.updated_at)
    # v1.13.11 第 1 项（M-1）：PUT 是「编辑」语义，但数量仍与 quantity 端点同口径——
    # 不得把在库数量改到低于未归还借出量（借出 3/10 改成 1 会账实不符）。
    # 与 quantity 端点的差异：PUT 允许落到 0（纯数值编辑，不触发「移垃圾桶 + 重置 1」）。
    # PUT 仍不写 quantity_logs（流水只由 quantity 端点记，契约不变）。
    if body.quantity != item.quantity:
        used = _unreturned_loan_qty(db, item_id)
        if used > 0 and body.quantity < used:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=f"库存低于未归还借出数量（改为 {body.quantity}，借出中 {used}）",
            )
    # last-write-wins：以 updatedAt 判新（V1 约定，家庭场景冲突概率低）
    for field in (
        "name", "quantity", "unit", "production_date", "shelf_life",
        "expire_date", "category", "category_id", "subcategory_id", "tags",
        "image_file", "note", "custom_attributes", "barcode", "brand", "color",
        "min_stock", "storage_method", "opened_date", "purchase_date",
        "warranty_months",
    ):
        setattr(item, field, getattr(body, field))
    # v12 M4：price 库内整数分（元 → 分）；币种未传保持原值
    item.price = to_cents(body.price)
    if body.currency:
        item.currency = body.currency
    if body.space_id and body.space_id != item.space_id:
        # H0 堵洞：PUT 全量编辑不允许把物品挪到别家庭的空间（跨家庭只走 /move 端点）
        target_space = db.get(models.Space, body.space_id)
        if not target_space or target_space.house_id != item.house_id:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="目标空间不属于该物品所在家庭，跨家庭请使用移动接口",
            )
        item.space_id = body.space_id
        # v1.15.4 A1：PUT 改位置离开回收站/垃圾桶时同步清软删时间与位置记忆，
        # 否则保留期清理仍会按旧 deleted_at 把已放回普通空间的活物品删掉
        if target_space.type not in ("recycle", "trash"):
            item.original_space_id = None
            item.original_house_id = None
            item.deleted_at = None
    # v8：PUT 是全量编辑，客户端未传 tracking_mode 必须保持原值（否则写成 None 撞 NOT NULL）。
    # 仅显式传入且合法才写入。
    if body.tracking_mode:
        if body.tracking_mode not in ("qty", "serial"):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST, detail="计数方式只能是 qty 或 serial"
            )
        # v1.13.11 第 1 项（M-1）：有未归还借单时互切计数方式会让借出数量口径失效
        if body.tracking_mode != item.tracking_mode and _unreturned_loan_qty(db, item_id) > 0:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="物品存在未归还借单，不能切换计数方式",
            )
        item.tracking_mode = body.tracking_mode
    item.modifier_id = user.id
    db.commit()
    db.refresh(item)
    house_id = item.house_id
    if is_undo:
        summary = activity.summary_undo(db, user.id, item.name, "item_update", house_id)
    else:
        summary = activity.summary_item_update(db, user.id, item, changes)
    # v1.13.13 第 2 项：meta 带操作人与位置前后 id（审计用；客户端撤销只认物品已有字段）
    meta = dict(changes) if changes else {}
    if body.space_id and body.space_id != old_space_id:
        meta["from_space_id"] = old_space_id
        meta["to_space_id"] = item.space_id
    if meta:
        meta["actor_id"] = user.id
    activity.log_activity(
        house_id, user.id, "item_update", "item", item.name, summary,
        target_id=item.id, meta=meta or None, is_undo=is_undo,
    )
    return item


# v1.13.12 第 11 项：改量来源白名单（scan 为新口径；barcode 保留兼容旧客户端）
_ALLOWED_SOURCES = {"manual", "scan", "barcode", "ai", "import", "loan"}
_SOURCE_DETAIL = "source 只能是 manual/scan/barcode/ai/import/loan"


@router.post("/{item_id}/quantity", response_model=schemas.ItemOut)
def change_quantity(
    item_id: str,
    body: schemas.QuantityIn,
    idempotency_key: str | None = Header(
        None, alias="Idempotency-Key", description="可选幂等键（≤64 位可见 ASCII），重放返回首次结果"
    ),
    expected_updated_at: str | None = Query(None, description="CAS：预期更新时间，不一致 409"),
    user: models.User = Depends(get_current_user),
    # v1.13.10 第 8 项（T419）：先读借出量/现值再写，需读前持写锁与借出创建串行
    db: Session = Depends(get_db_write),
):
    """服务端原子增减：单条 UPDATE quantity = quantity + delta（数据库行级原子），
    并发多端不会互相覆盖丢失更新。减至 ≤0 移入垃圾桶并重置为 1（对齐 NestBack 语义）。

    同时写入 quantity_logs 流水（PUT 全量编辑不计流水，只有该端点记）。
    v1.13.11 第 2 项（M-2 剩余）：可选 `Idempotency-Key`——20s 超时重试不会把 +1 变 +2，
    同 key 重放直接返回首次响应；不传 header 时行为与旧版一致。
    """
    if body.delta == 0:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="delta 不能为 0")
    source = (body.source or "manual").strip().lower()
    if source not in _ALLOWED_SOURCES:
        # v1.13.12 第 11 项：非法 source 不再静默落回 manual——消耗统计会悄悄串来源，
        # 显式 422 让客户端在联调期就发现传错值
        raise HTTPException(status_code=422, detail=_SOURCE_DETAIL)
    item = _get_item_or_404(db, item_id)
    _gate_item(db, user, item, min_role="editor")
    # 幂等域按「用户 + 端点 + 物品」隔离：同 key 用在不同物品上不串响应
    idem = idempotency.normalize_key(idempotency_key)
    idem_ep = f"items.quantity:{item_id}"
    if idem is not None:
        cached = idempotency.replay(db, user.id, idem_ep, idem, request_body=body.model_dump(mode="json"))
        if cached is not None:
            return cached
    # v1.13.13 第 1 项：CAS——必须放在幂等重放之后，重试携带的旧基准不误报 409
    _parse_cas(expected_updated_at, item.updated_at)
    house_id = item.house_id
    item_name = item.name
    trash = _special_space(db, house_id, "trash") if body.delta < 0 else None

    if body.delta < 0:
        # v1.13.10 第 6 项（T417）：减到低于未归还借出量会账实不符（借出 3/10 减到 1）。
        # 清零分支豁免——quantity+delta<=0 是「消耗殆尽 → 重置 1 并移入垃圾桶」语义（对齐
        # NestBack），之后无法再借出由第 5 项特殊空间闸兜住。
        used = _unreturned_loan_qty(db, item_id)
        if used > 0:
            current = db.execute(
                select(models.Item.quantity).where(models.Item.id == item_id)
            ).scalar_one_or_none()
            if current is None:
                current = item.quantity
            if 0 < current + body.delta < used:
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail=f"库存低于未归还借出数量（在库 {current}，借出中 {used}）",
                )
        # 条件更新：quantity + delta > 0 才落增减；不满足则走清零分支
        stmt = (
            update(models.Item)
            .where(models.Item.id == item_id, models.Item.quantity + body.delta > 0)
            .values(quantity=models.Item.quantity + body.delta, modifier_id=user.id)
            .returning(models.Item.quantity)
        )
    else:
        stmt = (
            update(models.Item)
            .where(models.Item.id == item_id)
            .values(quantity=models.Item.quantity + body.delta, modifier_id=user.id)
            .returning(models.Item.quantity)
        )
    row = db.execute(stmt).first()

    if row is not None:
        after = int(row[0])
        before = after - body.delta
    else:
        # 仅当 delta<0 且 quantity+delta<=0：重置为 1 并移入垃圾桶
        # before 显式从 DB 取当前值——item.quantity 可能是 ORM 会话缓存的陈旧值，
        # 并发增减时流水会记错（SQLite 单写者下 SELECT+UPDATE 足够原子）
        before = db.execute(
            select(models.Item.quantity).where(models.Item.id == item_id)
        ).scalar_one_or_none()
        if before is None:
            before = item.quantity
        db.execute(
            update(models.Item)
            .where(models.Item.id == item_id)
            .values(
                quantity=1,
                space_id=trash.id if trash else models.Item.space_id,
                modifier_id=user.id,
                # v12 M1：移入垃圾桶记录软删时间（updated_at 随本端点常规刷新，与软删路径不同）
                deleted_at=utc_now_naive() if trash else models.Item.deleted_at,
            )
        )
        after = 1

    # v1.13.8 第 9 项 9.2：超额消耗按实际变化量记账（库存 2 减 100 → 记 -1，不记 -100）
    actual_delta = after - before
    if actual_delta == 0:
        actual_delta = body.delta if body.delta > 0 else -1
    db.add(
        models.QuantityLog(
            item_id=item_id,
            house_id=house_id,
            delta=actual_delta,
            before=before,
            after=after,
            source=source,
            # v12 M2：流水归属实际操作者（历史行为 NULL 兼容）
            actor_id=user.id,
        )
    )
    # v1.14.0 S9：幂等快照与业务写同事务一次提交
    db.flush()
    if idem is not None:
        idempotency.save(
            db, user.id, idem_ep, idem, 200,
            schemas.ItemOut.model_validate(item).model_dump(mode="json"),
            request_body=body.model_dump(mode="json"),
        )
    db.commit()
    db.refresh(item)
    activity.log_activity(
        house_id, user.id, "qty_change", "item", item_name,
        activity.summary_qty_change(db, user.id, item_name, before, after, house_id),
        target_id=item_id,
        meta={"before": before, "after": after, "actor_id": user.id},
    )
    return item


@router.post("/fix-missing-categories", response_model=schemas.FixMissingCategoriesOut)
def fix_missing_categories(
    body: list[schemas.FixCategoryIn],
    user: models.User = Depends(get_current_user),
    # v1.13.10 第 12 项（v1137 §6.1 遗留）：客户端首载逐条 PUT 修复旧数据会打 N 次 HTTP，
    # 改为一次批量提交、单事务更新。
    db: Session = Depends(get_db_write),
):
    """批量补 category_id（旧数据 category 有值但 category_id 为空）。

    家庭作用域：本次提交的 item_id 必须同属一个家庭且当前用户在该家庭 editor+；
    他家 item_id 一律 403（不区分「不存在」与「不属于你」，避免存在性探测）。
    """
    if not body:
        return schemas.FixMissingCategoriesOut(fixed=0)
    ids = list({r.item_id for r in body})
    rows = db.query(models.Item).filter(models.Item.id.in_(ids)).all()
    by_id = {it.id: it for it in rows}
    if len(by_id) != len(ids):
        # 含不存在或他家的 id：统一 403，不泄露具体哪个 id 有问题
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="无权修复该物品")
    houses = {it.house_id for it in rows}
    if len(houses) != 1:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="只能修复同一家庭的物品")
    house_id = houses.pop()
    m = get_membership(db, user, house_id)
    if ROLE_ORDER.get(m.role, -1) < ROLE_ORDER["editor"]:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="没有编辑权限")
    # 分类必须存在（与 _validate_item_refs 同口径，防悬空引用落库）
    cat_ids = {r.category_id for r in body}
    known = {
        c[0]
        for c in db.query(models.Category.id).filter(models.Category.id.in_(cat_ids)).all()
    }
    if cat_ids - known:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="分类不存在")
    fixed = 0
    for r in body:
        it = by_id[r.item_id]
        if it.category_id != r.category_id:
            it.category_id = r.category_id
            it.modifier_id = user.id
            fixed += 1
    db.commit()
    return schemas.FixMissingCategoriesOut(fixed=fixed)


@router.get("/{item_id}/quantity-logs", response_model=list[schemas.QuantityLogOut])
def list_quantity_logs(
    item_id: str,
    limit: int = Query(50, ge=1, le=200),
    offset: int = Query(0, ge=0),
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """数量变更流水（新→旧）。"""
    item = _get_item_or_404(db, item_id)
    _gate_item(db, user, item)
    return (
        db.query(models.QuantityLog)
        .filter(models.QuantityLog.item_id == item_id)
        .order_by(models.QuantityLog.created_at.desc(), models.QuantityLog.id.desc())
        .offset(offset)
        .limit(limit)
        .all()
    )


@router.post("/{item_id}/move", response_model=schemas.ItemOut)
def move_item(
    item_id: str,
    body: schemas.MoveIn,
    expected_updated_at: str | None = Query(None, description="CAS：预期更新时间，不一致 409"),
    is_undo: bool = Query(False, description="撤销产生的反向移动"),
    user: models.User = Depends(get_current_user),
    # v1.13.10 第 8 项（T419）：跨家庭移动的借单/盘点闸是读-判-写，需读前持写锁
    db: Session = Depends(get_db_write),
):
    item = _get_item_or_404(db, item_id)
    _gate_item(db, user, item, min_role="editor")
    old_house_id = item.house_id  # v10：附件冗余归属同步用
    from_space = db.get(models.Space, item.space_id)
    from_name = from_space.name if from_space else None
    _parse_cas(expected_updated_at, item.updated_at)
    target = db.get(models.Space, body.space_id)
    if not target:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail=RESOURCE_NOT_FOUND_DETAIL
        )
    # v1.13.8 第 3 项（H-1）：目标家庭必须同成员且 editor+（不查则源家庭 editor
    # 可把物品移入他家空间）；同一用户自有双家庭的合法跨户移动仍保留（v10 语义）
    target_m = get_membership(db, user, target.house_id)
    if ROLE_ORDER.get(target_m.role, -1) < ROLE_ORDER["editor"]:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="没有编辑权限")
    if old_house_id != target.house_id:
        # v1.13.10 第 7 项（T418）：单件跨家庭移动与 spaces.move_space_house 同口径——
        # 有未归还借单或源家庭在盘点中时拒绝，否则借单/盘点悬在源家庭、借用人失权无法归还。
        active_loan = (
            db.query(models.ItemLoan.id)
            .filter(
                models.ItemLoan.status == "active",
                models.ItemLoan.item_id == item.id,
            )
            .first()
        )
        if active_loan:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="物品存在未归还借单，请先归还或取消借单后再转移家庭",
            )
        active_inv = (
            db.query(models.InventorySession.id)
            .filter(
                models.InventorySession.house_id == old_house_id,
                models.InventorySession.status == "active",
                models.InventorySession.space_id == item.space_id,
            )
            .first()
        )
        if active_inv:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="源家庭存在未完成的盘点任务，请先关闭盘点后再转移家庭",
            )
    current = db.get(models.Space, item.space_id)
    target_is_recycle = target.type == "recycle"
    current_is_recycle = current is not None and current.type == "recycle"
    # v1.14.0 S6 / 裁决 A：进回收站走统一 helper，且不自动取消借单（避免静默销账）
    if target_is_recycle and not current_is_recycle:
        move_item_to_recycle(db, item, user_id=user.id)
    else:
        if current_is_recycle and not target_is_recycle:
            # 移出回收站：清空记忆与软删时间，避免陈旧数据
            item.original_space_id = None
            item.original_house_id = None
            item.deleted_at = None
        elif (
            current is not None
            and current.type == "trash"
            and target.type not in ("recycle", "trash")
            and item.deleted_at is not None
        ):
            # v1.15.4 A1：移出垃圾桶同样清软删时间（数量归零入桶会写 deleted_at）
            item.original_space_id = None
            item.original_house_id = None
            item.deleted_at = None
        item.space_id = target.id
        item.house_id = target.house_id
    if old_house_id != target.house_id:
        # v10：附件冗余归属随物品跨家庭移动同步（文件按 uuid 落在 documents 目录，不搬盘）
        db.query(models.ItemDocument).filter(
            models.ItemDocument.item_id == item.id
        ).update({models.ItemDocument.house_id: target.house_id}, synchronize_session=False)
    item.modifier_id = user.id
    db.commit()
    db.refresh(item)
    house_id = item.house_id
    to_name = target.name
    if target_is_recycle and not current_is_recycle:
        action = "item_trash"
        summary = activity.summary_item_delete(db, user.id, item)
        meta = {"original_space_id": item.original_space_id}
    elif current_is_recycle and not target_is_recycle:
        action = "item_restore"
        summary = activity.summary_item_restore(db, user.id, item.name, to_name, house_id)
        meta = None
    else:
        action = "item_move"
        summary = activity.summary_item_move(db, user.id, item.name, from_name, to_name, house_id)
        meta = {"from_space_id": from_space.id if from_space else None, "to_space_id": target.id}
    if meta is None:
        meta = {}
    meta["actor_id"] = user.id
    activity.log_activity(
        house_id, user.id, action, "item", item.name, summary,
        target_id=item.id, meta=meta, is_undo=is_undo,
    )
    if old_house_id != target.house_id:
        # v1.13.13 第 2 项：跨家庭移动在源家庭补一条 item_move_out（独立事务，best-effort），
        # 此前源家庭完全无痕，事后查不出「谁把东西挪走了」。
        to_house = db.get(models.House, target.house_id)
        activity.log_activity(
            old_house_id, user.id, "item_move_out", "item", item.name,
            activity.summary_item_move_out(
                db, user.id, item.name, from_name,
                to_house.name if to_house else None, old_house_id,
            ),
            target_id=item.id,
            meta={
                "from_space_id": from_space.id if from_space else None,
                "to_space_id": target.id,
                "to_house_id": target.house_id,
                "actor_id": user.id,
            },
            is_undo=is_undo,
        )
    return item


@router.put("/{item_id}/attributes", response_model=list[schemas.ItemAttributeOut])
def replace_attributes(
    item_id: str,
    body: schemas.AttributesReplaceIn,
    expected_updated_at: str | None = Query(None, description="CAS：预期更新时间，不一致 409"),
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db_write),
):
    """merge-upsert 物品属性（P1-1，v1.13.0 C 批）。

    不再整表替换（旧实现 delete-all + re-insert 会抹掉并发另一设备写入的动态属性，
    如低库存阈值，属最高业务风险 P1-1）。新语义：
    - `value == ""` → 删除该键（客户端删键路径改传空值，§四.1）；
    - 其余 → 按 (item_id, attribute_id) upsert（不存在则插、存在则改）；
    - **不传的键保留**（旧客户端「不发键=保留」，不再整表替换，避免并发覆盖）。
    写事务（BEGIN IMMEDIATE）防并发覆盖（B1），样例同 delete_item（:468-476）。
    """
    item = _get_item_or_404(db, item_id)
    _gate_item(db, user, item, min_role="editor")
    # v1.13.13 第 1 项：属性写也要过 CAS；写成功同步 bump 父物品版本，
    # 否则 updated_at 不变，并发属性修改与后续编辑的 CAS 都感知不到。
    _parse_cas(expected_updated_at, item.updated_at)
    for attr in body.attributes:
        if attr.value == "":
            db.query(models.ItemAttribute).filter(
                models.ItemAttribute.item_id == item_id,
                models.ItemAttribute.attribute_id == attr.attribute_id,
            ).delete()
        else:
            row = (
                db.query(models.ItemAttribute)
                .filter(
                    models.ItemAttribute.item_id == item_id,
                    models.ItemAttribute.attribute_id == attr.attribute_id,
                )
                .first()
            )
            if row is None:
                db.add(models.ItemAttribute(item_id=item_id, attribute_id=attr.attribute_id, value=attr.value))
            else:
                row.value = attr.value
    if body.attributes:
        item.modifier_id = user.id
        item.updated_at = utc_now_naive()
    db.commit()
    return (
        db.query(models.ItemAttribute)
        .filter(models.ItemAttribute.item_id == item_id)
        .all()
    )


@router.get("/{item_id}/attributes", response_model=list[schemas.ItemAttributeOut])
def list_attributes(
    item_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    item = _get_item_or_404(db, item_id)
    _gate_item(db, user, item)
    return db.query(models.ItemAttribute).filter(models.ItemAttribute.item_id == item_id).all()


@router.delete("/{item_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_item(
    item_id: str,
    permanent: bool = Query(False, description="true=物理删除并清理图片；默认移入回收站"),
    expected_updated_at: str | None = Query(None, description="CAS：预期更新时间，不一致 409"),
    user: models.User = Depends(get_current_user),
    # v1.11.8 E1：写事务——「读 item → 判定 → 联动取消活跃借出 → commit」整段进写锁，
    # 防与归还流程并发时把 returned 覆盖回 cancelled（与批次一同构，最后一处同类窗口）。
    db: Session = Depends(get_db_write),
):
    item = _get_item_or_404(db, item_id)
    _gate_item(db, user, item, min_role="editor")
    # v1.13.13 第 1 项：删除前核对版本，避免「你删的是别人刚改过的那条」
    _parse_cas(expected_updated_at, item.updated_at)
    house_id = item.house_id
    item_name = item.name
    if not permanent:
        recycle = _special_space(db, house_id, "recycle")
        if recycle:
            # v1.14.0 S6 / 裁决 A：位置逻辑收敛到统一 helper；
            # v7 C7 既有「显式删除入口联动取消借用」保留，move_item/删空间不自动销账
            first_entry = move_item_to_recycle(db, item, user_id=user.id)
            if first_entry:
                cancel_active_loans_for_item(
                    db, item_id, item_name, user.id, "物品已移入回收站"
                )
            db.commit()
            if first_entry:
                summary = activity.summary_item_delete(db, user.id, item)
                activity.log_activity(
                    house_id, user.id, "item_trash", "item", item_name, summary,
                    target_id=item_id,
                    meta={"original_space_id": item.original_space_id, "actor_id": user.id},
                )
        return None
    # 物理删除：owner-only（决策 3——成员的删除永远只是进回收站，屋主永远能复原）
    m = (
        db.query(models.HouseMembership)
        .filter(
            models.HouseMembership.house_id == house_id,
            models.HouseMembership.user_id == user.id,
        )
        .first()
    )
    if m.role != "owner":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="只有屋主可以彻底删除，物品已在回收站中可随时恢复",
        )
    image_file = item.image_file
    ref_count = (
        db.query(models.Item)
        .filter(models.Item.image_file == image_file, models.Item.id != item.id)
        .count()
        + db.query(models.Space)
        .filter(models.Space.image_file == image_file)
        .count()
        # v1.13.11 第 4 项（M-3）：头像也引用三档图片（users.avatar_file 存原图文件名），
        # 旧版计数漏头像 → 物品永久删除会把仍在用的头像文件一起删掉
        + db.query(models.User)
        .filter(models.User.avatar_file == image_file)
        .count()
        if image_file
        else 0
    )
    # v7 C7：物理删除前取消活跃借用 + 通知（同一事务，失败整体回滚）
    cancel_active_loans_for_item(db, item_id, item_name, user.id, "物品已彻底删除")
    # v10：永久删除才清附件（软删/删空间保留）；先查文件名，commit 后删盘
    doc_files = [
        r[0]
        for r in db.query(models.ItemDocument.filename)
        .filter(models.ItemDocument.item_id == item_id)
        .all()
    ]
    db.query(models.ItemDocument).filter(models.ItemDocument.item_id == item_id).delete()
    db.delete(item)  # item_attributes 级联
    # 数量流水无 FK，手动清理避免孤儿
    db.query(models.QuantityLog).filter(models.QuantityLog.item_id == item_id).delete()
    db.commit()
    activity.log_activity(
        house_id, user.id, "item_delete", "item", item_name,
        activity.summary_item_permanent_delete(db, user.id, item_name, house_id),
        # v1.13.14 第 4 项：物理删除也记 target_id——GET /api/items/changes 以此为墓碑来源
        target_id=item_id,
    )
    if image_file and ref_count == 0:
        delete_image_files(image_file)
    if doc_files:
        for name in doc_files:
            try:
                (DOCUMENTS_DIR / name).unlink(missing_ok=True)
            except OSError:
                pass
    return None
