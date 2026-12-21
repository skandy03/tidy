"""v1.11.7 P2-3：v6→v7 两步骤迁移回放（users.avatar_file 列 + house_ai_config 表）。

背景：v7 是唯一「一个版本号内两步」的迁移（_v7_user_avatar + _v7_house_ai_config），
此前无 v6→v7 回放测试；v8 已有 test_z8_schema_v8 覆盖，v7 是缺口。
house_ai_config **无 ORM 模型**（不进 create_all），只能由迁移步骤建表——
故回放必须真跑 run_migrations，不能靠 create_all 兜住。

覆盖：
- 合成 v6 形态库 → run_migrations → user_version=8、v7 两步均执行且按序、
  avatar_file 列加到既有行（老行补 NULL 不报错）、house_ai_config 表含 4 列；
- 迁移前一致性备份 .bak 生成；
- 幂等重放：不报错、版本不变、不再重复 apply。

文件名 test_z11_ 开头：在 test_smoke 之后执行。
"""
import os
import sqlite3
import tempfile

from sqlalchemy import create_engine

from app.database import Base
from app import migrations as mig

V8_TABLES = [
    "inventory_sessions",
    "inventory_assignments",
    "inventory_checks",
    "item_loans",
    "loan_lines",
    "loan_events",
]
AI_CONFIG_COLS = {"house_id", "config_json", "updated_at", "updated_by"}


def _drop_column(conn, table, column):
    cols = {r[1] for r in conn.execute(f"PRAGMA table_info({table})").fetchall()}
    if column in cols:
        conn.execute(f"ALTER TABLE {table} DROP COLUMN {column}")


def _synthesize_v6_db(db_path: str) -> None:
    """用真实元数据建全库，再删掉 v7/v8 产物 + 插入既有用户，模拟 v6 旧库。"""
    engine = create_engine(f"sqlite:///{db_path}")
    Base.metadata.create_all(bind=engine)
    engine.dispose()
    conn = sqlite3.connect(db_path)
    try:
        # v8 六表依赖逆序删；house_ai_config 无 ORM 模型（create_all 本就不建），仍兜底删
        for t in reversed(V8_TABLES):
            conn.execute(f"DROP TABLE IF EXISTS {t}")
        conn.execute("DROP TABLE IF EXISTS house_ai_config")
        _drop_column(conn, "users", "avatar_file")
        _drop_column(conn, "items", "tracking_mode")
        # 既有用户行：验证 ALTER ADD COLUMN 后老行补 NULL 而非报错
        conn.execute(
            "INSERT INTO users (id, username, hashed_password, token_version, created_at) "
            "VALUES ('u6', 'olduser', 'x', 0, '2026-01-01 00:00:00')"
        )
        conn.execute("PRAGMA user_version = 6")
        conn.commit()
    finally:
        conn.close()


def test_migration_v6_to_v7_two_step_replay(monkeypatch):
    """合成 v6 库 → run_migrations → v7 两步 + v8 全应用 → 幂等。"""
    tmp = tempfile.mkdtemp(prefix="tidy-mig7-")
    db_path = os.path.join(tmp, "tidy.db")
    _synthesize_v6_db(db_path)

    engine = create_engine(f"sqlite:///{db_path}")
    monkeypatch.setattr(mig, "DB_PATH", db_path)
    monkeypatch.setattr(mig, "engine", engine)

    logs = mig.run_migrations()

    # v7 两步均执行，且按 _migrations() 声明顺序（avatar 先、ai_config 后）
    avatar_i = next(i for i, l in enumerate(logs) if "_v7_user_avatar" in l)
    ai_i = next(i for i, l in enumerate(logs) if "_v7_house_ai_config" in l)
    assert avatar_i < ai_i, logs
    # 迁移前备份生成（current=6 > 0）
    assert any("backup" in l for l in logs), logs

    conn = sqlite3.connect(db_path)
    try:
        assert conn.execute("PRAGMA user_version").fetchone()[0] == mig.SCHEMA_VERSION
        tables = {
            r[0]
            for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()
        }
        # v7 步骤一：users.avatar_file 加列，既有行补 NULL 不报错
        ucols = {r[1] for r in conn.execute("PRAGMA table_info(users)").fetchall()}
        assert "avatar_file" in ucols, ucols
        row = conn.execute("SELECT avatar_file FROM users WHERE id='u6'").fetchone()
        assert row == (None,), row
        # v7 步骤二：house_ai_config 表（无 ORM 模型，只能由迁移建）
        assert "house_ai_config" in tables, f"house_ai_config 未建：{sorted(tables)}"
        cols = {r[1] for r in conn.execute("PRAGMA table_info(house_ai_config)").fetchall()}
        assert AI_CONFIG_COLS <= cols, cols
        # v8 一并跟上（当前版本 8）
        assert set(V8_TABLES) <= tables
        icol = {r[1] for r in conn.execute("PRAGMA table_info(items)").fetchall()}
        assert "tracking_mode" in icol
    finally:
        conn.close()

    # 幂等重放：不报错、版本不变、不重复 apply
    logs2 = mig.run_migrations()
    assert not any("applied" in l for l in logs2), logs2
    conn = sqlite3.connect(db_path)
    try:
        assert conn.execute("PRAGMA user_version").fetchone()[0] == mig.SCHEMA_VERSION
    finally:
        conn.close()


def test_v7_steps_are_registered_and_ordered():
    """_migrations()[7] 恰为两步且顺序 avatar→ai_config（回归：不可并成一步或调序）。"""
    steps = mig._migrations()[7]
    names = [fn.__name__ for fn in steps]
    assert names == ["_v7_user_avatar", "_v7_house_ai_config"], names
