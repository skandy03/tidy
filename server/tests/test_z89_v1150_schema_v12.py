# -*- coding: utf-8 -*-
"""v1.15.0 批次 3：schema v12 迁移回放 + 价格整数化往返保真 + 默认家庭 membership 化。

覆盖：
- v11 → v12（合成旧库：删 v12 新增列、price 存回浮点元）→ 列补齐 + price 回填整数分
  + houses.is_default 回填到 owner membership + 备份先于结构变更 + 幂等重跑不二次乘 100；
- v10 → v12 连跳两条迁移路径；
- M1 软删写 deleted_at 且不动 updated_at（CAS 基准不漂）；移出回收站清空 deleted_at；
- M2 改量流水写 actor_id；
- M3 默认家庭：membership 优先、houses 列回退（双读兼容）；
- M4 价格：API 仍以「元」浮点往返、库内整数分、导出仍为元浮点（导出格式保持 v5）、
  换 id 导入后仍是分。
"""
import json
import os
import sqlite3
import tempfile
import uuid

from sqlalchemy import create_engine

from app.database import Base, SessionLocal
from app import models  # noqa: F401  确保模型注册（create_all 用）
from tests.collab_helpers import client, make_user, new_house, new_space

UNIQ = uuid.uuid4().hex[:8]

# v12 新增列（合成旧库时删掉）
V12_COLS = {
    "items": ("deleted_at", "currency"),
    "quantity_logs": ("actor_id",),
    "house_memberships": ("is_default",),
}


def _synthesize(db_path: str, version: int):
    """用真实元数据建全库，再删掉 v12 新增列（+ v11 的 tz 列），模拟旧库。"""
    engine = create_engine(f"sqlite:///{db_path}")
    Base.metadata.create_all(bind=engine)
    conn = sqlite3.connect(db_path)
    try:
        for table, cols in V12_COLS.items():
            have = {r[1] for r in conn.execute(f"PRAGMA table_info({table})").fetchall()}
            for c in cols:
                if c in have:
                    conn.execute(f"ALTER TABLE {table} DROP COLUMN {c}")
        if version <= 10:
            have = {r[1] for r in conn.execute("PRAGMA table_info(house_ai_config)").fetchall()}
            if "tz_offset_minutes" in have:
                conn.execute("ALTER TABLE house_ai_config DROP COLUMN tz_offset_minutes")
        conn.execute(f"PRAGMA user_version = {version}")
        conn.commit()
    finally:
        conn.close()
    return engine


def _seed_legacy(db_path: str) -> None:
    """旧库种一行数据：默认家庭 + owner membership + 浮点元价格物品 + 数量流水。"""
    conn = sqlite3.connect(db_path)
    try:
        conn.execute(
            "INSERT INTO users (id, username, hashed_password, token_version, created_at) "
            "VALUES ('u1','legacy_u','x',0,'2026-01-01 00:00:00')"
        )
        conn.execute(
            "INSERT INTO houses (id, name, is_default, created_at, updated_at) "
            "VALUES ('h1','旧家',1,'2026-01-01 00:00:00','2026-01-01 00:00:00')"
        )
        conn.execute(
            "INSERT INTO house_memberships (id, house_id, user_id, role, joined_at) "
            "VALUES ('m1','h1','u1','owner','2026-01-01 00:00:00')"
        )
        conn.execute(
            "INSERT INTO items (id, house_id, space_id, name, quantity, unit, price, "
            "tracking_mode, creator_id, created_at, updated_at) "
            "VALUES ('i1','h1','s1','旧物品',1,'个',12.5,'qty','u1',"
            "'2026-01-01 00:00:00','2026-01-01 00:00:00')"
        )
        conn.execute(
            "INSERT INTO quantity_logs (id, item_id, house_id, delta, before, after, source, created_at) "
            "VALUES ('q1','i1','h1',1,0,1,'manual','2026-01-01 00:00:00')"
        )
        conn.commit()
    finally:
        conn.close()


def _run_v12(version: int):
    """合成旧库 → 迁移到 v12，返回 (logs, bak_path, db_path)。"""
    from app import migrations as mig

    tmp = tempfile.mkdtemp(prefix=f"tidy-mig12-{version}-")
    db_path = os.path.join(tmp, "tidy.db")
    engine = _synthesize(db_path, version)
    _seed_legacy(db_path)

    mig.DB_PATH = db_path
    mig.engine = engine
    logs = mig.run_migrations()
    bak = next((l.split("-> ")[1].strip() for l in logs if "backup" in l), None)
    return logs, bak, db_path, mig


def test_migration_v11_to_v12_backfill_and_idempotent():
    logs, bak, db_path, mig = _run_v12(11)
    assert bak and bak.endswith(".bak") and os.path.exists(bak), logs
    assert "pre-v12" in os.path.basename(bak), bak

    conn = sqlite3.connect(db_path)
    try:
        assert conn.execute("PRAGMA user_version").fetchone()[0] == 12
        items_cols = {r[1] for r in conn.execute("PRAGMA table_info(items)")}
        assert {"deleted_at", "currency"} <= items_cols
        assert "actor_id" in {r[1] for r in conn.execute("PRAGMA table_info(quantity_logs)")}
        mem_cols = {r[1] for r in conn.execute("PRAGMA table_info(house_memberships)")}
        assert "is_default" in mem_cols
        # price：12.5 元 → 1250 分（整数）
        price, typ = conn.execute("SELECT price, typeof(price) FROM items WHERE id='i1'").fetchone()
        assert price == 1250 and typ == "integer", (price, typ)
        # M3 回填：houses.is_default=1 → owner membership.is_default=1
        assert conn.execute(
            "SELECT is_default FROM house_memberships WHERE id='m1'"
        ).fetchone()[0] == 1
    finally:
        conn.close()

    # 备份先于结构变更：备份内仍是 v11 形态（无 deleted_at、user_version=11）
    bconn = sqlite3.connect(bak)
    try:
        bcols = {r[1] for r in bconn.execute("PRAGMA table_info(items)")}
        assert "deleted_at" not in bcols, "备份应捕获迁移前 v11 形态"
        assert bconn.execute("PRAGMA user_version").fetchone()[0] == 11
    finally:
        bconn.close()

    # 幂等重跑：不报错、版本不变、price 不二次 ×100
    mig.run_migrations()
    conn = sqlite3.connect(db_path)
    try:
        assert conn.execute("PRAGMA user_version").fetchone()[0] == 12
        assert conn.execute("SELECT price FROM items WHERE id='i1'").fetchone()[0] == 1250
    finally:
        conn.close()


def test_migration_v10_to_v12_two_hops():
    logs, bak, db_path, mig = _run_v12(10)
    assert bak and os.path.exists(bak), logs
    conn = sqlite3.connect(db_path)
    try:
        assert conn.execute("PRAGMA user_version").fetchone()[0] == 12
        tz_cols = {r[1] for r in conn.execute("PRAGMA table_info(house_ai_config)")}
        assert "tz_offset_minutes" in tz_cols
        assert conn.execute("SELECT price FROM items WHERE id='i1'").fetchone()[0] == 1250
    finally:
        conn.close()


def _mk_item(h: dict, price: float | None = None) -> dict:
    house_id = new_house(h, f"价格家_{UNIQ}_{uuid.uuid4().hex[:4]}")
    space_id = new_space(h, house_id, "柜子")
    body = {"house_id": house_id, "space_id": space_id,
            "name": f"牛奶_{UNIQ}", "quantity": 1}
    if price is not None:
        body["price"] = price
    r = client.post("/api/items", json=body, headers=h)
    assert r.status_code in (200, 201), r.text
    return r.json()


def test_price_api_yuan_db_cents_and_export_roundtrip():
    h, _ = make_user(f"m4_owner_{UNIQ}")
    it = _mk_item(h, 12.35)
    assert it["price"] == 12.35 and it["currency"] == "CNY"
    with SessionLocal() as db:
        row = db.get(models.Item, it["id"])
        assert row.price == 1235, row.price

    # 编辑改价：元 → 分，再读回仍是元
    put = client.put(
        f"/api/items/{it['id']}",
        json={"house_id": it["house_id"], "space_id": it["space_id"], "name": it["name"],
              "quantity": 1, "price": 20.5},
        headers=h,
    )
    assert put.status_code == 200, put.text
    assert put.json()["price"] == 20.5
    with SessionLocal() as db:
        assert db.get(models.Item, it["id"]).price == 2050

    # 导出格式仍是 v5、price 为「元」浮点
    m = json.loads(client.get("/api/export", headers=h).content)
    assert m["schema_version"] == 5
    exp = next(x for x in m["tables"]["items"] if x["id"] == it["id"])
    assert exp["price"] == 20.5 and isinstance(exp["price"], float), exp["price"]

    # 往返：换 id 导入 → 新行同样落整数分
    src = json.dumps(m, ensure_ascii=False)
    id_map = {
        row["id"]: uuid.uuid4().hex
        for table in m["tables"] for row in m["tables"][table] if row.get("id")
    }
    for old, new in id_map.items():
        src = src.replace(old, new)
    m2 = json.loads(src)
    m2["tables"].pop("app_notifications", None)
    new_id = id_map[it["id"]]
    body = ("m4.json", json.dumps(m2, ensure_ascii=False).encode(), "application/json")
    r = client.post("/api/import?dry_run=false", files={"file": body}, headers=h)
    assert r.status_code == 200, r.text
    with SessionLocal() as db:
        row = db.get(models.Item, new_id)
        assert row is not None and row.price == 2050, row.price if row else None


def test_soft_delete_sets_deleted_at_without_touching_updated_at():
    h, _ = make_user(f"m1_owner_{UNIQ}")
    it = _mk_item(h, 3.0)
    with SessionLocal() as db:
        before = db.get(models.Item, it["id"]).updated_at
    r = client.delete(f"/api/items/{it['id']}", headers=h)
    assert r.status_code == 204, r.text
    with SessionLocal() as db:
        row = db.get(models.Item, it["id"])
        assert row.deleted_at is not None
        assert row.updated_at == before, "软删不得刷新 updated_at（CAS 基准）"
    # 移出回收站 → deleted_at 清空
    with SessionLocal() as db:
        row = db.get(models.Item, it["id"])
        target = row.original_space_id
    mv = client.post(f"/api/items/{it['id']}/move", json={"space_id": target}, headers=h)
    assert mv.status_code == 200, mv.text
    with SessionLocal() as db:
        assert db.get(models.Item, it["id"]).deleted_at is None


def test_quantity_log_records_actor():
    h, uid = make_user(f"m2_owner_{UNIQ}")
    it = _mk_item(h)
    r = client.post(f"/api/items/{it['id']}/quantity", json={"delta": 2}, headers=h)
    assert r.status_code == 200, r.text
    with SessionLocal() as db:
        log = (
            db.query(models.QuantityLog)
            .filter(models.QuantityLog.item_id == it["id"])
            .order_by(models.QuantityLog.created_at.desc())
            .first()
        )
        assert log is not None and log.actor_id == uid


def test_default_house_membership_preferred_with_house_fallback():
    h, uid = make_user(f"m3_owner_{UNIQ}")
    ha = new_house(h, f"默认A_{UNIQ}")
    hb = new_house(h, f"默认B_{UNIQ}")
    r = client.put(f"/api/houses/{ha}", json={"name": f"默认A_{UNIQ}", "is_default": True}, headers=h)
    assert r.status_code == 200, r.text
    assert r.json()["is_default"] is True

    listed = {x["id"]: x["is_default"] for x in client.get("/api/houses", headers=h).json()}
    assert listed[ha] is True and listed[hb] is False

    # 只改 houses 列（模拟旧数据/旧版本写入）：membership 未标记时仍回退读出 True
    with SessionLocal() as db:
        db.query(models.House).filter(models.House.id == ha).update(
            {models.House.is_default: True}, synchronize_session=False
        )
        db.query(models.House).filter(models.House.id == hb).update(
            {models.House.is_default: True}, synchronize_session=False
        )
        db.query(models.HouseMembership).filter(
            models.HouseMembership.user_id == uid
        ).update({models.HouseMembership.is_default: False}, synchronize_session=False)
        db.commit()
    listed = {x["id"]: x["is_default"] for x in client.get("/api/houses", headers=h).json()}
    assert listed[ha] is True and listed[hb] is True, "houses 列回退读失败"
