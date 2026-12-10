"""启动时自动迁移：create_all + 版本化迁移骨架。

- 新库：建全部表，user_version=SCHEMA_VERSION
- 旧库且 user_version < SCHEMA_VERSION：先自动备份 tidy.db.pre-vN-<时间>.bak（保留最近 3 份），再执行迁移步骤
- docker logs 里 grep migrate 可见迁移记录
"""
import os
import shutil
import sqlite3
from datetime import datetime

from .database import DB_PATH, Base, engine
from . import models  # noqa: F401  确保模型已注册到 Base.metadata

SCHEMA_VERSION = 5
_BACKUP_KEEP = 3


def _backup(db_path: str, target_version: int) -> str | None:
    if not os.path.exists(db_path):
        return None
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    bak = f"{db_path}.pre-v{target_version}-{stamp}.bak"
    shutil.copy2(db_path, bak)
    # 只保留最近 _BACKUP_KEEP 份
    baks = sorted(
        (f for f in os.listdir(os.path.dirname(db_path)) if f.startswith("tidy.db.pre-")),
        reverse=True,
    )
    for old in baks[_BACKUP_KEEP:]:
        try:
            os.remove(os.path.join(os.path.dirname(db_path), old))
        except OSError:
            pass
    return bak


def _migrations():
    """版本号 -> 迁移函数列表。V1 只有建表，后续版本在此追加。"""
    return {
        2: [_v2_category_description],
        3: [_v3_item_original_location],
        4: [_v4_quantity_logs],
        5: [_v5_short_codes],
    }


def _v2_category_description(conn) -> None:
    """v2: categories 增加 description（涵盖内容说明）列。"""
    cols = {row[1] for row in conn.execute("PRAGMA table_info(categories)").fetchall()}
    if "description" not in cols:
        conn.execute("ALTER TABLE categories ADD COLUMN description TEXT")


def _v3_item_original_location(conn) -> None:
    """v3: items 增加 original_space_id / original_house_id（回收站恢复原位置）。"""
    cols = {row[1] for row in conn.execute("PRAGMA table_info(items)").fetchall()}
    if "original_space_id" not in cols:
        conn.execute("ALTER TABLE items ADD COLUMN original_space_id TEXT")
    if "original_house_id" not in cols:
        conn.execute("ALTER TABLE items ADD COLUMN original_house_id TEXT")


def _v4_quantity_logs(conn) -> None:
    """v4: 新增 quantity_logs 数量变更流水表（create_all 通常已建，此处兜底）。"""
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS quantity_logs (
            id VARCHAR(36) PRIMARY KEY,
            item_id VARCHAR(36) NOT NULL,
            house_id VARCHAR(36) NOT NULL,
            delta INTEGER NOT NULL,
            "before" INTEGER NOT NULL,
            "after" INTEGER NOT NULL,
            source VARCHAR(20) NOT NULL DEFAULT 'manual',
            created_at DATETIME NOT NULL
        )
        """
    )
    conn.execute(
        "CREATE INDEX IF NOT EXISTS idx_qty_logs_item ON quantity_logs (item_id)"
    )
    conn.execute(
        "CREATE INDEX IF NOT EXISTS idx_qty_logs_created ON quantity_logs (created_at)"
    )


def _v5_short_codes(conn) -> None:
    """v5: spaces/items 增加 short_code 列 + (house_id, short_code) 联合唯一索引。"""
    for table in ("spaces", "items"):
        cols = {row[1] for row in conn.execute(f"PRAGMA table_info({table})").fetchall()}
        if "short_code" not in cols:
            conn.execute(f"ALTER TABLE {table} ADD COLUMN short_code VARCHAR(8)")
    conn.execute(
        "CREATE UNIQUE INDEX IF NOT EXISTS uq_spaces_house_short_code "
        "ON spaces (house_id, short_code)"
    )
    conn.execute(
        "CREATE UNIQUE INDEX IF NOT EXISTS uq_items_house_short_code "
        "ON items (house_id, short_code)"
    )


def run_migrations() -> list[str]:
    logs: list[str] = []
    Base.metadata.create_all(bind=engine)

    conn = sqlite3.connect(DB_PATH)
    try:
        current = conn.execute("PRAGMA user_version").fetchone()[0]
        if current < SCHEMA_VERSION:
            if current > 0:  # 已有数据的旧库才备份
                bak = _backup(DB_PATH, SCHEMA_VERSION)
                if bak:
                    logs.append(f"[migrate] backup -> {bak}")
            steps = _migrations()
            for version in sorted(steps):
                if current < version <= SCHEMA_VERSION:
                    for fn in steps[version]:
                        fn(conn)
                        logs.append(f"[migrate] applied v{version}: {fn.__name__}")
            conn.execute(f"PRAGMA user_version = {SCHEMA_VERSION}")
            conn.commit()
            logs.append(f"[migrate] schema_version -> {SCHEMA_VERSION}")
        else:
            logs.append(f"[migrate] up to date (v{current})")
    finally:
        conn.close()
    for line in logs:
        print(line, flush=True)
    return logs
