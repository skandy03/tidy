"""v1.13.0 A：schema v8→v9 迁移回放——ai_daily_usage 表 + house_ai_config.ai_daily_quota 列。

覆盖（与 test_z8_schema_v8.py 同构，回放路径独立验证）：
- 合成 v8 库（删 ai_daily_usage 表、删 house_ai_config.ai_daily_quota 列）→
  run_migrations → user_version=10、ai_daily_usage 表齐全、ai_daily_quota 加列、
  一致性备份 .bak 生成、幂等重放不报错且版本不变；
- v9 步骤的「加列」路径被真实覆盖：create_all 只补缺失表、不改已存在表的列，
  因此 ai_daily_quota 列必由 _v9_ai_daily_quota 的 ALTER TABLE 补上。

文件名 test_z12b_ 开头：test_z8_schema_v8 之后、test_z13 之前执行（互不依赖）。
"""
import os
import sqlite3
import tempfile

from sqlalchemy import create_engine

from app.database import Base
from app import models  # noqa: F401  确保模型注册（create_all 用）


def _synthesize_v8(db_path: str):
    """用真实元数据建全库，再删掉 v9 新增物，模拟一个 v8 库。"""
    engine = create_engine(f"sqlite:///{db_path}")
    Base.metadata.create_all(bind=engine)
    conn = sqlite3.connect(db_path)
    try:
        conn.execute("DROP TABLE IF EXISTS ai_daily_usage")
        cols = {r[1] for r in conn.execute("PRAGMA table_info(house_ai_config)").fetchall()}
        if "ai_daily_quota" in cols:
            try:
                conn.execute("ALTER TABLE house_ai_config DROP COLUMN ai_daily_quota")
            except sqlite3.OperationalError:
                # 极老 SQLite（<3.35）不支持 DROP COLUMN：跳过，环境通常 3.40+
                pass
        conn.execute("PRAGMA user_version = 8")
        conn.commit()
    finally:
        conn.close()
    return engine


def test_migration_v8_to_v9_replay_and_idempotent(monkeypatch):
    """合成 v8 形态库 → run_migrations → 最新版本：ai_daily_usage / 加列 / 备份 / 幂等。"""
    from app import migrations as mig

    tmp = tempfile.mkdtemp(prefix="tidy-mig9-")
    db_path = os.path.join(tmp, "tidy.db")
    engine = _synthesize_v8(db_path)

    # 前置校验：确实处于 v8 形态
    conn = sqlite3.connect(db_path)
    try:
        assert conn.execute("PRAGMA user_version").fetchone()[0] == 8
        tables = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        assert "ai_daily_usage" not in tables
        cols = {r[1] for r in conn.execute("PRAGMA table_info(house_ai_config)")}
        assert "ai_daily_quota" not in cols
    finally:
        conn.close()

    monkeypatch.setattr(mig, "DB_PATH", db_path)
    monkeypatch.setattr(mig, "engine", engine)

    logs = mig.run_migrations()
    assert any("backup" in l for l in logs), logs

    conn = sqlite3.connect(db_path)
    try:
        assert conn.execute("PRAGMA user_version").fetchone()[0] == mig.SCHEMA_VERSION
        tables = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        assert "ai_daily_usage" in tables
        cols = {r[1] for r in conn.execute("PRAGMA table_info(house_ai_config)")}
        assert "ai_daily_quota" in cols
    finally:
        conn.close()

    # 幂等重放：不报错、版本不变
    mig.run_migrations()
    conn = sqlite3.connect(db_path)
    try:
        assert conn.execute("PRAGMA user_version").fetchone()[0] == mig.SCHEMA_VERSION
    finally:
        conn.close()
