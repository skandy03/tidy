"""图片文件工具：服务端文件名安全、三档文件清理。

文件布局（/data 下）：
- images/<uuid>.jpg      原图（客户端压缩后上传）
- medium/<uuid>_m.webp   1080px 详情
- thumbs/<uuid>_t.webp   200px 列表
"""
import os
import re

from .database import DOCUMENTS_DIR, IMAGES_DIR, MEDIUM_DIR, THUMBS_DIR

# 服务端生成的文件名只允许 uuid + 后缀
_SAFE_NAME = re.compile(r"^[0-9a-fA-F-]{36}\.(jpg|jpeg|png|webp)$")
# v1.13.7：附件文件名（documents 目录）允许 jpg/jpeg/png/webp/pdf
_SAFE_DOC_NAME = re.compile(r"^[0-9a-fA-F-]{36}\.(jpg|jpeg|png|webp|pdf)$")


def is_safe_filename(name: str) -> bool:
    """拒绝一切含路径成分的 filename（防穿越）。"""
    if not name or "/" in name or "\\" in name or ".." in name:
        return False
    return bool(_SAFE_NAME.match(name))


def _remove_quiet(path: str) -> None:
    try:
        os.remove(path)
    except OSError:
        pass


def delete_image_files(image_file: str | None) -> None:
    """按引用计数语义删除三档文件（无引用时才真正删）。见 routers/items.py。"""
    # 防穿越兜底：image_file 曾由客户端可控入口写入，这里不信任任何非 uuid 命名
    if not image_file or not is_safe_filename(image_file):
        return
    _remove_quiet(os.path.join(IMAGES_DIR, image_file))
    stem = os.path.splitext(image_file)[0]
    _remove_quiet(os.path.join(MEDIUM_DIR, f"{stem}_m.webp"))
    _remove_quiet(os.path.join(THUMBS_DIR, f"{stem}_t.webp"))


def delete_house_images(files: list[str | None]) -> None:
    """删 house：无引用计数语境，直接清三档文件（去重）。"""
    for f in {f for f in files if f}:
        delete_image_files(f)


def remove_quiet(path) -> None:
    """v1.13.7：静默删除（容忍不存在/权限错误）。"""
    _remove_quiet(path)


def publish_image_bundle(stem: str, original_name: str, data: bytes, img, *, preserve_exif: bool, derive) -> None:
    """v1.13.7：原图 / medium / thumb 三档先写同盘临时目录，全部成功校验后再原子发布。

    - preserve_exif=True 且非 WebP 重编路径：原图写原始字节（带真实后缀）
    - 任一异常清理临时目录与已发布的正式文件，不留孤儿档
    """
    import tempfile
    from PIL import Image

    stem_ext = os.path.splitext(original_name)[1] or ".webp"
    final_paths: list[tuple[str, str]] = []
    tmp_dir = tempfile.mkdtemp(prefix=f"tidy-img-{stem}-", dir=str(IMAGES_DIR))
    try:
        tmp_original = os.path.join(tmp_dir, original_name)
        tmp_medium = os.path.join(tmp_dir, f"{stem}_m.webp")
        tmp_thumb = os.path.join(tmp_dir, f"{stem}_t.webp")
        if preserve_exif:
            with open(tmp_original, "wb") as f:
                f.write(data)
        else:
            img.save(tmp_original, format="WEBP", quality=88, method=4)
        derive(img.copy(), 1080, tmp_medium, 75)
        derive(img.copy(), 200, tmp_thumb, 70)
        # 校验三档都能被 PIL 正常打开
        for p in (tmp_original, tmp_medium, tmp_thumb):
            with Image.open(p) as chk:
                chk.verify()
        final_paths = [
            (tmp_original, os.path.join(IMAGES_DIR, original_name)),
            (tmp_medium, os.path.join(MEDIUM_DIR, f"{stem}_m.webp")),
            (tmp_thumb, os.path.join(THUMBS_DIR, f"{stem}_t.webp")),
        ]
        for src, dst in final_paths:
            os.replace(src, dst)
    except Exception:
        # 清理已发布的正式档与临时目录
        for _src, dst in final_paths:
            _remove_quiet(dst)
        for name in (original_name, f"{stem}_m.webp", f"{stem}_t.webp"):
            _remove_quiet(os.path.join(tmp_dir, name))
        try:
            os.rmdir(tmp_dir)
        except OSError:
            pass
        raise
    else:
        try:
            os.rmdir(tmp_dir)
        except OSError:
            pass


def delete_document_files(filenames: list[str | None]) -> None:
    """v1.13.7：按文档文件名清 documents 目录（删家庭级联用，去重；非法名跳过）。"""
    for f in {f for f in filenames if f}:
        if _SAFE_DOC_NAME.match(f):
            _remove_quiet(os.path.join(DOCUMENTS_DIR, f))
