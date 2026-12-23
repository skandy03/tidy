# -*- coding: utf-8 -*-
"""v1.13.0 C：schema v10→v11 迁移回放——house_ai_config.tz_offset_minutes 列 + 备份先于结构变更。

覆盖（与 test_z12b_schema_v9.py 同构，回放路径独立验证）：
- 合成 v10 库（删 tz_offset_minutes 列）→ run_migrations → 最新版本、tz 列补齐；
- 一致性备份 .bak 生成，且 **备份内 house_ai_config 无 tz 列**（证明备份先于 create_all/结构变更，P2-9）；
- 幂等重放不报错且版本不变。
"""
import os
import sqlite3
import tempfile

from sqlalchemy import create_engine

from app.database import Base
from app import models  # noqa: F401  确保模型注册（create_all 用）


def _synthesize_v10(db_path: str):
    """用真实元数据建全库，再删掉 v11 新增列，模拟一个 v10 库。"""
    engine = create_engine(f"sqlite:///{db_path}")
    Base.metadata.create_all(bind=engine)
    conn = sqlite3.connect(db_path)
    try:
        cols = {r[1] for r in conn.execute("PRAGMA table_info(house_ai_config)").fetchall()}
        if "tz_offset_minutes" in cols:
            try:
                conn.execute("ALTER TABLE house_ai_config DROP COLUMN tz_offset_minutes")
            except sqlite3.OperationalError:
                # 极老 SQLite（<3.35）不支持 DROP COLUMN：跳过，环境通常 3.40+
                pass
        conn.execute("PRAGMA user_version = 10")
        conn.commit()
    finally:
        conn.close()
    return engine


def test_migration_v10_to_v11_backup_before_structure(monkeypatch):
    """合成 v10 形态库 → run_migrations → v11：tz 列补齐、备份先于结构变更、幂等。"""
    from app import migrations as mig

    tmp = tempfile.mkdtemp(prefix="tidy-mig11-")
    db_path = os.path.join(tmp, "tidy.db")
    engine = _synthesize_v10(db_path)

    # 前置校验：确实处于 v10 形态（无 tz 列）
    conn = sqlite3.connect(db_path)
    try:
        assert conn.execute("PRAGMA user_version").fetchone()[0] == 10
        cols = {r[1] for r in conn.execute("PRAGMA table_info(house_ai_config)")}
        assert "tz_offset_minutes" not in cols
    finally:
        conn.close()

    monkeypatch.setattr(mig, "DB_PATH", db_path)
    monkeypatch.setattr(mig, "engine", engine)

    logs = mig.run_migrations()
    assert any("backup" in l for l in logs), logs
    bak = next(l.split("-> ")[1].strip() for l in logs if "backup" in l)
    assert bak.endswith(".bak") and os.path.exists(bak), bak

    # 迁移后：版本=最新、tz 列补齐
    conn = sqlite3.connect(db_path)
    try:
        assert conn.execute("PRAGMA user_version").fetchone()[0] == mig.SCHEMA_VERSION
        cols = {r[1] for r in conn.execute("PRAGMA table_info(house_ai_config)")}
        assert "tz_offset_minutes" in cols
    finally:
        conn.close()

    # 备份先于结构变更：备份内仍是 v10 形态（无 tz 列、user_version=10）
    bak_conn = sqlite3.connect(bak)
    try:
        bak_cols = {r[1] for r in bak_conn.execute("PRAGMA table_info(house_ai_config)")}
        assert "tz_offset_minutes" not in bak_cols, "备份应捕获迁移前 v10 形态（无 tz 列）"
        assert bak_conn.execute("PRAGMA user_version").fetchone()[0] == 10
    finally:
        bak_conn.close()

    # 幂等重放：不报错、版本不变
    mig.run_migrations()
    conn = sqlite3.connect(db_path)
    try:
        assert conn.execute("PRAGMA user_version").fetchone()[0] == mig.SCHEMA_VERSION
    finally:
        conn.close()
