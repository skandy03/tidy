"""图片路由：上传（服务端生成三档）/ 读取（带鉴权）。

- 上传 ≤10MB（超限 413）；文件名服务端 uuid4 生成
- 三档统一 WebP：原图 WebP q88（兼容历史 JPEG 原图）；衍生图先
  exif_transpose 兜底方向，再出 medium 1080px webp q75 / thumbs 200px webp q70
  （重编码天然剥离 EXIF/GPS）
- 读取接口带鉴权（Flutter CachedNetworkImage 用 httpHeaders 传 Bearer）
- v1.13.10 第 1 项（M-8）：三档读取加 stem 归属闸（_stem_visible）——物品/空间 image_file
  引用家庭、头像（本人或同家庭）、上传者本人的未绑定预览窗口；不满足统一 404 不透露存在性。
- v6 归属闸说明：上传时文件尚无 item/space 引用（客户端先传图再绑定 image_file），
  故 upload 保持"登录即可"；绑定走的 items/spaces 端点已过 membership 闸；
  文件名为 uuid4 无法枚举，孤儿图由 image GC 兜底清理。无删除端点（GC 负责）。
- 客户端 DB 只存 original 文件名（新图 uuid.webp，历史 uuid.jpg）；
  medium/thumb 接口按 stem 归一化定位派生文件（<stem>_m.webp / <stem>_t.webp）；
  派生文件缺失（如旧数据）时从原图懒生成，新旧后缀均支持，彻底避免缩略图 404
"""
import io
import os
import time
import uuid

from fastapi import APIRouter, Depends, Form, HTTPException, UploadFile, status
from fastapi.responses import FileResponse
from PIL import Image, ImageOps
from sqlalchemy.orm import Session

from .. import models
from ..database import IMAGES_DIR, MEDIUM_DIR, THUMBS_DIR
from ..images_utils import publish_image_bundle, remove_quiet  # v1.13.7
from ..deps import get_current_user, get_db, user_house_ids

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


def _load_image(data: bytes) -> tuple[Image.Image, dict]:
    """v1.13.14 第 10 项：方向兜底 + 透明通道白底合成 + 转 RGB，并如实回报降级事实。

    旧实现直接 convert('RGB')：带透明通道的 PNG/WebP 会丢掉 alpha，透明区域变成
    底层像素的实心「幽灵色」。现在统一合成到白底并回报 alpha_flattened；动图只取
    首帧，回报 animated_frames，供上传响应诚实告知客户端。
    """
    try:
        # v1.13.7：显式像素上限防解压炸弹（Pillow 默认 ~89MP 警告阈值，这里收紧到可配上限）
        max_pixels = int(os.environ.get("TIDY_MAX_IMAGE_PIXELS", "40000000") or 40000000)
        Image.MAX_IMAGE_PIXELS = max_pixels
        with Image.open(io.BytesIO(data)) as opened:
            opened.load()
            frames = (
                int(getattr(opened, "n_frames", 1))
                if getattr(opened, "is_animated", False)
                else 1
            )
            has_alpha = (
                opened.mode in ("RGBA", "LA", "PA")
                or (opened.mode == "P" and "transparency" in opened.info)
            )
            img = ImageOps.exif_transpose(opened)
            if has_alpha:
                rgba = img.convert("RGBA")
                bg = Image.new("RGB", rgba.size, (255, 255, 255))
                bg.paste(rgba, mask=rgba.split()[3])
                rgb = bg
            else:
                rgb = img.convert("RGB")
            return rgb, {"alpha_flattened": has_alpha, "animated_frames": frames}
    except (Image.DecompressionBombError, Image.DecompressionBombWarning):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST, detail="图片像素过高，请压缩后再上传"
        )
    except HTTPException:
        raise
    except Exception:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="无法识别的图片文件")


def _load_image(data: bytes) -> tuple[Image.Image, dict]:
    """v1.13.14 第 10 项：方向兜底 + 透明通道白底合成 + 转 RGB，并如实回报降级事实。

    旧实现直接 convert('RGB')：带透明通道的 PNG/WebP 会丢掉 alpha，透明区域变成
    底层像素的实心「幽灵色」。现在统一合成到白底并回报 alpha_flattened；动图只取
    首帧，回报 animated_frames，供上传响应诚实告知客户端。
    """
    try:
        # v1.13.7：显式像素上限防解压炸弹（Pillow 默认 ~89MP 警告阈值，这里收紧到可配上限）
        max_pixels = int(os.environ.get("TIDY_MAX_IMAGE_PIXELS", "40000000") or 40000000)
        Image.MAX_IMAGE_PIXELS = max_pixels
        with Image.open(io.BytesIO(data)) as opened:
            opened.load()
            frames = (
                int(getattr(opened, "n_frames", 1))
                if getattr(opened, "is_animated", False)
                else 1
            )
            has_alpha = (
                opened.mode in ("RGBA", "LA", "PA")
                or (opened.mode == "P" and "transparency" in opened.info)
            )
            img = ImageOps.exif_transpose(opened)
            if has_alpha:
                rgba = img.convert("RGBA")
                bg = Image.new("RGB", rgba.size, (255, 255, 255))
                bg.paste(rgba, mask=rgba.split()[3])
                rgb = bg
            else:
                rgb = img.convert("RGB")
            return rgb, {"alpha_flattened": has_alpha, "animated_frames": frames}
    except (Image.DecompressionBombError, Image.DecompressionBombWarning):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST, detail="图片像素过高，请压缩后再上传"
        )
    except HTTPException:
        raise
    except Exception:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="无法识别的图片文件")


def _load_rgb(data: bytes) -> Image.Image:
    return _load_image(data)[0]


def _derive(
img: Image.Image, long_edge: int, out_path: str, quality: int) -> None:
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

    img, media_info = _load_image(data)  # 方向兜底 + 透明白底 + 转 RGB；衍生图始终不带 EXIF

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
    exif_actually_preserved = bool(preserve_exif and original_ext != ORIGINAL_EXT)
    publish_image_bundle(
        stem,
        original_name,
        data,
        img,
        preserve_exif=exif_actually_preserved,
        derive=_derive,
    )
    _register_upload(stem, user.id)  # v1.13.10 第 1 项：未绑定预览窗口（24h）
    return {
        "original": original_name,
        "medium": f"{stem}_m.webp",
        "thumb": f"{stem}_t.webp",
        # v1.13.14 第 10 项：如实回报降级，避免「保留 EXIF / 动画」承诺落空
        "preserve_exif_requested": bool(preserve_exif),
        "exif_preserved": exif_actually_preserved,
        "alpha_flattened": bool(media_info["alpha_flattened"]),
        "animated_dropped": media_info["animated_frames"] > 1,
    }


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


# ---------- v1.13.10 第 1 项（M-8）：读取归属闸 ----------
# 背景：上传时文件尚无 item/space 引用（客户端先传图再绑定 image_file），故上传保持
# 「登录即可」；读取必须按 stem 反查引用归属，否则凭已知文件名可跨家庭读原图（含 GPS EXIF）。
#
# 未绑定预览窗口：相机来源上传后客户端会删本地副本、回退服务器图预览，此时图尚未绑定
# 任何物品/空间。故登记「上传者 + 时间」的进程内窗口（TTL 24h），仅上传者本人可读。
# 单进程部署（docker-entrypoint.sh: uvicorn --workers 1）下成立；进程重启丢失登记只会让
# 编辑中的新图预览失效（重新选图即可），不影响任何已绑定图片的读取。
_UPLOAD_TTL_SECONDS = 24 * 3600
_recent_uploads: dict[str, tuple[str, float]] = {}


def _register_upload(stem: str, user_id: str) -> None:
    now = time.time()
    for k, (_, ts) in list(_recent_uploads.items()):
        if now - ts > _UPLOAD_TTL_SECONDS:
            _recent_uploads.pop(k, None)
    _recent_uploads[stem] = (user_id, now)


def in_upload_window(stem: str) -> bool:
    """v1.13.14 第 10 项：是否仍处于「上传→绑定」24h 窗口（GC 需避让）。"""
    return _recent_upload_owner(stem) is not None


def _recent_upload_owner(stem: str) -> str | None:
    hit = _recent_uploads.get(stem)
    if not hit:
        return None
    user_id, ts = hit
    if time.time() - ts > _UPLOAD_TTL_SECONDS:
        _recent_uploads.pop(stem, None)
        return None
    return user_id


def _stem_visible(db: Session, user: models.User, stem: str) -> bool:
    """stem 对请求者可见？① 本人近期上传（未绑定预览窗口）；② 头像（本人或同家庭）；
    ③ 物品/空间 image_file 引用（任一引用家庭 ∈ 请求者家庭）。

    精确文件名 IN 匹配，不用 LIKE——stem 未做字符集收紧（_safe_stem 只挡路径分隔符），
    LIKE 会被 % / _ 通配注入。
    """
    if _recent_upload_owner(stem) == user.id:
        return True
    names = [f"{stem}{ext}" for ext in (ORIGINAL_EXT,) + LEGACY_ORIGINAL_EXTS]
    mine = set(user_house_ids(db, user.id))
    # 头像：本人或同家庭成员（member_avatar 用网络 URL 展示其他成员头像）
    avatar_owners = [
        r[0] for r in db.query(models.User.id).filter(models.User.avatar_file.in_(names)).all()
    ]
    if avatar_owners:
        if user.id in avatar_owners:
            return True
        if mine and db.query(models.HouseMembership.id).filter(
            models.HouseMembership.user_id.in_(avatar_owners),
            models.HouseMembership.house_id.in_(mine),
        ).first():
            return True
    # 物品 / 空间封面引用
    house_ids = {
        r[0]
        for r in db.query(models.Item.house_id)
        .filter(models.Item.image_file.in_(names))
        .distinct()
        .all()
    }
    house_ids |= {
        r[0]
        for r in db.query(models.Space.house_id)
        .filter(models.Space.image_file.in_(names))
        .distinct()
        .all()
    }
    if not house_ids:
        return False
    return bool(house_ids & mine)


def _gate_stem(db: Session, user: models.User, stem: str) -> None:
    """统一 404 文案：不区分「文件不存在」与「无权访问」，不透露存在性。"""
    if not _stem_visible(db, user, stem):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="图片不存在")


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


def _serve_medium(filename: str) -> FileResponse:
    """内部取文件（medium 档，不含归属闸）：路由与孤儿图端点共用，调用方负责鉴权。"""
    stem = _stem(filename)
    path = MEDIUM_DIR / f"{stem}_m.webp"
    if not _ensure_derived(stem, 1080, path, 75):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="图片不存在")
    return FileResponse(path, media_type="image/webp")


def _serve_thumb(filename: str) -> FileResponse:
    """内部取文件（thumb 档，不含归属闸）：路由与孤儿图端点共用，调用方负责鉴权。"""
    stem = _stem(filename)
    path = THUMBS_DIR / f"{stem}_t.webp"
    if not _ensure_derived(stem, 200, path, 70):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="图片不存在")
    return FileResponse(path, media_type="image/webp")


# ---------- v1.13.14 第 10 项：头像写入归属闸 ----------
def avatar_stem_claimable(db: Session, user: models.User, stem: str) -> bool:
    """头像不能随便拿别人的图片 uuid 当自己的（v1.13.14 第 10 项）。

    凡已被他人「认领」的 stem 一律拒绝：① 他人 24h 上传窗口；② 他人头像
    （本人或同家庭成员除外）；③ 不属于本人家庭的物品/空间绑定图。
    无归属的历史孤儿文件（如进程重启前上传且未绑定）保持兼容放行。
    """
    owner = _recent_upload_owner(stem)
    if owner is not None and owner != user.id:
        return False
    names = [f"{stem}{ext}" for ext in (ORIGINAL_EXT,) + LEGACY_ORIGINAL_EXTS]
    mine = set(user_house_ids(db, user.id))
    avatar_owners = {
        r[0]
        for r in db.query(models.User.id)
        .filter(models.User.avatar_file.in_(names))
        .all()
    }
    if avatar_owners - {user.id}:
        if not (avatar_owners & mine) or not db.query(models.HouseMembership.id).filter(
            models.HouseMembership.user_id.in_(avatar_owners - {user.id}),
            models.HouseMembership.house_id.in_(mine),
        ).first():
            return False
    bound_houses = set()
    for model in (models.Item, models.Space):
        bound_houses |= {
            r[0]
            for r in db.query(model.house_id)
            .filter(model.image_file.in_(names))
            .distinct()
            .all()
        }
    if bound_houses and not (bound_houses & mine):
        return False
    return True


@router.get("/original/{filename}")
def get_original(
    filename: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    if not _safe_stem(filename):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="非法文件名")
    _gate_stem(db, user, _stem(filename))  # v1.13.10 第 1 项：归属闸
    lower = filename.lower()
    if lower.endswith(".webp"):
        media = "image/webp"
    elif lower.endswith(".png"):
        media = "image/png"
    else:
        media = "image/jpeg"
    return _serve(IMAGES_DIR / filename, media, user)


@router.get("/medium/{filename}")
def get_medium(
    filename: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    if not _safe_stem(filename):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="非法文件名")
    _gate_stem(db, user, _stem(filename))  # 先过闸再懒生成，避免为无权 stem 派生落盘
    return _serve_medium(filename)


@router.get("/thumb/{filename}")
def get_thumb(
    filename: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    if not _safe_stem(filename):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="非法文件名")
    _gate_stem(db, user, _stem(filename))  # 先过闸再懒生成
    return _serve_thumb(filename)
