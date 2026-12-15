"""孤儿图片 GC：扫描/宽限期/引用保留/共享图片回归。

v6 注：maintenance 端点已 owner-only、物品物理删除已 owner-only，
用例需建真实 User + HouseMembership（owner），并在 finally 清理防止污染会话内共享库。
"""
import os
import time

from fastapi import HTTPException

from app import models
from app.database import IMAGES_DIR, MEDIUM_DIR, THUMBS_DIR, SessionLocal
from app.image_gc import scan_orphans
from app.routers.items import delete_item
from app.routers.maintenance import get_orphan_image, preview_image_gc, run_image_gc

ORPHAN = "aaaaaaaa-1111-2222-3333-444444444444.webp"
RECENT = "bbbbbbbb-1111-2222-3333-444444444444_m.webp"
RANDOM = "not-a-uuid.txt"
SHARED = "cccccccc-1111-2222-3333-444444444444.jpg"
AVATAR = "dddddddd-1111-2222-3333-444444444444.webp"


def _old_file(folder, name, hours=48):
    path = folder / name
    path.write_bytes(b"x" * 32)
    old = time.time() - hours * 3600
    os.utime(path, (old, old))
    return path


def _make_owner(db, user_id: str) -> models.User:
    """建临时屋主身份（幂等），测试结束由调用方清理。"""
    user = db.get(models.User, user_id)
    if user is None:
        user = models.User(id=user_id, username=user_id, hashed_password="x")
        db.add(user)
        db.flush()
    return user


def _cleanup_identity(db, user_id: str, house_id: str) -> None:
    db.query(models.HouseMembership).filter(
        models.HouseMembership.user_id == user_id
    ).delete(synchronize_session=False)
    db.query(models.House).filter(models.House.id == house_id).delete(synchronize_session=False)
    db.query(models.User).filter(models.User.id == user_id).delete(synchronize_session=False)
    db.commit()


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
    user_id, house_id = "gc-owner-a", "gc-house-a"
    try:
        with SessionLocal() as db:
            user = _make_owner(db, user_id)
            house = models.House(id=house_id, name="GC家A")
            db.add(house)
            db.flush()
            db.add(models.HouseMembership(house_id=house_id, user_id=user_id, role="owner"))
            db.commit()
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
        with SessionLocal() as db:
            _cleanup_identity(db, user_id, house_id)


def test_shared_image_survives_item_delete():
    """1 item + 1 space 共用同一张图：物理删 item 不得清图片。

    v6：物理删除 owner-only——无 membership 的调用会被 403 拦截，故先建屋主身份。
    """
    shared = _old_file(IMAGES_DIR, SHARED)
    user_id, house_id = "gc-owner-b", "gc-house-b"
    with SessionLocal() as db:
        user = _make_owner(db, user_id)
        house = models.House(id=house_id, name="GC家B")
        db.add(house)
        db.flush()
        db.add(models.HouseMembership(house_id=house_id, user_id=user_id, role="owner"))
        space = models.Space(
            id="gc-space", house_id=house.id, name="gc room", type="room",
            image_file=SHARED,
        )
        item = models.Item(
            id="gc-item", house_id=house.id, space_id=space.id, name="gc item",
            creator_id=user_id, image_file=SHARED,
        )
        db.add_all([space, item])
        db.commit()
        try:
            with SessionLocal() as fresh:
                report = scan_orphans(fresh, grace_hours=24, dry_run=True)
                assert SHARED not in [o["name"] for o in report["orphans"]]

            delete_item("gc-item", permanent=True, user=user, db=db)
            assert shared.exists(), "空间仍引用该图片，删除物品不应清理"
            with SessionLocal() as fresh:
                report = scan_orphans(fresh, grace_hours=24, dry_run=True)
                assert SHARED not in [o["name"] for o in report["orphans"]]
        finally:
            db.query(models.Item).filter(models.Item.id == "gc-item").delete()
            db.query(models.Space).filter(models.Space.id == "gc-space").delete()
            db.commit()
    _cleanup_identity(SessionLocal(), user_id, house_id)
    if shared.exists():
        shared.unlink()


def test_orphan_image_owner_only_and_whitelist():
    """v1.9.7 O 组：孤儿图端点仅屋主可读，且文件名必须在孤儿清单内。

    三闸：非屋主 403 / 屋主 + 非孤儿名 404 / 屋主 + 合法孤儿名 200 图片字节。
    复用 _make_owner/_cleanup_identity，finally 清理文件与身份，不污染共享库。
    """
    orphan = _old_file(IMAGES_DIR, ORPHAN)
    # 预建 thumb 派生文件：get_thumb 命中已存在文件会短路懒生成，避免 PIL 打开假字节报错。
    thumb_name = ORPHAN.replace(".webp", "_t.webp")
    thumb_file = _old_file(THUMBS_DIR, thumb_name)
    outsider_id = "gc-outsider-img"
    owner_id, house_id = "gc-owner-img", "gc-house-img"
    try:
        with SessionLocal() as db:
            owner = _make_owner(db, owner_id)
            outsider = _make_owner(db, outsider_id)  # 无任何 membership → 非屋主
            house = models.House(id=house_id, name="GC家IMG")
            db.add(house)
            db.flush()
            db.add(models.HouseMembership(house_id=house_id, user_id=owner_id, role="owner"))
            db.commit()

            # 1) 非屋主 → 403
            try:
                get_orphan_image(name=ORPHAN, tier="thumb", db=db, user=outsider)
                assert False, "非屋主不应读到孤儿图"
            except HTTPException as e:
                assert e.status_code == 403

            # 2) 屋主 + 不在孤儿清单的文件名 → 404（防探测任意 uuid）
            try:
                get_orphan_image(name="does-not-exist.webp", tier="thumb", db=db, user=owner)
                assert False, "非孤儿文件名不应被服务"
            except HTTPException as e:
                assert e.status_code == 404

            # 3) 屋主 + 合法孤儿名 → 图片字节（FileResponse）
            resp = get_orphan_image(name=ORPHAN, tier="thumb", db=db, user=owner)
            assert resp.status_code == 200
            assert resp.media_type == "image/webp"
            assert resp.path.exists()
    finally:
        for f in (orphan, thumb_file):
            if f.exists():
                f.unlink()
        with SessionLocal() as db:
            _cleanup_identity(db, outsider_id, "")
            _cleanup_identity(db, owner_id, house_id)


def test_avatar_file_survives_gc():
    """S0-B1：用户头像 <uuid>.webp 必须计入引用集，不被当孤儿误删。

    修复前 _referenced_stems 只查 Item/Space，头像会被清理 —— 真实数据丢失。
    """
    avatar = _old_file(IMAGES_DIR, AVATAR)
    user_id = "gc-avatar-user"
    try:
        with SessionLocal() as db:
            user = _make_owner(db, user_id)
            user.avatar_file = AVATAR
            db.commit()

            # dry-run：头像不该出现在孤儿清单
            preview = scan_orphans(db, grace_hours=24, dry_run=True)
            assert AVATAR not in [o["name"] for o in preview["orphans"]]

            # 真跑清理：头像文件必须仍然存在（二次查库走新会话，也要能看到引用）
            scan_orphans(db, grace_hours=24, dry_run=False)
        assert avatar.exists(), "用户头像被 GC 误删"
    finally:
        if avatar.exists():
            avatar.unlink()
        with SessionLocal() as db:
            _cleanup_identity(db, user_id, "")
