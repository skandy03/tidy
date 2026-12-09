"""数据导出 / 导入（吸收 shounabao 模式）。

- GET /api/export?include_images=true：JSON 全量；含图时打 zip（manifest + 三档图片目录）
- POST /api/import?dry_run=true：默认只预检——同一段代码跑完整流程后 rollback，
  只返回"会发生什么"；显式 dry_run=false 才真写。整个导入是一个事务，出错整体回滚。
  幂等：houses/spaces/items 按 id 识别已存在（复用不重建），重复导入不会翻倍。
"""
import io
import json
import logging
import zipfile
from datetime import datetime

from fastapi import APIRouter, Depends, HTTPException, Query, UploadFile
from fastapi.responses import Response
from sqlalchemy.orm import Session

from .. import models
from ..database import IMAGES_DIR, MEDIUM_DIR, THUMBS_DIR
from ..deps import get_current_user, get_db

router = APIRouter(prefix="/api", tags=["export"])

MAX_IMPORT_BYTES = 200 * 1024 * 1024  # 200MB（含图 zip）

TABLES = [
    ("houses", models.House),
    ("spaces", models.Space),
    ("items", models.Item),
    ("categories", models.Category),
    ("subcategories", models.Subcategory),
    ("tags", models.Tag),
    ("attributes", models.Attribute),
    ("category_attributes", models.CategoryAttribute),
    ("item_attributes", models.ItemAttribute),
    ("app_notifications", models.AppNotification),
]

# 可直接 dump 的普通列（排除 relationship）
def _row_dict(obj) -> dict:
    return {
        c.name: getattr(obj, c.name)
        for c in obj.__table__.columns
    }


def _coerce_dates(model, row: dict) -> dict:
    """客户端生成的 manifest（CSV 导入转换）日期是 ISO 字符串；
    SQLite DateTime 列只认 datetime 对象，这里统一解析。
    解析失败保留原值，让数据库报错走整体回滚。"""
    from sqlalchemy import DateTime

    out = dict(row)
    for c in model.__table__.columns:
        if isinstance(c.type, DateTime) and isinstance(out.get(c.name), str):
            try:
                out[c.name] = datetime.fromisoformat(out[c.name])
            except ValueError:
                pass
    return out


@router.get("/export")
def export_data(
    include_images: bool = Query(False, description="true=打 zip 连三档图片一起导出"),
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    manifest = {"schema_version": 1, "exported_at": datetime.now().isoformat(), "tables": {}}
    for name, model in TABLES:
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
        for label, folder in (("images", IMAGES_DIR), ("medium", MEDIUM_DIR), ("thumbs", THUMBS_DIR)):
            for f in folder.iterdir():
                if f.is_file():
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

    for name, model in TABLES:
        rows = manifest.get("tables", {}).get(name) or []
        # 主键列名（支持复合主键，如 item_attributes / category_attributes，没有 id 列）
        pk_names = [c.name for c in model.__table__.primary_key.columns]
        for row in rows:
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
                    reused[name] += 1
                    continue
            # 清掉不属于表结构的键；审计字段（创建/修改人）不信任导入数据，
            # 由服务端统一覆写为当前操作用户——防止导入文件伪造身份
            cols = {c.name for c in model.__table__.columns}
            payload = {
                k: v for k, v in row.items()
                if k in cols and k not in ("creator_id", "modifier_id")
            }
            payload = _coerce_dates(model, payload)
            if user is not None and "creator_id" in cols:
                payload["creator_id"] = user.id
                if "modifier_id" in cols:
                    payload["modifier_id"] = user.id
            db.add(model(**payload))
            created[name] += 1

    # 图片落盘（zip 导入时）；dry_run 只统计不写盘
    written_images = 0
    if image_files:
        import re

        safe_re = re.compile(r"^[\w.\-]+$")
        for filename, content in image_files.items():
            for label, folder in (("images/", IMAGES_DIR), ("medium/", MEDIUM_DIR), ("thumbs/", THUMBS_DIR)):
                if not filename.startswith(label):
                    continue
                # 安全检查只针对去掉目录前缀后的文件名：
                # 整名含 "images/" 中的 "/" 会让旧代码把每张图都跳过。
                rel = filename[len(label):]
                if not safe_re.match(rel) or ".." in rel or "/" in rel or "\\" in rel:
                    break
                if not dry_run:
                    (folder / rel).write_bytes(content)
                written_images += 1
                break

    totals = {name: len(manifest.get("tables", {}).get(name) or []) for name, _ in TABLES}
    return {
        "created": created,
        "reused": reused,
        "skipped": skipped,
        "totals": totals,
        "images_written": written_images,
    }


@router.post("/import")
async def import_data(
    file: UploadFile,
    dry_run: bool = Query(True, description="true=只预检并回滚；要真写请显式传 false"),
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    raw = await file.read()
    if len(raw) > MAX_IMPORT_BYTES:
        raise HTTPException(status_code=413, detail="文件超过 200MB，请拆分后再导入")
    if not raw.strip():
        raise HTTPException(status_code=400, detail="文件是空的")

    name = (file.filename or "").lower()
    manifest, image_files = None, None

    if name.endswith(".zip") or raw[:2] == b"PK":
        try:
            with zipfile.ZipFile(io.BytesIO(raw)) as zf:
                manifest = json.loads(zf.read("manifest.json"))
                image_files = {
                    info.filename: zf.read(info.filename)
                    for info in zf.infolist()
                    if info.filename.startswith(("images/", "medium/", "thumbs/"))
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

    try:
        report = _apply_import(db, manifest, image_files, dry_run=dry_run, user=user)
        if dry_run:
            db.rollback()  # 预览：什么都没写进去
        else:
            db.commit()
    except HTTPException:
        db.rollback()
        raise
    except Exception:
        db.rollback()
        # 异常原文只进服务端日志，不回传客户端（防内部信息泄露）
        logging.exception("import failed, rolled back")
        raise HTTPException(status_code=400, detail="导入失败已回滚，详情见服务端日志")

    fmt = "zip" if image_files is not None else "json"
    return {
        "ok": True,
        "dry_run": dry_run,
        "file": file.filename,
        "format": fmt,
        **report,
    }
