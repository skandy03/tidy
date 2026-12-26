# -*- coding: utf-8 -*-
"""v1.13.8 第 5 项：零家庭恢复导入、通知 owner 重映射、数量流水往返、三档派生图 stem、
WAL 备份文档。所有断言按本次精确 id 过滤。
"""
import io
import json
import os
import uuid
import zipfile

from app import models
from app.database import IMAGES_DIR, MEDIUM_DIR, THUMBS_DIR
from app.database import SessionLocal
from tests.collab_helpers import client, make_user, new_house, new_item, new_space

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))


def _tag(prefix: str) -> str:
    return f"z35-{prefix}-{uuid.uuid4().hex[:8]}"


def test_01_zero_house_restore_owner_remap_and_quantity_logs():
    owner_h, owner_id = make_user(_tag("owner"))
    house = new_house(owner_h, _tag("h"))
    space = new_space(owner_h, house, _tag("s"))
    item = new_item(owner_h, house, space, _tag("item"), quantity=5)
    client.post(f"/api/items/{item}/quantity", json={"delta": -1}, headers=owner_h)
    with SessionLocal() as db:
        log = db.query(models.QuantityLog).filter(models.QuantityLog.item_id == item).first()
        assert log is not None and log.delta == -1
        log_id = log.id
        notif_id = _tag("notif")
        db.add(models.AppNotification(
            id=notif_id, title="到期", body="body", type="expire",
            owner_id=owner_id, item_id=item,
        ))
        db.commit()
    r = client.get("/api/export", headers=owner_h)
    assert r.status_code == 200, r.text
    manifest = r.json()
    assert manifest["schema_version"] == 5
    assert any(x["id"] == log_id for x in manifest["tables"]["quantity_logs"])

    # 全新注册、无任何家庭资格的用户导入他人仍存在的家庭 → 403（归属闸在 reuse 之前）
    fresh_h, fresh_id = make_user(_tag("fresh"))
    r = client.post("/api/import?dry_run=false", files={
        "file": ("steal.json", json.dumps(manifest).encode(), "application/json")
    }, headers=fresh_h)
    assert r.status_code == 403, r.text

    # 模拟在新 NAS / 空库上恢复：先清掉源库对应家庭与独立表行
    assert client.delete(f"/api/houses/{house}", headers=owner_h).status_code == 204
    with SessionLocal() as db:
        db.query(models.AppNotification).filter(models.AppNotification.id == notif_id).delete()
        db.query(models.QuantityLog).filter(models.QuantityLog.id == log_id).delete()
        db.commit()

    r = client.post("/api/import?dry_run=false", files={
        "file": ("restore.json", json.dumps(manifest).encode(), "application/json")
    }, headers=fresh_h)
    assert r.status_code == 200, r.text
    with SessionLocal() as db:
        m = db.query(models.HouseMembership).filter(
            models.HouseMembership.house_id == house,
            models.HouseMembership.user_id == fresh_id,
        ).first()
        assert m is not None and m.role == "owner"
        n = db.get(models.AppNotification, notif_id)
        assert n is not None and n.owner_id == fresh_id
        restored = db.query(models.QuantityLog).filter(models.QuantityLog.id == log_id).first()
        assert restored is not None and restored.delta == -1


def test_02_derived_stems_in_export_zip_and_wal_doc():
    h, _ = make_user(_tag("imgowner"))
    house = new_house(h, _tag("ih"))
    space = new_space(h, house, _tag("is"))
    stem = _tag("img")
    orig = IMAGES_DIR / f"{stem}.webp"
    med = MEDIUM_DIR / f"{stem}_m.webp"
    thm = THUMBS_DIR / f"{stem}_t.webp"
    for p in (orig, med, thm):
        p.write_bytes(b"x")
    try:
        new_item(h, house, space, _tag("iimg"), 1)
        with SessionLocal() as db:
            db.query(models.Item).filter(models.Item.house_id == house).update(
                {models.Item.image_file: f"{stem}.webp"}, synchronize_session=False
            )
            db.commit()
        r = client.get("/api/export?include_images=true", headers=h)
        assert r.status_code == 200, r.text
        with zipfile.ZipFile(io.BytesIO(r.content)) as zf:
            names = set(zf.namelist())
            assert f"images/{stem}.webp" in names
            assert f"medium/{stem}_m.webp" in names
            assert f"thumbs/{stem}_t.webp" in names
    finally:
        for p in (orig, med, thm):
            p.unlink(missing_ok=True)

    deploy = open(os.path.join(ROOT, "docs", "DEPLOY.md"), encoding="utf-8").read()
    assert "WAL" in deploy and "wal_checkpoint" in deploy
