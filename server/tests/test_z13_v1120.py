# -*- coding: utf-8 -*-
"""v1.12.0 批次 A：schema v10 迁移回放 + Space 搬家箱双字段 + 旧 App 写保护。

覆盖（执行细化_v1210.md A-6）：
- v9 带数据 → v10：两表两列全建、既有行 is_box 回填 0、备份 .bak、三步按序、幂等；
- 步骤注册与顺序；
- POST 带 is_box/box_no 往返（box_no 规范化大写）；
- 旧 App PUT 不带 is_box/box_no 不清标记；带 is_box=false 只清标记、保留 box_no；
- 非法 box_no 400；
- 空间整树跨家庭转移 / 物品跨家庭移动时 item_documents.house_id 冗余同步。

文件名 test_z13_ 开头：在 test_z12 之后执行。
"""
import os
import sqlite3
import tempfile

from sqlalchemy import create_engine

from app.database import Base, SessionLocal
from app import migrations as mig
from app import models
from tests.collab_helpers import client, make_user, new_house, new_space, new_item

DOC_COLS = {
    "id", "item_id", "house_id", "filename", "original_name",
    "display_name", "mime", "size", "uploaded_by", "created_at",
}


def _drop_column(conn, table, column):
    """DROP COLUMN（SQLite 3.40+）。失败（极老 SQLite）则保留列——幂等断言仍成立。"""
    cols = {r[1] for r in conn.execute(f"PRAGMA table_info({table})").fetchall()}
    if column in cols:
        try:
            conn.execute(f"ALTER TABLE {table} DROP COLUMN {column}")
        except sqlite3.OperationalError:
            pass


def _insert_space_row(conn, sid="s10", house_id="h10", name="老空间", user_id="u10"):
    conn.execute(
        "INSERT INTO users (id, username, hashed_password, token_version, created_at) "
        f"VALUES ('{user_id}', 'oldbox', 'x', 0, '2026-01-01 00:00:00')"
    )
    conn.execute(
        "INSERT INTO houses (id, name, is_default, created_at, updated_at) "
        f"VALUES ('{house_id}', '老家庭', 0, '2026-01-01 00:00:00', '2026-01-01 00:00:00')"
    )
    conn.execute(
        "INSERT INTO spaces (id, house_id, name, type, owner_id, created_at, updated_at) "
        f"VALUES ('{sid}', '{house_id}', '{name}', 'room', '{user_id}', "
        "'2026-01-01 00:00:00', '2026-01-01 00:00:00')"
    )


def test_v10_migration_replay(monkeypatch):
    """合成 v9 库（删 v10 产物 + 既有行）→ run_migrations → v10 三步骤按序 + 幂等。"""
    tmp = tempfile.mkdtemp(prefix="tidy-mig10-")
    db_path = os.path.join(tmp, "tidy.db")

    engine = create_engine(f"sqlite:///{db_path}")
    Base.metadata.create_all(bind=engine)
    engine.dispose()

    conn = sqlite3.connect(db_path)
    try:
        conn.execute("DROP TABLE IF EXISTS item_documents")
        conn.execute("DROP TABLE IF EXISTS house_barcode_config")
        _drop_column(conn, "spaces", "is_box")
        _drop_column(conn, "spaces", "box_no")
        _insert_space_row(conn)
        conn.execute("PRAGMA user_version = 9")
        conn.commit()
    finally:
        conn.close()

    engine = create_engine(f"sqlite:///{db_path}")
    monkeypatch.setattr(mig, "DB_PATH", db_path)
    monkeypatch.setattr(mig, "engine", engine)

    logs = mig.run_migrations()

    i1 = next(i for i, l in enumerate(logs) if "_v10_item_documents" in l)
    i2 = next(i for i, l in enumerate(logs) if "_v10_spaces_box" in l)
    i3 = next(i for i, l in enumerate(logs) if "_v10_house_barcode_config" in l)
    assert i1 < i2 < i3, logs
    assert any("backup" in l for l in logs), logs

    conn = sqlite3.connect(db_path)
    try:
        assert conn.execute("PRAGMA user_version").fetchone()[0] == mig.SCHEMA_VERSION
        tables = {
            r[0]
            for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()
        }
        assert "item_documents" in tables, tables
        assert "house_barcode_config" in tables, tables
        dcols = {r[1] for r in conn.execute("PRAGMA table_info(item_documents)").fetchall()}
        assert DOC_COLS <= dcols, dcols
        scols = {r[1] for r in conn.execute("PRAGMA table_info(spaces)").fetchall()}
        assert "is_box" in scols and "box_no" in scols, scols
        row = conn.execute("SELECT is_box, box_no FROM spaces WHERE id='s10'").fetchone()
        assert row[0] == 0 and row[1] is None, row  # 既有行回填 is_box=0 / box_no=NULL
    finally:
        conn.close()

    logs2 = mig.run_migrations()
    assert not any("applied" in l for l in logs2), logs2
    engine.dispose()


def test_v10_steps_are_registered_and_ordered():
    """_migrations()[10] 恰为三步且顺序 item_documents→spaces_box→barcode_config。"""
    steps = mig._migrations()[10]
    names = [f.__name__ for f in steps]
    assert names == [
        "_v10_item_documents",
        "_v10_spaces_box",
        "_v10_house_barcode_config",
    ], names


def test_space_box_fields_roundtrip():
    """POST 带 is_box=true, box_no 小写 → 返回规范化大写；GET 列表带出。"""
    h, _uid = make_user("v1120_box_rt")
    house_id = new_house(h, "搬家箱往返")
    r = client.post(
        "/api/spaces",
        json={
            "house_id": house_id, "name": "一号箱", "type": "container",
            "is_box": True, "box_no": "bx-7k2m",
        },
        headers=h,
    )
    assert r.status_code in (200, 201), r.text
    body = r.json()
    assert body["is_box"] is True, body
    assert body["box_no"] == "BX-7K2M", body

    r2 = client.get("/api/spaces?house_id=" + house_id, headers=h)
    assert r2.status_code == 200, r2.text
    row = next(s for s in r2.json() if s["id"] == body["id"])
    assert row["is_box"] is True and row["box_no"] == "BX-7K2M", row


def test_old_app_put_does_not_clear_box_flags():
    """旧 App PUT 不带 is_box/box_no 不清标记；带 is_box=false 只清标记、box_no 保留。"""
    h, _uid = make_user("v1120_box_oldapp")
    house_id = new_house(h, "写保护")
    space_id = new_space(h, house_id, "保护箱", type="container")

    r = client.put(
        f"/api/spaces/{space_id}",
        json={
            "house_id": house_id, "name": "保护箱", "type": "container",
            "is_box": True, "box_no": "BX-AB12",
        },
        headers=h,
    )
    assert r.status_code == 200, r.text
    assert r.json()["is_box"] is True and r.json()["box_no"] == "BX-AB12", r.json()

    # 模拟旧 APK：不带 is_box/box_no 两个键（其余字段齐全）
    r2 = client.put(
        f"/api/spaces/{space_id}",
        json={"house_id": house_id, "name": "保护箱", "type": "container"},
        headers=h,
    )
    assert r2.status_code == 200, r2.text

    g = client.get("/api/spaces?house_id=" + house_id, headers=h).json()
    row = next(s for s in g if s["id"] == space_id)
    assert row["is_box"] is True, row  # 未被旧 App PUT 静默清掉
    assert row["box_no"] == "BX-AB12", row

    # 显式 is_box=false：清标记但 box_no 保留（历史可追溯）
    r3 = client.put(
        f"/api/spaces/{space_id}",
        json={
            "house_id": house_id, "name": "保护箱", "type": "container", "is_box": False,
        },
        headers=h,
    )
    assert r3.status_code == 200, r3.text
    g2 = client.get("/api/spaces?house_id=" + house_id, headers=h).json()
    row2 = next(s for s in g2 if s["id"] == space_id)
    assert row2["is_box"] is False, row2
    assert row2["box_no"] == "BX-AB12", row2


def test_box_no_invalid_rejected():
    """非法 box_no（含空格/!）→ 400。"""
    h, _uid = make_user("v1120_box_invalid")
    house_id = new_house(h, "非法箱号")
    r = client.post(
        "/api/spaces",
        json={
            "house_id": house_id, "name": "坏箱", "type": "container", "box_no": "bad name!",
        },
        headers=h,
    )
    assert r.status_code == 400, r.text


def test_space_move_house_syncs_document_house():
    """空间整树跨家庭转移 → item_documents.house_id 冗余随物品同步。"""
    h, _uid = make_user("v1120_move_space")
    house_a = new_house(h, "源家A")
    house_b = new_house(h, "目标家B")
    space_a = new_space(h, house_a, "整树根")
    item_a = new_item(h, house_a, space_a, "箱内物")
    with SessionLocal() as db:
        db.add(
            models.ItemDocument(
                id="doc-ms-1", item_id=item_a, house_id=house_a,
                filename="doc-ms-1.pdf", original_name="说明书.pdf",
                mime="application/pdf", size=1024, uploaded_by=_uid,
            )
        )
        db.commit()

    r = client.post(f"/api/spaces/{space_a}/move-house", json={"house_id": house_b}, headers=h)
    assert r.status_code == 200, r.text

    with SessionLocal() as db:
        doc = db.get(models.ItemDocument, "doc-ms-1")
        assert doc is not None and doc.house_id == house_b, doc.house_id if doc else None


def test_item_move_syncs_document_house():
    """物品跨家庭移动（target 空间属他家）→ item_documents.house_id 同步。"""
    h, _uid = make_user("v1120_move_item")
    house_a = new_house(h, "物品源家")
    house_b = new_house(h, "物品目标家")
    space_a = new_space(h, house_a, "源空间")
    space_b = new_space(h, house_b, "目标空间")
    item_a = new_item(h, house_a, space_a, "移动物")
    with SessionLocal() as db:
        db.add(
            models.ItemDocument(
                id="doc-mi-1", item_id=item_a, house_id=house_a,
                filename="doc-mi-1.jpg", original_name="收据.jpg",
                mime="image/jpeg", size=2048, uploaded_by=_uid,
            )
        )
        db.commit()

    r = client.post(f"/api/items/{item_a}/move", json={"space_id": space_b}, headers=h)
    assert r.status_code == 200, r.text

    with SessionLocal() as db:
        doc = db.get(models.ItemDocument, "doc-mi-1")
        assert doc is not None and doc.house_id == house_b, doc.house_id if doc else None
