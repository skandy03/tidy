"""数据导出 / 导入（吸收 shounabao 模式）。

- GET /api/export?include_images=true：JSON 全量；含图时打 zip（manifest + 三档图片目录 + documents 附件目录）
- POST /api/import?dry_run=true：默认只预检——同一段代码跑完整流程后 rollback，
  只返回"会发生什么"；显式 dry_run=false 才真写。整个导入是一个事务，出错整体回滚。
  幂等：houses/spaces/items 按 id 识别已存在（复用不重建），重复导入不会翻倍。
"""
import io
import json
import logging
import zipfile
from pathlib import Path
from datetime import datetime

from fastapi import APIRouter, Depends, HTTPException, Query, UploadFile, status
from fastapi.responses import Response
from sqlalchemy.orm import Session

from .. import models
from ..database import DOCUMENTS_DIR, IMAGES_DIR, MEDIUM_DIR, THUMBS_DIR
from ..deps import get_current_user, get_db, user_house_ids, user_owned_house_ids
from ..money import to_cents, to_yuan
from ..timeutil import parse_legacy_or_z, to_date_string, to_iso_z, utc_now_z

router = APIRouter(prefix="/api", tags=["export"])
log = logging.getLogger("tidy.export")

# 时间规范化 C3（v1.10.0）：时间点字段导出 ISO8601 UTC Z，日历日期字段导出 YYYY-MM-DD。
# 所有列都是 SQLAlchemy DateTime，故用显式清单区分语义，不依赖列类型推断。
INSTANT_FIELDS = frozenset({
    "created_at", "updated_at", "joined_at", "expires_at", "used_at",
    # v8（S2）：盘点/借出时间点
    "loaned_at", "returned_at", "closed_at", "started_at", "completed_at", "checked_at",
})
CIVIL_DATE_FIELDS = frozenset({"production_date", "expire_date", "opened_date", "purchase_date"})
SCHEMA_VERSION = 5  # v1.13.8：+ quantity_logs 表 + 三档派生图完整往返
TIME_CONVENTION = "instant=utc_iso8601_z;civil_date=YYYY-MM-DD"

MAX_IMPORT_BYTES = 200 * 1024 * 1024  # 200MB（含图 zip 压缩后）
# F2 解压预算（纵深防御：压缩后 200MB 仍可能解开成 GB 级）：单条 / 累计 / 条目数
MAX_UNCOMPRESSED_PER_FILE = 100 * 1024 * 1024  # 单条解压上限 100MB
MAX_UNCOMPRESSED_TOTAL = 800 * 1024 * 1024  # 全部条目解压总量 800MB（v10：附件 3×20MB/件）
MAX_ZIP_ENTRIES = 12000  # v1.13.8 第 5 项：三档图片 × 4000 张（防目录膨胀）

# v1.13.8 第 9 项 9.1：仅这些表按家庭归属校验；全局字典表（categories/attributes 等）
# 在旧库夹具下可能带遗留 house_id 列，不得误判为跨家庭写入
HOUSE_SCOPED_TABLES = frozenset({
    "houses", "spaces", "items", "item_documents", "quantity_logs",
    "inventory_sessions", "inventory_assignments", "inventory_checks",
    "item_loans", "loan_lines", "loan_events", "item_attributes", "app_notifications",
})

# v8（S2，v7 C5）：新 6 表全进导出 → 10→16 张，保证备份往返完整可恢复。
# 顺序 = 父先子后（导入按此顺序插，外键依赖满足）。
TABLES = [
    ("houses", models.House),
    ("spaces", models.Space),
    ("items", models.Item),
    ("item_documents", models.ItemDocument),
    ("quantity_logs", models.QuantityLog),  # v1.13.8 第 5 项：备份恢复链含数量流水
    # house_barcode_config / house_ai_config 含 Key，永不进 export
    ("categories", models.Category),
    ("subcategories", models.Subcategory),
    ("tags", models.Tag),
    ("attributes", models.Attribute),
    ("category_attributes", models.CategoryAttribute),
    ("item_attributes", models.ItemAttribute),
    ("app_notifications", models.AppNotification),
    # A 组：盘点
    ("inventory_sessions", models.InventorySession),
    ("inventory_assignments", models.InventoryAssignment),
    ("inventory_checks", models.InventoryCheck),
    # B 组：借出
    ("item_loans", models.ItemLoan),
    ("loan_lines", models.LoanLine),
    ("loan_events", models.LoanEvent),
]

# 可直接 dump 的普通列（排除 relationship）。
# v2：时间点 → ISO8601 UTC Z；日历日期 → YYYY-MM-DD；其余原样（交给 default=str）。
def _row_dict(obj) -> dict:
    out = {}
    for c in obj.__table__.columns:
        v = getattr(obj, c.name)
        if c.name in INSTANT_FIELDS and isinstance(v, datetime):
            v = to_iso_z(v)
        elif c.name in CIVIL_DATE_FIELDS and isinstance(v, datetime):
            v = to_date_string(v)
        out[c.name] = v
    return out


def _coerce_dates(model, row: dict) -> dict:
    """导入时把 manifest 的时间字符串归一为库内 naive UTC。

    - v1 旧备份：naive UTC 串，原样保留墙钟值；
    - v2 新备份：ISO8601 Z / 带偏移，按真实时刻换算到 UTC；
    - 日历日期（YYYY-MM-DD）：不参与时区换算，按 UTC 零点解析回库。
    解析失败保留原值，让数据库报错走整体回滚。"""
    from sqlalchemy import DateTime

    out = dict(row)
    for c in model.__table__.columns:
        if isinstance(c.type, DateTime) and isinstance(out.get(c.name), str):
            raw = out[c.name]
            if c.name in CIVIL_DATE_FIELDS:
                # 日历日期优先不换算：YYYY-MM-DD → 当日 00:00（按 UTC 存）
                val = to_date_string(raw)
                out[c.name] = datetime.fromisoformat(val) if val else raw
            else:
                parsed = parse_legacy_or_z(raw)
                if parsed is not None:
                    out[c.name] = parsed
    return out


@router.get("/export")
def export_data(
    include_images: bool = Query(False, description="true=打 zip 连三档图片一起导出"),
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """owner-only（决策 4）：viewer/editor 一律禁止；dump 范围限定为我是屋主的家庭，
    不再是全表 dump——其他家庭的数据（含图片）不可见。"""
    owned = user_owned_house_ids(db, user.id)
    if not owned:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN, detail="只有屋主可以导出数据"
        )
    manifest = {
        "schema_version": SCHEMA_VERSION,
        "time_convention": TIME_CONVENTION,
        "exported_at": utc_now_z(),
        "tables": {},
    }
    # 按 house 归属限定范围的表。v8 新 6 表：sessions/assignments/loans 有 house_id 直接过滤；
    # checks/lines/events 无 house_id，先取所属父表 id 集再过滤（保证只导出我名下家庭的数据）。
    # v1.13.8 第 9 项 9.1（H-3）：全局表按 owned 家庭物品/本人过滤，阻断零前置 id 提权链
    owned_item_ids = [
        r[0] for r in db.query(models.Item.id).filter(models.Item.house_id.in_(owned)).all()
    ]
    owned_sentinel = owned_item_ids or [""]
    assignment_ids = [
        r[0]
        for r in db.query(models.InventoryAssignment.id)
        .filter(models.InventoryAssignment.house_id.in_(owned))
        .all()
    ]
    loan_ids = [
        r[0]
        for r in db.query(models.ItemLoan.id)
        .filter(models.ItemLoan.house_id.in_(owned))
        .all()
    ]
    house_scoped = {
        "houses": (models.House, models.House.id.in_(owned)),
        "spaces": (models.Space, models.Space.house_id.in_(owned)),
        "items": (models.Item, models.Item.house_id.in_(owned)),
        "item_documents": (models.ItemDocument, models.ItemDocument.house_id.in_(owned)),
        "quantity_logs": (models.QuantityLog, models.QuantityLog.house_id.in_(owned)),
        "inventory_sessions": (models.InventorySession, models.InventorySession.house_id.in_(owned)),
        "inventory_assignments": (
            models.InventoryAssignment, models.InventoryAssignment.house_id.in_(owned)
        ),
        "inventory_checks": (
            models.InventoryCheck,
            # 空集用空字符串哨兵：IN ('') 不匹配任何行，语义 = 导出零行
            models.InventoryCheck.assignment_id.in_(assignment_ids or [""]),
        ),
        "item_attributes": (
            models.ItemAttribute,
            models.ItemAttribute.item_id.in_(owned_sentinel),
        ),
        # v1.13.9 第 1 项（T439）：只导出本人的通知——旧条件 OR item_id 属于屋主家庭，
        # 会把同家庭其他成员的私有通知（标题/正文/已读态）交给屋主，违反通知 API 的
        # owner 隔离语义
        "app_notifications": (
            models.AppNotification,
            models.AppNotification.owner_id == user.id,
        ),
        "item_loans": (models.ItemLoan, models.ItemLoan.house_id.in_(owned)),
        "loan_lines": (
            models.LoanLine, models.LoanLine.loan_id.in_(loan_ids or [""])
        ),
        "loan_events": (
            models.LoanEvent, models.LoanEvent.loan_id.in_(loan_ids or [""])
        ),
    }
    allowed_stems: set[str] = set()
    for name, model in TABLES:
        if name in house_scoped:
            model, flt = house_scoped[name]
            rows = [_row_dict(o) for o in db.query(model).filter(flt).all()]
            if name == "items":
                # v12 M4：库内整数分 → 导出仍为「元」浮点（导出格式 SCHEMA_VERSION=5 不变，
                # 旧备份可无损恢复到 v12 库，§10.1-3）
                for r in rows:
                    r["price"] = to_yuan(r.get("price"))
            if name in ("spaces", "items"):
                for r in rows:
                    if r.get("image_file"):
                        stem = r["image_file"].rsplit(".", 1)[0]
                        allowed_stems.update({stem, f"{stem}_m", f"{stem}_t"})
            elif name == "item_documents":
                for r in rows:
                    if r.get("filename"):
                        allowed_stems.add(r["filename"].rsplit(".", 1)[0])
        else:
            rows = [_row_dict(o) for o in db.query(model).all()]
        manifest["tables"][name] = rows

    if not include_images:
        return Response(
            content=json.dumps(manifest, ensure_ascii=False, default=str).encode("utf-8"),
            media_type="application/json",
            headers={"Content-Disposition": "attachment; filename=tidy-export.json"},
        )

    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("manifest.json", json.dumps(manifest, ensure_ascii=False, default=str))
        for label, folder in (
            ("images", IMAGES_DIR), ("medium", MEDIUM_DIR),
            ("thumbs", THUMBS_DIR), ("documents", DOCUMENTS_DIR),
        ):
            for f in folder.iterdir():
                if f.is_file():
                    # 只打包我名下家庭的图片（按 stem 过滤，medium/thumb 派生名同 stem）。
                    # 注意不能用 `if allowed_stems and ...`：屋主名下无图片时 allowed_stems
                    # 为空集，旧写法会短路跳过过滤 → 把全 NAS 图片打包进导出包（跨家庭泄露）。
                    # 空集的正确语义 = 导出零图片。
                    if f.stem not in allowed_stems:
                        continue
                    try:
                        zf.write(f, f"{label}/{f.name}")
                    except OSError:
                        # GC 与导出并发时个别文件可能刚好消失；跳过即可，zip 仍完整
                        continue
    buf.seek(0)
    return Response(
        content=buf.getvalue(),
        media_type="application/zip",
        headers={"Content-Disposition": "attachment; filename=tidy-export.zip"},
    )


def _import_deny(detail: str) -> None:
    raise HTTPException(status_code=403, detail=detail)


def _require_parent(db: Session, model, rid, allowed_house_ids: set, label: str, *, dangling_ok: bool):
    """v1.13.9 第 1 项：父行归属校验——父行不存在按 dangling_ok 裁决，存在则 house 必须在允许集内。"""
    obj = db.get(model, rid) if rid else None
    if obj is None:
        if dangling_ok:
            return None
        _import_deny(f"导入数据引用了不存在的{label}，已拒绝")
    house = getattr(obj, "house_id", None)
    if house is not None and house not in allowed_house_ids:
        _import_deny(f"导入数据引用了非本人家庭的{label}，已拒绝")
    return obj


def _validate_import_refs(name: str, row: dict, db: Session, allowed_house_ids: set, trusted_item_ids: set) -> dict:
    """v1.13.9 第 1 项：导入引用列逐列验父行归属（清单 §三 PoC 全链路收口）。

    背景：无 house_id 列的子表（loan_lines/loan_events/inventory_checks）此前整行
    跳过归属校验，引用列（space_id/item_id/loan_id/assignment_id）也不验父行归属，
    可污染他家借单/盘点/流水或往他家物品挂附件。历史悬空引用（物品删除后保留的
    借单/盘点历史）按 dangling 放行，但只要目标行在库内存在就必须属于允许家庭。
    返回可能被改写后的 row（悬空通知 item_id 被清空，保留正文）。"""
    def check_item(rid):
        if not rid:
            return
        item = db.get(models.Item, rid)
        if item is not None and rid not in trusted_item_ids:
            _import_deny("导入数据引用了非本人家庭的物品，已拒绝")

    if name == "items":
        sid = row.get("space_id")
        if sid:
            _require_parent(db, models.Space, sid, allowed_house_ids, "空间", dangling_ok=False)
    elif name in ("item_documents", "quantity_logs"):
        check_item(row.get("item_id"))
    elif name == "app_notifications":
        iid = row.get("item_id")
        if iid:
            item = db.get(models.Item, iid)
            if item is not None and iid not in trusted_item_ids:
                _import_deny("导入通知引用了非本人家庭的物品，已拒绝")
            if item is None:
                row = dict(row, item_id=None)  # 悬空引用清空，保留通知正文
    elif name == "inventory_assignments":
        _require_parent(
            db, models.InventorySession, row.get("session_id"), allowed_house_ids, "盘点任务", dangling_ok=False
        )
        sid = row.get("space_id")
        if sid:
            _require_parent(db, models.Space, sid, allowed_house_ids, "空间", dangling_ok=True)
    elif name == "inventory_checks":
        asg = _require_parent(
            db, models.InventoryAssignment, row.get("assignment_id"), allowed_house_ids, "盘点分派", dangling_ok=False
        )
        if asg is not None and row.get("session_id") and row.get("session_id") != asg.session_id:
            _import_deny("导入盘点记录与分派任务不一致，已拒绝")
        check_item(row.get("item_id"))
    elif name == "item_loans":
        check_item(row.get("item_id"))
    elif name == "loan_lines":
        _require_parent(db, models.ItemLoan, row.get("loan_id"), allowed_house_ids, "借出单", dangling_ok=False)
        check_item(row.get("item_id"))
    elif name == "loan_events":
        _require_parent(db, models.ItemLoan, row.get("loan_id"), allowed_house_ids, "借出单", dangling_ok=False)
        lid = row.get("line_id")
        if lid:
            line = db.get(models.LoanLine, lid)
            if line is None or line.loan_id != row.get("loan_id"):
                _import_deny("导入借出事件引用了不匹配的明细行，已拒绝")
    return row


def _remap_dict_refs(row: dict, ref_columns: dict, remap: dict) -> dict:
    """v1.13.11 第 6 项：把包内字典 id 改写成库里实际复用的行 id（无变化则原样返回）。"""
    out = row
    for col, table in ref_columns.items():
        old = row.get(col)
        if not old:
            continue
        new = remap.get(table, {}).get(old)
        if new and new != old:
            out = dict(out, **{col: new})
    return out


def _apply_import(
    db: Session,
    manifest: dict,
    image_files: dict[str, bytes] | None,
    dry_run: bool = False,
    user: models.User | None = None,
) -> dict:
    """完整导入流程。调用方负责 dry_run 时 rollback / 正常时 commit。

    dry_run 只统计图片「将会写入」的数量，绝不实际落盘——否则 DB 回滚了，
    NAS 上的图片文件却已经残留。
    """
    created = {name: 0 for name, _ in TABLES}
    reused = {name: 0 for name, _ in TABLES}
    skipped = {name: 0 for name, _ in TABLES}
    # v1.13.11 第 6 项（M-11）：全局字典按**自然键**复用。
    # 换机器恢复时同名字典（分类/二级分类/标签/属性）id 不同：按主键查重查不到，
    # 插入又撞 name 唯一约束 → 整包 500。改为命中自然键即复用库里现存行，
    # 并把包内旧 id 重映射到现存 id（后续引用列随之改写，不留悬空引用）。
    DICT_NATURAL_KEYS = {
        "categories": ("name",),
        "subcategories": ("category_id", "name"),
        "tags": ("name",),
        "attributes": ("name",),
    }
    DICT_REF_COLUMNS = {
        "category_id": "categories",
        "default_category_id": "categories",
        "subcategory_id": "subcategories",
        "attribute_id": "attributes",
    }
    dict_remap: dict[str, dict[str, str]] = {}
    # v1.13.11 第 6 项：重映射必须在主循环之前先建好——items 在 TABLES 里排在
    # categories 之前，若等字典行处理时才登记「包内 id → 库里 id」，先导入的物品
    # 仍会留下悬空的 category_id/subcategory_id。字典表顺序按父先子后（二级分类
    # 依赖分类），与 TABLES 一致。
    for _dname in ("categories", "subcategories", "tags", "attributes"):
        _dmodel = dict(TABLES)[_dname]
        _natural = DICT_NATURAL_KEYS[_dname]
        for _drow in manifest.get("tables", {}).get(_dname) or []:
            if not isinstance(_drow, dict):
                continue
            _drow = _remap_dict_refs(_drow, DICT_REF_COLUMNS, dict_remap)
            if not all(_drow.get(k) is not None for k in _natural):
                continue
            _hit = (
                db.query(_dmodel)
                .filter(*[getattr(_dmodel, k) == _drow[k] for k in _natural])
                .first()
            )
            if _hit is not None and _drow.get("id") and _hit.id != _drow["id"]:
                dict_remap.setdefault(_dname, {})[_drow["id"]] = _hit.id
    # v1.13.8 第 9 项 9.1（H-4）：导入不得写入他人已有家庭；新建家庭随本次导入放行（零家庭恢复）
    owned_house_ids = set(user_owned_house_ids(db, user.id)) if user is not None else set()
    imported_house_ids = {
        r.get("id") for r in (manifest.get("tables", {}).get("houses") or [])
        if isinstance(r, dict) and r.get("id")
    }
    allowed_house_ids = owned_house_ids | imported_house_ids
    existing_house_ids = {r[0] for r in db.query(models.House.id).all()}
    new_house_ids = imported_house_ids - existing_house_ids
    allowed_house_ids = owned_house_ids | new_house_ids
    # v1.13.9 第 1 项（T450）：可信物品集合只认 DB 真实归属，不再信任 manifest 里
    # items 行的 house_id 声明——旧写法会把「伪造 id=他家物品、house_id=自家」的
    # items 行直接收入白名单，配合 reuse 短路（不比较现存行归属）绕过属性闸。
    # 本次导入新建的物品在插入时动态加入集合（items 表先于所有引用表处理）。
    trusted_item_ids: set[str] = {
        r[0] for r in db.query(models.Item.id)
        .filter(models.Item.house_id.in_(list(owned_house_ids) or [""])).all()
    }
    # 本人屋主家庭当前已引用的 stem：允许幂等回导覆写自己家的图，但绝不覆盖他家文件
    owned_existing_stems: set[str] = {
        v.rsplit(".", 1)[0]
        for (v,) in db.query(models.Item.image_file)
        .filter(models.Item.house_id.in_(list(owned_house_ids) or [""])).all()
        if v
    } | {
        v.rsplit(".", 1)[0]
        for (v,) in db.query(models.ItemDocument.filename)
        .filter(models.ItemDocument.house_id.in_(list(owned_house_ids) or [""])).all()
        if v
    }
    allowed_stems: set[str] = set()
    for rows in (manifest.get("tables", {}).get(name) or [] for name, _ in TABLES):
        for row in rows:
            if not isinstance(row, dict):
                continue
            for key in ("image_file", "filename"):
                v = row.get(key)
                if isinstance(v, str) and v:
                    stem = v.rsplit(".", 1)[0]
                    allowed_stems.update({stem, f"{stem}_m", f"{stem}_t"})

    for name, model in TABLES:
        rows = manifest.get("tables", {}).get(name) or []
        # 主键列名（支持复合主键，如 item_attributes / category_attributes，没有 id 列）
        pk_names = [c.name for c in model.__table__.primary_key.columns]
        for row in rows:
            # 清掉不属于表结构的键；审计字段（创建/修改人）不信任导入数据，
            # 由服务端统一覆写为当前操作用户——防止导入文件伪造身份
            cols = {c.name for c in model.__table__.columns}
            row = _remap_dict_refs(row, DICT_REF_COLUMNS, dict_remap)
            if name == "items" and "price" in cols:
                # v12 M4：导出/旧 v5 备份里的 price 都是「元」浮点，入库转整数分
                row = dict(row, price=to_cents(row.get("price")))
            hid = row.get("house_id")
            if user is not None:
                # v1.13.8 第 9 项 9.1 / 第 5 项：归属闸必须在 reuse 短路之前，
                # 否则零家庭用户导入他人备份会静默复用他家行而不报错
                if name in HOUSE_SCOPED_TABLES and "house_id" in cols and hid is not None and hid not in allowed_house_ids:
                    raise HTTPException(status_code=403, detail="导入数据包含非本人屋主家庭，已拒绝")
                # v1.13.9 第 1 项：引用列逐列验父行归属（无 house_id 子表在此收口）
                row = _validate_import_refs(name, row, db, allowed_house_ids, trusted_item_ids)
                if model is models.ItemAttribute and row.get("item_id") not in trusted_item_ids:
                    raise HTTPException(status_code=403, detail="导入属性包含非本人家庭物品，已拒绝")
                if "owner_id" in cols:
                    row = dict(row, owner_id=user.id)
                if "actor_user_id" in cols:
                    row = dict(row, actor_user_id=user.id)
            # 复合主键缺任一列无法安全插入（会产生 NULL 主键），跳过并计数
            if len(pk_names) > 1 and any(row.get(n) is None for n in pk_names):
                skipped[name] += 1
                continue
            # 按主键查重：已存在则 reuse，不重复插入
            if pk_names and all(row.get(n) is not None for n in pk_names):
                existing = (
                    db.query(model)
                    .filter(*[getattr(model, n) == row[n] for n in pk_names])
                    .first()
                )
                if existing is not None:
                    # v1.13.9 第 1 项（T450）：reuse 短路必须比对现存行真实归属——
                    # 伪造自家 house_id 复用他家行的老路在此关死
                    if name in HOUSE_SCOPED_TABLES and "house_id" in cols and hid is not None:
                        if getattr(existing, "house_id", hid) != hid:
                            raise HTTPException(
                                status_code=403,
                                detail="导入数据与已有记录家庭归属冲突，已拒绝",
                            )
                    reused[name] += 1
                    continue
            # 字典表：主键未命中时按自然键查重，命中即复用（不覆盖库里现值）
            natural = DICT_NATURAL_KEYS.get(name)
            if natural and all(row.get(k) is not None for k in natural):
                hit = (
                    db.query(model)
                    .filter(*[getattr(model, k) == row[k] for k in natural])
                    .first()
                )
                if hit is not None:
                    if row.get("id") and hit.id != row["id"]:
                        dict_remap.setdefault(name, {})[row["id"]] = hit.id
                    reused[name] += 1
                    continue
            payload = {
                k: v for k, v in row.items()
                if k in cols and k not in ("creator_id", "modifier_id")
            }
            payload = _coerce_dates(model, payload)
            if user is not None and "creator_id" in cols:
                payload["creator_id"] = user.id
                if "modifier_id" in cols:
                    payload["modifier_id"] = user.id
            obj = model(**payload)
            db.add(obj)
            created[name] += 1
            if model is models.Item:
                # v1.13.9 第 1 项（T450）：本次新建的物品立即进入可信集合，
                # 供后续 item_attributes / 通知 / 借单等引用表校验
                trusted_item_ids.add(obj.id)
            # 导入的家庭同步补 owner membership（防隐形家庭：list_houses 按 membership 过滤）
            if model is models.House and user is not None:
                db.add(
                    models.HouseMembership(
                        house_id=obj.id,
                        user_id=user.id,
                        role="owner",
                        display_name=user.nickname or user.username,
                    )
                )
        # 每张表插完立即 flush（v8 S2 关键）：TABLES 是「父先子后」顺序，但
        # inventory_* / loan_* 六表之间**没有 relationship**，SQLAlchemy 单位工作在
        # 单事务里批量 add 时不按 FK 拓扑排序——inventory_assignments 会先于
        # inventory_sessions 被 flush，撞 FOREIGN KEY。逐表 flush 让顺序回到 TABLES 定义序。
        db.flush()

    written_images, pending_writes = _plan_import_images(
        manifest, image_files, allowed_stems, owned_existing_stems, dry_run
    )

    totals = {name: len(manifest.get("tables", {}).get(name) or []) for name, _ in TABLES}
    return {
        "created": created,
        "reused": reused,
        "skipped": skipped,
        "totals": totals,
        "images_written": written_images,
        "_pending_image_writes": pending_writes,
    }


def _read_zip_entries(zf, infos) -> dict[str, bytes]:
    """逐条流式读取 zip 条目，按实际解压字节复核预算（v1.14.0 S4）。"""
    actual_total = 0
    payload: dict[str, bytes] = {}
    for info in infos:
        with zf.open(info, "r") as src:
            buf = bytearray()
            while True:
                part = src.read(64 * 1024)
                if not part:
                    break
                buf.extend(part)
                actual_total += len(part)
                if (
                    actual_total > MAX_UNCOMPRESSED_TOTAL
                    or len(buf) > MAX_UNCOMPRESSED_PER_FILE
                ):
                    raise HTTPException(
                        status_code=400,
                        detail="zip 解压后总量超过 800MB，请拆分后再导入",
                    )
        payload[info.filename] = bytes(buf)
    return payload


def _plan_import_images(
    manifest: dict, image_files: dict[str, bytes] | None,
    allowed_stems: set[str], owned_existing_stems: set[str], dry_run: bool,
) -> tuple[int, list[tuple[Path, bytes]]]:
    """校验并规划 zip 图片落盘；v1.14.0 S4：真实 write_bytes 延后到 db.commit() 之后。"""
    import re

    written_images = 0
    pending: list[tuple[Path, bytes]] = []
    if image_files:
        safe_re = re.compile(r"^[\w.\-]+$")
        for filename, content in image_files.items():
            for label, folder in (
                ("images/", IMAGES_DIR), ("medium/", MEDIUM_DIR),
                ("thumbs/", THUMBS_DIR), ("documents/", DOCUMENTS_DIR),
            ):
                if not filename.startswith(label):
                    continue
                rel = filename[len(label):]
                if not safe_re.match(rel) or ".." in rel or "/" in rel or "\\" in rel:
                    break
                # 9.1：仅写 manifest 实际引用的 stem，且绝不覆盖已有文件
                stem = rel.rsplit(".", 1)[0]
                base = stem[:-2] if stem.endswith(("_m", "_t")) else stem
                if stem not in allowed_stems and base not in allowed_stems:
                    break
                if (folder / rel).exists() and base not in owned_existing_stems:
                    break
                if not dry_run:
                    pending.append((folder / rel, content))
                written_images += 1
                break
    return written_images, pending


def _safe_import_error_summary(exc: BaseException) -> str:
    """v1.13.13 第 12 项（3-C.7）：导入异常的安全摘要。

    只输出异常类名链（最多 4 层）与 SQL 首个关键字；**绝不输出 str(exc)/params/原始行值**——
    SQLAlchemy 的 StatementError/IntegrityError 文本会带绑定参数（即用户导入的原始内容），
    旧实现 `logging.exception` 会把参数连同堆栈一起写进服务端日志。
    """
    names: list[str] = []
    seen: set[int] = set()
    cur: BaseException | None = exc
    while cur is not None and id(cur) not in seen and len(names) < 4:
        seen.add(id(cur))
        names.append(type(cur).__name__)
        cur = cur.__cause__ or cur.__context__
    summary = " <- ".join(names) or type(exc).__name__
    stmt = getattr(exc, "statement", None)
    if isinstance(stmt, str):
        parts = stmt.strip().split(None, 1)
        if parts and parts[0].isalpha() and len(parts[0]) <= 12:
            summary = f"{summary} [sql={parts[0].upper()}]"
    return summary


@router.post("/import")
async def import_data(
    file: UploadFile,
    dry_run: bool = Query(True, description="true=只预检并回滚；要真写请显式传 false"),
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """导入仅屋主可用；v1.13.8 第 5 项允许「已注册且无任何家庭资格」的用户恢复导入
    （House 行随导入自动补 owner membership，避免恢复死胡同）。
    已是他人家庭的 viewer/editor 仍禁止导入；行级家庭归属闸由 _apply_import 统一执行。"""
    if not user_owned_house_ids(db, user.id) and user_house_ids(db, user.id):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN, detail="只有屋主可以导入数据"
        )
    # v1.14.0 S4：按流分块读并限长，不 await file.read() 全量入内存
    raw = bytearray()
    while True:
        chunk = await file.read(1024 * 1024)
        if not chunk:
            break
        raw.extend(chunk)
        if len(raw) > MAX_IMPORT_BYTES:
            raise HTTPException(status_code=413, detail="文件超过 200MB，请拆分后再导入")
    raw = bytes(raw)
    if not raw.strip():
        raise HTTPException(status_code=400, detail="文件是空的")

    name = (file.filename or "").lower()
    manifest, image_files = None, None

    if name.endswith(".zip") or raw[:2] == b"PK":
        try:
            with zipfile.ZipFile(io.BytesIO(raw)) as zf:
                infos = zf.infolist()
                # F2 三重预算：条目数 / 单条解压 / 累计解压，超限统一 400 中文文案。
                if len(infos) > MAX_ZIP_ENTRIES:
                    raise HTTPException(
                        status_code=400,
                        detail=f"zip 条目数超过 {MAX_ZIP_ENTRIES}，请拆分后再导入",
                    )
                total = 0
                for info in infos:
                    if info.file_size > MAX_UNCOMPRESSED_PER_FILE:
                        raise HTTPException(
                            status_code=400,
                            detail=f"zip 中单个文件解压后超过 100MB：{info.filename}",
                        )
                    total += info.file_size
                    if total > MAX_UNCOMPRESSED_TOTAL:
                        raise HTTPException(
                            status_code=400,
                            detail="zip 解压后总量超过 800MB，请拆分后再导入",
                        )
                # v1.14.0 S4：逐条流式读取，以实际解压字节复核预算（不信任 header 里的 file_size）
                payload = _read_zip_entries(zf, infos)
                manifest = json.loads(payload.pop("manifest.json"))
                image_files = {
                    name: data for name, data in payload.items()
                    if name.startswith(("images/", "medium/", "thumbs/", "documents/"))
                }
        except (zipfile.BadZipFile, KeyError, json.JSONDecodeError):
            raise HTTPException(status_code=400, detail="zip 里缺少有效的 manifest.json")
    else:
        try:
            manifest = json.loads(raw)
        except json.JSONDecodeError:
            raise HTTPException(status_code=400, detail="无法解析的文件：需要 JSON 或含 manifest.json 的 zip")

    if not isinstance(manifest, dict) or "tables" not in manifest:
        raise HTTPException(status_code=400, detail="manifest.json 缺少 tables 字段")

    # v1.13.11 第 6 项（M-11）：版本闸——备份包格式比服务端新时直接拒绝。
    # 半兼容导入会把新字段静默丢掉，宁可让用户先升级服务端。
    # 注意这里比的是「备份包格式版本」（本文件 SCHEMA_VERSION，当前 5），
    # 与 migrations.py 的 DB schema 版本（11）不是同一个号。
    manifest_version = manifest.get("schema_version")
    try:
        manifest_version_int = int(manifest_version) if manifest_version is not None else None
    except (TypeError, ValueError):
        manifest_version_int = None
    if manifest_version_int is not None and manifest_version_int > SCHEMA_VERSION:
        raise HTTPException(
            status_code=400,
            detail=f"备份版本过新（v{manifest_version_int}），请升级服务端后再导入",
        )

    try:
        report = _apply_import(db, manifest, image_files, dry_run=dry_run, user=user)
        if dry_run:
            db.rollback()  # 预览：什么都没写进去
        else:
            db.commit()
            # v1.14.0 S4：图片落盘必须在 DB 事务提交之后，避免导入回滚但文件已落盘
            for path, content in report.pop("_pending_image_writes", []):
                path.write_bytes(content)
            # 批量导入合并为 1 条动态（决策 7 噪音控制：一次导入 = 1 条，summary 含件数）
            items_count = report["created"].get("items", 0)
            if items_count:
                from ..services import activity as activity_svc

                for h in manifest.get("tables", {}).get("houses") or []:
                    hid = h.get("id")
                    house = db.get(models.House, hid) if hid else None
                    if house and hid in user_owned_house_ids(db, user.id):
                        activity_svc.log_activity(
                            hid, user.id, "ai_batch_import", "house", house.name,
                            activity_svc.summary_batch_import(db, user.id, house.name, items_count, hid),
                        )
    except HTTPException:
        db.rollback()
        raise
    except Exception as exc:
        db.rollback()
        # 异常原文只进服务端日志，不回传客户端（防内部信息泄露）。
        # v1.13.13 第 12 项（3-C.7）：日志脱敏——只记异常类型 + 安全摘要，不再 logging.exception
        # 整段堆栈（StatementError 文本带绑定参数，会把用户导入的原始行值打进日志）。
        log.error("import failed, rolled back: %s", _safe_import_error_summary(exc))
        raise HTTPException(status_code=400, detail="导入失败已回滚，详情见服务端日志")

    report.pop("_pending_image_writes", None)
    fmt = "zip" if image_files is not None else "json"
    return {
        "ok": True,
        "dry_run": dry_run,
        "file": file.filename,
        "format": fmt,
        **report,
    }
