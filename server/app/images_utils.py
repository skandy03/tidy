"""图片文件工具：服务端文件名安全、三档文件清理。

文件布局（/data 下）：
- images/<uuid>.jpg      原图（客户端压缩后上传）
- medium/<uuid>_m.webp   1080px 详情
- thumbs/<uuid>_t.webp   200px 列表
"""
import os
import re

from .database import IMAGES_DIR, MEDIUM_DIR, THUMBS_DIR

# 服务端生成的文件名只允许 uuid + 后缀
_SAFE_NAME = re.compile(r"^[0-9a-fA-F-]{36}\.(jpg|jpeg|png|webp)$")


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
