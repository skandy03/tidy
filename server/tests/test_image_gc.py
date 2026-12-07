"""孤儿图片 GC：扫描/宽限期/引用保留/共享图片回归。"""
import os
import time
from types import SimpleNamespace

from app import models
from app.database import IMAGES_DIR, MEDIUM_DIR, THUMBS_DIR, SessionLocal
from app.image_gc import scan_orphans
from app.routers.items import delete_item
from app.routers.maintenance import preview_image_gc, run_image_gc

ORPHAN = "aaaaaaaa-1111-2222-3333-444444444444.webp"
RECENT = "bbbbbbbb-1111-2222-3333-444444444444_m.webp"
RANDOM = "not-a-uuid.txt"
SHARED = "cccccccc-1111-2222-3333-444444444444.jpg"


def _old_file(folder, name, hours=48):
    path = folder / name
    path.write_bytes(b"x" * 32)
    old = time.time() - hours * 3600
    os.utime(path, (old, old))
    return path


def test_scan_preview_then_run():
    orphan = _old_file(IMAGES_DIR, ORPHAN)
    recent = _old_file(MEDIUM_DIR, RECENT, hours=1)
    random_file = _old_file(THUMBS_DIR, RANDOM)
    try:
        with SessionLocal() as db:
            preview = scan_orphans(db, grace_hours=24, dry_run=True)
            assert ORPHAN in [o["name"] for o in preview["orphans"]]
            assert preview["orphan_count"] >= 1
            assert preview["dry_run"] is True and preview["deleted_count"] == 0
            assert RECENT not in [o["name"] for o in preview["orphans"]]
            assert RANDOM not in [o["name"] for o in preview["orphans"]]
            assert orphan.exists()

            report = scan_orphans(db, grace_hours=24, dry_run=False)
            assert report["deleted_count"] >= 1
            assert report["deleted_bytes"] > 0
        assert not orphan.exists()
        assert recent.exists() and random_file.exists()
    finally:
        for f in (orphan, recent, random_file):
            if f.exists():
                f.unlink()


def test_maintenance_endpoints_and_grace_guard():
    orphan = _old_file(MEDIUM_DIR, ORPHAN.replace(".webp", "_m.webp"))
    try:
        with SessionLocal() as db:
            user = SimpleNamespace(id="gc-test")
            preview = preview_image_gc(grace_hours=24, db=db, user=user)
            assert preview["dry_run"] is True
            assert any(o["name"] == orphan.name for o in preview["orphans"])
            assert orphan.exists()
            run = run_image_gc(grace_hours=24, db=db, user=user)
            assert run["deleted_count"] >= 1
        assert not orphan.exists()
    finally:
        if orphan.exists():
            orphan.unlink()


def test_shared_image_survives_item_delete():
    """1 item + 1 space 共用同一张图：物理删 item 不得清图片。"""
    shared = _old_file(IMAGES_DIR, SHARED)
    with SessionLocal() as db:
        house = models.House(id="gc-house", name="gc", owner_id="gc-test")
        space = models.Space(
            id="gc-space", house_id=house.id, name="gc room", type="room",
            image_file=SHARED,
        )
        item = models.Item(
            id="gc-item", house_id=house.id, space_id=space.id, name="gc item",
            creator_id="gc-test", image_file=SHARED,
        )
        db.add_all([house, space, item])
        db.commit()
        try:
            with SessionLocal() as fresh:
                report = scan_orphans(fresh, grace_hours=24, dry_run=True)
                assert SHARED not in [o["name"] for o in report["orphans"]]

            delete_item("gc-item", permanent=True, user=SimpleNamespace(id="gc-test"), db=db)
            assert shared.exists(), "空间仍引用该图片，删除物品不应清理"
            with SessionLocal() as fresh:
                report = scan_orphans(fresh, grace_hours=24, dry_run=True)
                assert SHARED not in [o["name"] for o in report["orphans"]]
        finally:
            db.query(models.Item).filter(models.Item.id == "gc-item").delete()
            db.query(models.Space).filter(models.Space.id == "gc-space").delete()
            db.query(models.House).filter(models.House.id == "gc-house").delete()
            db.commit()
    if shared.exists():
        shared.unlink()
