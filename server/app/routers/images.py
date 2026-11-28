"""图片路由：上传（服务端生成三档）/ 读取（带鉴权）。

- 上传 ≤10MB（超限 413）；文件名服务端 uuid4 生成
- 原图转 RGB JPEG 保存；衍生图先 exif_transpose 兜底方向，再出
  medium 1080px webp q75 / thumbs 200px webp q70（重编码天然剥离 EXIF/GPS）
- 读取接口带鉴权（Flutter CachedNetworkImage 用 httpHeaders 传 Bearer）
- 客户端 DB 只存 original 文件名（uuid.jpg），medium/thumb 接口按 stem
  归一化定位派生文件（uuid.jpg → <stem>_m.webp / <stem>_t.webp）；
  派生文件缺失（如旧数据）时从原图懒生成，彻底避免缩略图 404
"""
import io
import uuid

from fastapi import APIRouter, Depends, HTTPException, UploadFile, status
from fastapi.responses import FileResponse
from PIL import Image, ImageOps

from .. import models
from ..database import IMAGES_DIR, MEDIUM_DIR, THUMBS_DIR
from ..deps import get_current_user

router = APIRouter(prefix="/api/images", tags=["images"])

MAX_UPLOAD_BYTES = 10 * 1024 * 1024  # 10MB

ORIGINAL_EXT = ".jpg"


def _safe_stem(filename: str) -> bool:
    return (
        bool(filename)
        and "/" not in filename
        and "\\" not in filename
        and ".." not in filename
    )


def _load_rgb(data: bytes) -> Image.Image:
    try:
        img = Image.open(io.BytesIO(data))
        img = ImageOps.exif_transpose(img)  # 方向兜底，防 90° 裂图
        return img.convert("RGB")
    except Exception:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="无法识别的图片文件")


def _derive(img: Image.Image, long_edge: int, out_path: str, quality: int) -> None:
    img.thumbnail((long_edge, long_edge), Image.LANCZOS)
    img.save(out_path, format="WEBP", quality=quality, method=4)


@router.post("/upload", status_code=status.HTTP_201_CREATED)
async def upload_image(
    file: UploadFile,
    user: models.User = Depends(get_current_user),
):
    data = await file.read()
    if len(data) > MAX_UPLOAD_BYTES:
        raise HTTPException(status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE, detail="图片超过 10MB")
    if not data:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="文件为空")

    stem = str(uuid.uuid4())
    original_path = IMAGES_DIR / f"{stem}{ORIGINAL_EXT}"
    medium_path = MEDIUM_DIR / f"{stem}_m.webp"
    thumb_path = THUMBS_DIR / f"{stem}_t.webp"

    img = _load_rgb(data)
    img.save(original_path, format="JPEG", quality=88)
    _derive(img.copy(), 1080, str(medium_path), 75)
    _derive(img.copy(), 200, str(thumb_path), 70)

    return {"original": f"{stem}{ORIGINAL_EXT}", "medium": f"{stem}_m.webp", "thumb": f"{stem}_t.webp"}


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


def _ensure_derived(stem: str, long_edge: int, out_path, quality: int) -> bool:
    """派生文件缺失时从原图懒生成。原图不存在返回 False。"""
    if out_path.exists():
        return True
    original = IMAGES_DIR / f"{stem}{ORIGINAL_EXT}"
    if not original.exists():
        return False
    with Image.open(original) as img:
        img = ImageOps.exif_transpose(img)
        _derive(img, long_edge, str(out_path), quality)
    return True


@router.get("/original/{filename}")
def get_original(filename: str, user: models.User = Depends(get_current_user)):
    if not _safe_stem(filename):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="非法文件名")
    media = "image/webp" if filename.endswith(".webp") else "image/jpeg"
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
