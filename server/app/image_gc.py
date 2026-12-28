"""孤儿图片扫描/清理：比对三档图片目录 + documents 附件目录与 DB 引用，清理无引用文件。

安全约束：
- 24h 宽限期（mtime），接口侧 grace_hours>=1；
- 只处理 uuid[_m|_t] 形态的文件名，其他文件一律跳过；
- 删除前用**新会话**二次查库，避免看到扫描会话的旧读视图；
- 进程内 RLock 互斥（Docker entrypoint 为单 worker；多 worker 需换跨进程锁）。
"""
import os
import re
import shutil
import threading
import time
from pathlib import Path

from sqlalchemy.orm import Session

from . import models
from .database import DOCUMENTS_DIR, IMAGES_DIR, MEDIUM_DIR, THUMBS_DIR, SessionLocal

# images_utils.is_safe_filename 不匹配 _m/_t 派生名，这里自带正则；pdf 仅出现在 documents 目录
_GC_NAME = re.compile(r"^([0-9a-fA-F-]{36})(?:_(m|t))?\.(jpg|jpeg|png|webp|pdf)$")
_DIRS = (
    ("images", IMAGES_DIR),
    ("medium", MEDIUM_DIR),
    ("thumbs", THUMBS_DIR),
    ("documents", DOCUMENTS_DIR),
)
GC_LOCK = threading.RLock()


def _stem_of(filename: str | None) -> str | None:
    if not filename:
        return None
    match = _GC_NAME.match(filename)
    if match:
        return match.group(1)
    # DB 里历史文件名形态（uuid.jpg 等），取无后缀名兜底；
    # 但绝不把任意杂项文件（如 not-a-uuid.txt）当成图片 stem。
    stem = os.path.splitext(filename)[0]
    return stem if re.fullmatch(r"[0-9a-fA-F-]{36}", stem) else None


def _referenced_stems(db: Session) -> dict[str, set[str]]:
    """按目录类别返回引用集（v1.13.13 第 10 项）：images / documents 各自独立。

    旧实现把所有表（含 ItemDocument）的 stem 混进同一个集合全局匹配：同 stem 的
    孤儿 PDF 会被「同名图片被引用」挡住（跨目录串扰，永远收不回来）。现在按
    (目录类别, stem) 判定——documents 只与文档引用比对，图片三档共享 images 引用集。
    """
    images: set[str] = set()
    documents: set[str] = set()
    for model in (models.Item, models.Space):
        for (name,) in db.query(model.image_file).filter(model.image_file.isnot(None)):
            stem = _stem_of(name)
            if stem:
                images.add(stem.lower())
    # S0-B1：用户头像存的是 <uuid>.webp，同样落在图片目录内。
    # 旧实现只查 Item/Space，头像会被当成孤儿误删（真实数据丢失），必须纳入引用集。
    for (name,) in db.query(models.User.avatar_file).filter(models.User.avatar_file.isnot(None)):
        stem = _stem_of(name)
        if stem:
            images.add(stem.lower())
    # v10：物品文档附件（documents 目录 <uuid>.ext），不纳入会被当孤儿误删
    for (name,) in db.query(models.ItemDocument.filename).filter(
        models.ItemDocument.filename.isnot(None)
    ):
        stem = _stem_of(name)
        if stem:
            documents.add(stem.lower())
    return {"images": images, "documents": documents}


def _refs_for(kind: str, refs: dict[str, set[str]]) -> set[str]:
    """目录类别 → 引用集：documents 只与文档引用比对，图片三档共享 images 引用集。"""
    return refs["documents"] if kind == "documents" else refs["images"]


def scan_orphans(
    db: Session,
    grace_hours: int = 24,
    dry_run: bool = True,
    *,
    now_ts: float | None = None,
) -> dict:
    """扫描孤儿文件；dry_run 只统计不删除，两种模式都返回完整清单。"""
    grace_hours = max(1, int(grace_hours))
    now = time.time() if now_ts is None else now_ts
    cutoff = now - grace_hours * 3600

    refs = _referenced_stems(db)
    scanned: dict[str, int] = {}
    orphans: list[dict] = []
    skipped_non_uuid = 0
    skipped_recent = 0
    orphan_bytes = 0

    # v1.13.7：documents 目录下超期的 *.tmp（附件原子发布中断残留）同样清理
    for kind, folder in _DIRS:
        files = list(folder.iterdir()) if folder.exists() else []
        scanned[kind] = len(files)
        for path in files:
            # v1.13.14 第 10 项：publish_image_bundle 的 tidy-img-<stem>-* 中断残留目录
            # 旧实现只跳过目录、永远不清理；现在按 24h 宽限清理过期临时目录。
            if path.is_dir() and kind == "images" and path.name.startswith("tidy-img-"):
                try:
                    stat_dir = path.stat()
                except OSError:
                    continue
                if stat_dir.st_mtime > cutoff:
                    skipped_recent += 1
                    continue
                dir_bytes = 0
                for root, _dirs, names in os.walk(path):
                    for fn in names:
                        try:
                            dir_bytes += os.path.getsize(os.path.join(root, fn))
                        except OSError:
                            pass
                orphans.append({
                    "name": path.name,
                    "kind": "images_tmpdir",
                    "bytes": int(dir_bytes),
                    "path": f"images/{path.name}",
                    "stem": path.name,
                })
                orphan_bytes += int(dir_bytes)
                continue
            if not path.is_file():
                continue
            if path.name.endswith(".tmp"):
                try:
                    stat_tmp = path.stat()
                except OSError:
                    continue
                if stat_tmp.st_mtime > cutoff:
                    skipped_recent += 1
                    continue
                # v1.13.13 第 10 项：旧实现把四目录的 .tmp 一律标 documents_tmp、
                # 路径写 documents/…，删除也只去 documents 目录删 → 另外三档的临时文件
                # 永远清不掉且预览路径撒谎。现在按真实目录标记 kind/path。
                orphans.append({
                    "name": path.name,
                    "kind": f"{kind}_tmp",
                    "bytes": int(stat_tmp.st_size),
                    "path": f"{kind}/{path.name}",
                    "stem": path.name,
                })
                orphan_bytes += int(stat_tmp.st_size)
                continue
            stem = _stem_of(path.name)
            if stem is None:
                skipped_non_uuid += 1
                continue
            try:
                stat = path.stat()
            except OSError:
                skipped_non_uuid += 1
                continue
            if stat.st_mtime > cutoff:
                skipped_recent += 1
                continue
            if stem.lower() in _refs_for(kind, refs):
                continue
            orphans.append({
                "name": path.name,
                "kind": kind,
                "bytes": int(stat.st_size),
                "path": f"{kind}/{path.name}",
                "stem": stem,
            })
            orphan_bytes += int(stat.st_size)

    deleted_count = 0
    deleted_bytes = 0
    if not dry_run and orphans:
        with GC_LOCK:
            # 延迟导入，避免与 routers/images 循环依赖；绑定窗口内的 unbound 图一律避让
            from .routers import images as images_router
            # 二次查库：必须用新会话，扫描会话的读视图看不到刚提交的引用
            with SessionLocal() as fresh:
                fresh_refs = _referenced_stems(fresh)
            folders = dict(_DIRS)
            for item in orphans:
                kind = item["kind"]
                if kind == "images_tmpdir":
                    try:
                        shutil.rmtree(folders["images"] / item["name"])
                        deleted_count += 1
                        deleted_bytes += item["bytes"]
                    except OSError:
                        pass
                    continue
                if images_router.in_upload_window(item.get("stem", "")):
                    # 上传后 24h 绑定窗口内避让：等于把孤儿宽限延长到窗口结束
                    continue
                if kind.endswith("_tmp"):
                    # v1.13.13 第 10 项：按真实目录删（images_tmp → images/…），
                    # 不再硬编码 documents 目录
                    real_kind = kind[: -len("_tmp")]
                    try:
                        (Path(folders[real_kind]) / item["name"]).unlink()
                        deleted_count += 1
                        deleted_bytes += item["bytes"]
                    except OSError:
                        pass
                    continue
                if item["stem"].lower() in _refs_for(kind, fresh_refs):
                    continue
                try:
                    (Path(folders[kind]) / item["name"]).unlink()
                    deleted_count += 1
                    deleted_bytes += item["bytes"]
                except OSError:
                    continue

    # stem 是内部字段，不回传给客户端
    for item in orphans:
        item.pop("stem", None)

    return {
        "dry_run": dry_run,
        "grace_hours": grace_hours,
        "scanned": scanned,
        "orphan_count": len(orphans),
        "orphan_bytes": orphan_bytes,
        "skipped_non_uuid": skipped_non_uuid,
        "skipped_recent": skipped_recent,
        "orphans": orphans,
        "deleted_count": deleted_count,
        "deleted_bytes": deleted_bytes,
    }
