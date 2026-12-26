"""图片路由：上传（服务端生成三档）/ 读取（带鉴权）。

- 上传 ≤10MB（超限 413）；文件名服务端 uuid4 生成
- 三档统一 WebP：原图 WebP q88（兼容历史 JPEG 原图）；衍生图先
  exif_transpose 兜底方向，再出 medium 1080px webp q75 / thumbs 200px webp q70
  （重编码天然剥离 EXIF/GPS）
- 读取接口带鉴权（Flutter CachedNetworkImage 用 httpHeaders 传 Bearer）
- v6 归属闸说明：上传时文件尚无 item/space 引用（客户端先传图再绑定 image_file），
  故 upload 保持"登录即可"；绑定走的 items/spaces 端点已过 membership 闸；
  文件名为 uuid4 无法枚举，孤儿图由 image GC 兜底清理。无删除端点（GC 负责）。
- 客户端 DB 只存 original 文件名（新图 uuid.webp，历史 uuid.jpg）；
  medium/thumb 接口按 stem 归一化定位派生文件（<stem>_m.webp / <stem>_t.webp）；
  派生文件缺失（如旧数据）时从原图懒生成，新旧后缀均支持，彻底避免缩略图 404
"""
import io
import os
import uuid

from fastapi import APIRouter, Depends, Form, HTTPException, UploadFile, status
from fastapi.responses import FileResponse
from PIL import Image, ImageOps

from .. import models
from ..database import IMAGES_DIR, MEDIUM_DIR, THUMBS_DIR
from ..images_utils import publish_image_bundle, remove_quiet  # v1.13.7
from ..deps import get_current_user

router = APIRouter(prefix="/api/images", tags=["images"])

MAX_UPLOAD_BYTES = 10 * 1024 * 1024  # 10MB

# 新上传的原图统一 WebP；历史数据仍可能是 .jpg/.jpeg/.png，读取时按 stem 兼容。
ORIGINAL_EXT = ".webp"
LEGACY_ORIGINAL_EXTS = (".jpg", ".jpeg", ".png")


def _safe_stem(filename: str) -> bool:
    return (
        bool(filename)
        and "/" not in filename
        and "\\" not in filename
        and ".." not in filename
    )


def _load_rgb(data: bytes) -> Image.Image:
    try:
        # v1.13.7：显式像素上限防解压炸弹（Pillow 默认 ~89MP 警告阈值，这里收紧到可配上限）
        max_pixels = int(os.environ.get("TIDY_MAX_IMAGE_PIXELS", "40000000") or 40000000)
        Image.MAX_IMAGE_PIXELS = max_pixels
        with Image.open(io.BytesIO(data)) as opened:
            opened.load()
            img = ImageOps.exif_transpose(opened)  # 方向兜底，防 90° 裂图
            return img.convert("RGB")
    except (Image.DecompressionBombError, Image.DecompressionBombWarning):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST, detail="图片像素过高，请压缩后再上传"
        )
    except HTTPException:
        raise
    except Exception:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="无法识别的图片文件")


def _derive(img: Image.Image, long_edge: int, out_path: str, quality: int) -> None:
    img.thumbnail((long_edge, long_edge), Image.LANCZOS)
    img.save(out_path, format="WEBP", quality=quality, method=4)


# v1.9.1 D：仅这四类源格式允许「原图保留原始字节」并带真实后缀
# （与 images_utils._SAFE_NAME 正则一致，头像 PUT 校验才能通过）
_PRESERVABLE_EXTS = {"JPEG": ".jpg", "PNG": ".png", "WEBP": ".webp"}


def _source_ext(data: bytes) -> str | None:
    """探测源格式对应的真实后缀；非可保留格式返回 None（回落 WebP 重编）。"""
    try:
        with Image.open(io.BytesIO(data)) as img:
            return _PRESERVABLE_EXTS.get((img.format or "").upper())
    except Exception:
        return None


@router.post("/upload", status_code=status.HTTP_201_CREATED)
async def upload_image(
    file: UploadFile,
    preserve_exif: bool = Form(False),
    user: models.User = Depends(get_current_user),
):
    # v1.13.7：分块读取，超限立即 413，不再整文件读入内存
    data = bytearray()
    while True:
        chunk = await file.read(64 * 1024)
        if not chunk:
            break
        data.extend(chunk)
        if len(data) > MAX_UPLOAD_BYTES:
            raise HTTPException(
                status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE, detail="图片超过 10MB"
            )
    data = bytes(data)
    if not data:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="文件为空")

    stem = str(uuid.uuid4())

    img = _load_rgb(data)  # 方向兜底 + 转 RGB；衍生图始终由此重编、不带 EXIF

    # v1.13.7：三档先在临时目录全量生成并通过校验，再 os.replace 原子移入正式目录；
    # 任一异常清理临时目录与已发布文件，不留孤儿档。
    original_ext = ORIGINAL_EXT
    if preserve_exif:
        real_ext = _source_ext(data)
        if real_ext is not None:
            original_ext = real_ext
        else:
            original_ext = ORIGINAL_EXT
    original_name = f"{stem}{original_ext}"
    publish_image_bundle(
        stem,
        original_name,
        data,
        img,
        preserve_exif=preserve_exif and original_ext != ORIGINAL_EXT,
        derive=_derive,
    )
    return {"original": original_name, "medium": f"{stem}_m.webp", "thumb": f"{stem}_t.webp"}


def _serve(path, media_type: str, user: models.User) -> FileResponse:
    if not path.exists():
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="图片不存在")
    return FileResponse(path, media_type=media_type)


def _stem(filename: str) -> str:
    """从任意档位文件名取回公共 stem：uuid.jpg / uuid_m.webp / uuid_t.webp → uuid"""
    stem = filename.rsplit(".", 1)[0]
    if stem.endswith("_m") or stem.endswith("_t"):
        stem = stem[:-2]
    return stem


def _find_original(stem: str):
    """按 stem 定位原图：新图 .webp 优先，再回退历史 .jpg/.jpeg/.png。"""
    for ext in (ORIGINAL_EXT,) + LEGACY_ORIGINAL_EXTS:
        path = IMAGES_DIR / f"{stem}{ext}"
        if path.is_file():
            return path
    return None


def _ensure_derived(stem: str, long_edge: int, out_path, quality: int) -> bool:
    """派生文件缺失时从原图懒生成。原图不存在返回 False。"""
    if out_path.exists():
        return True
    original = _find_original(stem)
    if original is None:
        return False
    with Image.open(original) as img:
        img = ImageOps.exif_transpose(img)
        _derive(img, long_edge, str(out_path), quality)
    return True


@router.get("/original/{filename}")
def get_original(filename: str, user: models.User = Depends(get_current_user)):
    if not _safe_stem(filename):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="非法文件名")
    lower = filename.lower()
    if lower.endswith(".webp"):
        media = "image/webp"
    elif lower.endswith(".png"):
        media = "image/png"
    else:
        media = "image/jpeg"
    return _serve(IMAGES_DIR / filename, media, user)


@router.get("/medium/{filename}")
def get_medium(filename: str, user: models.User = Depends(get_current_user)):
    if not _safe_stem(filename):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="非法文件名")
    stem = _stem(filename)
    path = MEDIUM_DIR / f"{stem}_m.webp"
    if not _ensure_derived(stem, 1080, path, 75):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="图片不存在")
    return FileResponse(path, media_type="image/webp")


@router.get("/thumb/{filename}")
def get_thumb(filename: str, user: models.User = Depends(get_current_user)):
    if not _safe_stem(filename):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="非法文件名")
    stem = _stem(filename)
    path = THUMBS_DIR / f"{stem}_t.webp"
    if not _ensure_derived(stem, 200, path, 70):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="图片不存在")
    return FileResponse(path, media_type="image/webp")
