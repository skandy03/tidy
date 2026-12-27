"""v1.11.0 S1：schema v7→v8——6 张新表（分工盘点 + 借出归还）+ items.tracking_mode。

覆盖：
- 合成 v7 库 → run_migrations → user_version=8、6 表齐全、items.tracking_mode 加列、
  既有行回填 'qty'、一致性备份 .bak 生成、幂等重放；
- 全新库 create_all 后共 25 张表；
- ORM 六表往返：默认 status/计数方式、日历日期 due_date 字符串往返；
- 唯一约束：inventory_checks (assignment_id, item_id)、
  inventory_assignments (session_id, assignee_user_id, space_id) 触发 IntegrityError。

文件名 test_z8_ 开头：在 test_smoke 之后执行（smoke 注册首用户，本模块复用 login）。
"""
import json
import os
import sqlite3
import tempfile

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.exc import IntegrityError

from app.database import Base, SessionLocal
from app import models
from app.main import app

client = TestClient(app)
client.__enter__()

NEW_TABLES = [
    "inventory_sessions",
    "inventory_assignments",
    "inventory_checks",
    "item_loans",
    "loan_lines",
    "loan_events",
]
# 25 = 19 旧表（v10 起含 item_documents/house_barcode_config）+ 6 新表；
# +1 = v1.13.11 第 2 项新增 idempotency_keys（幂等键，create_all 自动补建）
EXPECTED_TOTAL_TABLES = 26


# ---------- 1. v7→v8 迁移回放 + 幂等 ----------

def test_migration_v7_to_v8_replay_and_idempotent(monkeypatch):
    """合成 v7 形态库 → run_migrations → v8：6 表 / tracking_mode 回填 / 备份 / 幂等。"""
    from app import migrations as mig

    tmp = tempfile.mkdtemp(prefix="tidy-mig8-")
    db_path = os.path.join(tmp, "tidy.db")

    # 用真实元数据建全库，再删掉 v8 新增物，模拟一个 v7 库
    engine = create_engine(f"sqlite:///{db_path}")
    Base.metadata.create_all(bind=engine)
    conn = sqlite3.connect(db_path)
    try:
        for t in reversed(NEW_TABLES):  # 依赖逆序删
            conn.execute(f"DROP TABLE IF EXISTS {t}")
        # SQLite 3.35+ 支持 DROP COLUMN；若环境过旧则重建 items 表
        cols = [r[1] for r in conn.execute("PRAGMA table_info(items)").fetchall()]
        if "tracking_mode" in cols:
            try:
                conn.execute("ALTER TABLE items DROP COLUMN tracking_mode")
            except sqlite3.OperationalError:
                # 极老 SQLite：手工重建（跳过，本环境通常 3.40+）
                pass
        # 插入一条既有物品（不含 tracking_mode 列），验证回填 'qty'
        conn.execute(
            "INSERT INTO items (id, house_id, space_id, name, quantity, unit, "
            "creator_id, created_at, updated_at) "
            "VALUES ('i1', 'h1', 's1', '旧物', 3, '个', 'u1', '2026-01-01', '2026-01-01')"
        )
        conn.execute("PRAGMA user_version = 7")
        conn.commit()
    finally:
        conn.close()

    monkeypatch.setattr(mig, "DB_PATH", db_path)
    monkeypatch.setattr(mig, "engine", engine)

    logs = mig.run_migrations()
    assert any("backup" in l for l in logs), logs

    conn = sqlite3.connect(db_path)
    try:
        assert conn.execute("PRAGMA user_version").fetchone()[0] == mig.SCHEMA_VERSION
        tables = {
            r[0]
            for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()
        }
        assert set(NEW_TABLES) <= tables
        cols = {r[1] for r in conn.execute("PRAGMA table_info(items)").fetchall()}
        assert "tracking_mode" in cols
        row = conn.execute("SELECT tracking_mode FROM items WHERE id='i1'").fetchone()
        assert row is not None and row[0] == "qty", row
    finally:
        conn.close()

    # 幂等重放：不报错、版本不变
    mig.run_migrations()
    conn = sqlite3.connect(db_path)
    try:
        assert conn.execute("PRAGMA user_version").fetchone()[0] == mig.SCHEMA_VERSION
    finally:
        conn.close()


def test_fresh_create_all_yields_26_tables():
    """全新库 create_all 后表数 = 26（19 旧 + 6 新 + idempotency_keys）。"""
    tmp = tempfile.mkdtemp(prefix="tidy-mig8b-")
    db_path = os.path.join(tmp, "tidy.db")
    engine = create_engine(f"sqlite:///{db_path}")
    Base.metadata.create_all(bind=engine)
    conn = sqlite3.connect(db_path)
    try:
        n = conn.execute(
            "SELECT count(*) FROM sqlite_master WHERE type='table'"
        ).fetchone()[0]
        assert n == EXPECTED_TOTAL_TABLES, n
    finally:
        conn.close()


# ---------- 2. ORM 六表往返 ----------

def _headers() -> dict:
    r = client.post("/api/auth/register", json={"username": "admin", "password": "pass-123456"})
    if r.status_code != 201:
        r = client.post("/api/auth/login", data={"username": "admin", "password": "pass-123456"})
    assert r.status_code in (200, 201), r.text
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


def _new_house(name: str) -> str:
    """走 API 建一个真实家庭，返回 house_id（新表 house_id 带 FK，必须指向真实行）。"""
    h = _headers()
    r = client.post("/api/houses", json={"name": name}, headers=h)
    assert r.status_code in (200, 201), r.text
    return r.json()["id"]


def test_orm_roundtrip_all_six_tables():
    """通过 ORM 建 session/assignment/check + loan/line/event，读回校验默认值与日期串。"""
    house_id = _new_house("v8往返家庭")
    with SessionLocal() as db:
        user_id, space_id, item_id = "u-r1", "s-r1", "i-r1"
        # 依赖父表
        sess = models.InventorySession(
            id="sess-r1", house_id=house_id, space_id=space_id,
            title="客厅清点", due_date="2026-12-25", created_by=user_id,
        )
        db.add(sess)
        db.flush()

        asg = models.InventoryAssignment(
            id="asg-r1", session_id=sess.id, house_id=house_id,
            assignee_user_id=user_id, space_id=space_id,
            expected_item_ids=json.dumps([item_id]), total_count=1,
        )
        db.add(asg)
        db.flush()

        chk = models.InventoryCheck(
            id="chk-r1", assignment_id=asg.id, session_id=sess.id,
            item_id=item_id, result="present", checked_by=user_id,
        )
        db.add(chk)

        loan = models.ItemLoan(
            id="loan-r1", house_id=house_id, item_id=item_id,
            borrower_user_id=user_id, borrower_name_snapshot="小明",
            quantity=2, due_date="2026-12-31", loaned_by=user_id,
        )
        db.add(loan)
        db.flush()

        line = models.LoanLine(
            id="line-r1", loan_id=loan.id, item_id=item_id, quantity=2,
        )
        db.add(line)
        db.flush()

        evt = models.LoanEvent(
            id="evt-r1", loan_id=loan.id, line_id=line.id,
            event_type="created", actor_user_id=user_id, quantity=2,
        )
        db.add(evt)
        db.commit()

    with SessionLocal() as db:
        sess = db.get(models.InventorySession, "sess-r1")
        assert sess.status == "active"
        assert sess.due_date == "2026-12-25"  # 日历日期字符串往返

        asg = db.get(models.InventoryAssignment, "asg-r1")
        assert asg.status == "pending"
        assert asg.found_count == 0 and asg.skipped_count == 0

        chk = db.get(models.InventoryCheck, "chk-r1")
        assert chk.result == "present"

        loan = db.get(models.ItemLoan, "loan-r1")
        assert loan.status == "active"
        assert loan.returned_quantity == 0
        assert loan.due_date == "2026-12-31"

        line = db.get(models.LoanLine, "line-r1")
        assert line.status == "active" and line.returned_quantity == 0

        evt = db.get(models.LoanEvent, "evt-r1")
        assert evt.event_type == "created"

        # items.tracking_mode 默认 qty
        item = models.Item(
            id="i-r1", house_id=house_id, space_id="s-r1", name="电池",
            quantity=1, creator_id="u-r1",
        )
        db.add(item)
        db.commit()
        assert db.get(models.Item, "i-r1").tracking_mode == "qty"


def test_unique_constraints_enforced():
    """checks (assignment_id,item_id) 与 assignments 三元组唯一约束触发 IntegrityError。"""
    house_id = _new_house("v8唯一约束家庭")
    with SessionLocal() as db:
        sess = models.InventorySession(
            id="sess-u1", house_id=house_id, space_id="s-u1",
            title="唯一约束", created_by="u-u1",
        )
        db.add(sess)
        db.flush()
        asg = models.InventoryAssignment(
            id="asg-u1", session_id=sess.id, house_id=house_id,
            assignee_user_id="u-u1", space_id="s-u1",
            expected_item_ids=json.dumps(["i-u1"]), total_count=1,
        )
        db.add(asg)
        db.flush()

        db.add(models.InventoryCheck(
            id="chk-u1", assignment_id=asg.id, session_id=sess.id,
            item_id="i-u1", result="present", checked_by="u-u1",
        ))
        with pytest.raises(IntegrityError):
            db.add(models.InventoryCheck(
                id="chk-u2", assignment_id=asg.id, session_id=sess.id,
                item_id="i-u1", result="missing", checked_by="u-u1",
            ))
            db.commit()
        db.rollback()

        with pytest.raises(IntegrityError):
            db.add(models.InventoryAssignment(
                id="asg-u2", session_id=sess.id, house_id=house_id,
                assignee_user_id="u-u1", space_id="s-u1",
                expected_item_ids=json.dumps([]), total_count=0,
            ))
            db.commit()
        db.rollback()
