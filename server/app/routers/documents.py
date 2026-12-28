"""物品文档附件（v10）：原样直存、每件 ≤3 个、单文件 ≤20MB。

- 只做魔数白名单校验（jpeg/png/webp/pdf），不经过 Pillow、不重编码、不生成派生、不剥 EXIF；
- 落盘名 uuid4 + 真实后缀（不信任客户端原名）；展示名 display_name（可改）只存库；
- 权限：列表/下载 viewer 可读；上传/重命名/删除 editor+；house_id 从物品反查过 membership；
- 不进图片三档链路；GC/导出另行扩展（见 image_gc.py、export.py）。
"""
import io
import logging
import os
import re
import uuid

from fastapi import APIRouter, Depends, File, Form, HTTPException, UploadFile, status
from fastapi.responses import FileResponse
from PIL import Image, UnidentifiedImageError
from sqlalchemy.orm import Session

from .. import models, schemas
from ..database import DOCUMENTS_DIR, SessionLocal
from ..deps import (
    RESOURCE_NOT_FOUND_DETAIL,
    ROLE_ORDER,
    get_current_user,
    get_db,
    get_db_write,
    get_membership,
)
from ..services.archive_guard import ensure_not_archived

router = APIRouter(prefix="/api", tags=["documents"])
logger = logging.getLogger(__name__)

MAX_DOCUMENT_BYTES = 20 * 1024 * 1024  # 20MB（不动 images.MAX_UPLOAD_BYTES 的 10MB）
MAX_DOCS_PER_ITEM = 3

# 魔数 → (mime, 后缀)。只验文件头，不换字节：附件要求"原样直存"。
_MAGIC = (
    (b"\xff\xd8\xff", "image/jpeg", ".jpg"),
    (b"\x89PNG\r\n\x1a\n", "image/png", ".png"),
    (b"%PDF-", "application/pdf", ".pdf"),
)


def _detect(data: bytes) -> tuple[str, str] | None:
    if len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp", ".webp"
    for sig, mime, ext in _MAGIC:
        if data.startswith(sig):
            return mime, ext
    return None


_BAD_NAME = re.compile(r'[\x00-\x1f\x7f/\\:*?"<>|]')


def _clean_name(raw: str, *, max_len: int = 100) -> str:
    """清掉路径保留字符与控制字符并截断；不做重名去冲突（展示名可重复）。"""
    return _BAD_NAME.sub("", (raw or "").strip())[:max_len].strip()


def _get_item_gated(db: Session, user: models.User, item_id: str, min_role: str) -> models.Item:
    item = db.get(models.Item, item_id)
    if not item:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=RESOURCE_NOT_FOUND_DETAIL)
    m = get_membership(db, user, item.house_id)  # 非成员 404（不透露存在性）
    if ROLE_ORDER.get(m.role, -1) < ROLE_ORDER[min_role]:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="没有编辑权限")
    return item


def _get_doc_gated(db: Session, user: models.User, doc_id: str, min_role: str) -> models.ItemDocument:
    doc = db.get(models.ItemDocument, doc_id)
    if not doc:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="附件不存在")
    try:
        m = get_membership(db, user, doc.house_id)
    except HTTPException:
        # 跨家庭：按不存在处理，不透露 doc 是否存在
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="附件不存在")
    if ROLE_ORDER.get(m.role, -1) < ROLE_ORDER[min_role]:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="没有编辑权限")
    return doc


@router.post("/items/{item_id}/documents", response_model=schemas.DocumentOut, status_code=status.HTTP_201_CREATED)
async def upload_document(
    item_id: str,
    file: UploadFile = File(...),
    display_name: str | None = Form(None),
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db_write),
):
    # P2-3（v1.13.0 B 批）：count→校验→写盘→commit 整段进 get_db_write（BEGIN IMMEDIATE 写事务）。
    # 并发上传在 count 处串行化（首个 commit 后第二个才 count），保证 ≤MAX_DOCS_PER_ITEM 不被并发击穿；
    # 样例同 items.py:468-476 delete_item（弱模型照抄）。
    item = _get_item_gated(db, user, item_id, "editor")
    # v1.13.13 第 9 项（A2）：回收站/垃圾桶物品只读——禁止上传附件（pending 待整理仍可传）
    ensure_not_archived(db, item, "上传附件")
    count = (
        db.query(models.ItemDocument)
        .filter(models.ItemDocument.item_id == item.id)
        .count()
    )
    if count >= MAX_DOCS_PER_ITEM:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="每件物品最多 3 个附件")

    data = await file.read(MAX_DOCUMENT_BYTES + 1)
    if len(data) > MAX_DOCUMENT_BYTES:
        raise HTTPException(status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE, detail="附件超过 20MB")
    if not data:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="文件为空")
    detected = _detect(data)
    # v1.13.8 第 9 项 9.6：附件通道不得绕过照片通道的 EXIF GPS 隐私闸
    if detected and detected[0].startswith("image/"):
        try:
            with Image.open(io.BytesIO(data)) as im:
                exif = im.getexif()
                if 34853 in exif:  # GPSInfo IFD
                    raise HTTPException(
                        status_code=status.HTTP_400_BAD_REQUEST,
                        detail="附件含 GPS 定位信息，请改用照片通道（可剥离 EXIF）或先清除定位后上传",
                    )
        except (UnidentifiedImageError, OSError, ValueError):
            pass  # 损坏/无 EXIF 图片仍按魔数白名单原样直存
    if detected is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="仅支持 JPEG/PNG/WebP 图片或 PDF 附件",
        )
    mime, ext = detected

    # 展示名：显式传空/非法清洗后为空 → 400；未传则取原名去扩展名，清后为空存 NULL
    original = os.path.basename((file.filename or "未命名").replace("\\", "/"))[:255] or "未命名"
    if display_name is not None:
        disp = _clean_name(display_name)
        if not disp:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="附件名不能为空（1~100 字符）")
        disp_db: str | None = disp
    else:
        disp_db = _clean_name(os.path.splitext(original)[0]) or None

    stem = str(uuid.uuid4())
    fname = f"{stem}{ext}"
    path = DOCUMENTS_DIR / fname
    # v1.13.7：先写同盘 .tmp 临时文件，db.commit() 成功后 os.replace 原子改名为正式文件；
    # 异常时 rollback + 清理临时文件。.tmp 不匹配 _GC_NAME，不会被 GC 当成 uuid 文件误扫。
    tmp_path = DOCUMENTS_DIR / f".{stem}{ext}.tmp"
    tmp_path.write_bytes(data)

    doc = models.ItemDocument(
        id=stem,
        item_id=item.id,
        house_id=item.house_id,
        filename=fname,
        original_name=original,
        display_name=disp_db,
        mime=mime,
        size=len(data),
        uploaded_by=user.id,
    )
    try:
        db.add(doc)
        db.commit()
        db.refresh(doc)
    except Exception:
        db.rollback()
        tmp_path.unlink(missing_ok=True)
        raise
    try:
        os.replace(tmp_path, path)
    except Exception:
        # v1.13.10 第 9 项（T451）：commit 成功但 replace 失败时，rollback 撤不掉已提交行，
        # 会留下「有记录无文件」的附件并白占每件 3 个名额。用**独立事务**删行补偿
        # （原 session 已提交/不可用），补偿失败只记 warning，不掩盖原始异常。
        tmp_path.unlink(missing_ok=True)
        try:
            with SessionLocal() as comp:
                comp.query(models.ItemDocument).filter(
                    models.ItemDocument.id == stem
                ).delete(synchronize_session=False)
                comp.commit()
        except Exception:  # pragma: no cover - 仅兜底日志
            logger.warning("附件落盘失败后补偿删行失败 doc_id=%s", stem, exc_info=True)
        raise
    return doc


@router.get("/items/{item_id}/documents", response_model=list[schemas.DocumentOut])
def list_documents(
    item_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    item = _get_item_gated(db, user, item_id, "viewer")
    return (
        db.query(models.ItemDocument)
        .filter(models.ItemDocument.item_id == item.id)
        .order_by(models.ItemDocument.created_at.asc(), models.ItemDocument.id.asc())
        .all()
    )


@router.get("/documents/{doc_id}")
def download_document(
    doc_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    doc = _get_doc_gated(db, user, doc_id, "viewer")
    path = DOCUMENTS_DIR / doc.filename
    if not path.is_file():
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="附件文件不存在")
    # Starlette 自动按 RFC 5987 编码中文 display_name，不要手写 Content-Disposition
    # v1.13.7：PDF 强制走下载（attachment），图片附件保持默认 inline 预览
    is_pdf = path.suffix.lower() == ".pdf"
    filename = doc.display_name or doc.original_name
    if "." not in os.path.basename(filename):
        ext_by_mime = {
            "image/jpeg": ".jpg", "image/png": ".png", "image/webp": ".webp",
            "application/pdf": ".pdf",
        }
        filename = f"{filename}{ext_by_mime.get(doc.mime, path.suffix)}"
    return FileResponse(
        path,
        media_type=doc.mime,
        filename=filename,
        content_disposition_type="attachment" if is_pdf else "inline",
        headers={"X-Content-Type-Options": "nosniff"},
    )


@router.patch("/documents/{doc_id}", response_model=schemas.DocumentOut)
def rename_document(
    doc_id: str,
    body: schemas.DocumentRenameIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    doc = _get_doc_gated(db, user, doc_id, "editor")
    raw = body.display_name
    if raw is None or not raw.strip():
        doc.display_name = None  # 清除，回落 original_name
    else:
        name = _clean_name(raw)
        if not name:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="附件名不能为空（1~100 字符）")
        doc.display_name = name
    db.commit()
    db.refresh(doc)
    return doc


@router.delete("/documents/{doc_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_document(
    doc_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    doc = _get_doc_gated(db, user, doc_id, "editor")
    fname = doc.filename
    db.delete(doc)
    db.commit()  # 先库后盘，避免库删失败文件已没
    (DOCUMENTS_DIR / fname).unlink(missing_ok=True)
    return None
