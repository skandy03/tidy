# -*- coding: utf-8 -*-
"""v1.13.13 第 10 项（F6 剩余）：GC 四目录 .tmp 与引用串扰修复。

覆盖：
1. 四目录（images / medium / thumbs / documents）的 .tmp 按真实目录标 kind/path 并真删；
2. 引用集按 (目录类别, stem) 判定：同 stem 的孤儿 PDF 不再被同名图片挡住；
3. 手动入口 run_image_gc 仅在 deleted_count > 0 时写 maintenance_gc 动态（meta 记操作者/清理量）；
4. 图片三档响应 Cache-Control 收紧为 private, max-age=60（文档下载仍 immutable）。
"""
import io
import json
import os
import time
import uuid

from PIL import Image

from app import models
from app.database import DOCUMENTS_DIR, IMAGES_DIR, MEDIUM_DIR, THUMBS_DIR, SessionLocal
from app.image_gc import scan_orphans
from app.routers import maintenance
from tests.collab_helpers import client, make_user, new_house

JPEG = b"\xff\xd8\xff\xe1\x00\x10Exif\x00\x00" + b"PAYLOAD" * 4


def _old_file(folder, name, hours=48, data=b"x" * 32):
    path = folder / name
    path.write_bytes(data)
    old = time.time() - hours * 3600
    os.utime(path, (old, old))
    return path


def _orphan_map(report):
    return {o["name"]: o for o in report["orphans"]}


def test_01_tmp_files_marked_by_real_dir_and_deleted():
    """四目录 .tmp：kind=<dir>_tmp、path=<dir>/<name>，dry_run=False 时按真实目录删除。"""
    tag = uuid.uuid4().hex[:8]
    files = {
        "images": _old_file(IMAGES_DIR, f"{tag}-a.tmp"),
        "medium": _old_file(MEDIUM_DIR, f"{tag}-b.tmp"),
        "thumbs": _old_file(THUMBS_DIR, f"{tag}-c.tmp"),
        "documents": _old_file(DOCUMENTS_DIR, f"{tag}-d.tmp"),
    }
    try:
        with SessionLocal() as db:
            preview = scan_orphans(db, grace_hours=24, dry_run=True)
        om = _orphan_map(preview)
        for kind, path in files.items():
            assert path.name in om, (kind, "未进孤儿清单")
            row = om[path.name]
            assert row["kind"] == f"{kind}_tmp", (kind, row)
            assert row["path"] == f"{kind}/{path.name}", (kind, row)
            assert path.exists()

        with SessionLocal() as db:
            ran = scan_orphans(db, grace_hours=24, dry_run=False)
        assert ran["deleted_count"] >= 4
        for kind, path in files.items():
            assert not path.exists(), (kind, "应被删除")
    finally:
        for path in files.values():
            if path.exists():
                path.unlink()


def test_02_same_stem_orphan_pdf_not_blocked_by_image_ref():
    """同 stem：图片被引用（images 引用集）不影响 documents 目录里同名孤儿 PDF 的回收。"""
    stem = str(uuid.uuid4())
    img_name = f"{stem}.jpg"
    pdf_name = f"{stem}.pdf"
    img_path = _old_file(IMAGES_DIR, img_name)
    pdf_path = _old_file(DOCUMENTS_DIR, pdf_name)
    owner_h, owner_id = make_user(f"z78_stem_{uuid.uuid4().hex[:6]}")
    house = new_house(owner_h, "GC引用隔离家")
    space_id = client.post(
        "/api/spaces", json={"house_id": house, "name": "客厅", "type": "room"}, headers=owner_h
    ).json()["id"]
    item_id = None
    try:
        r = client.post(
            "/api/items",
            json={
                "house_id": house, "space_id": space_id, "name": "相框",
                "quantity": 1, "image_file": img_name,
            },
            headers=owner_h,
        )
        assert r.status_code in (200, 201), r.text
        item_id = r.json()["id"]

        with SessionLocal() as db:
            preview = scan_orphans(db, grace_hours=24, dry_run=True)
        om = _orphan_map(preview)
        assert img_name not in om, "被引用的图片不应是孤儿"
        assert pdf_name in om and om[pdf_name]["kind"] == "documents", om.get(pdf_name)

        with SessionLocal() as db:
            ran = scan_orphans(db, grace_hours=24, dry_run=False)
        assert ran["deleted_count"] >= 1
        assert not pdf_path.exists(), "同名孤儿 PDF 应被回收"
        assert img_path.exists(), "被引用的图片必须保留"
    finally:
        if item_id:
            client.delete(f"/api/items/{item_id}?permanent=true", headers=owner_h)
        if img_path.exists():
            img_path.unlink()
        if pdf_path.exists():
            pdf_path.unlink()


def test_03_manual_gc_writes_activity_only_when_deleted(monkeypatch):
    """手动入口：deleted_count>0 写 maintenance_gc 动态（meta 记 actor/清理量）；无删除不写。"""
    monkeypatch.setattr(maintenance, "_require_owner", lambda user, db: None)
    owner_h, owner_id = make_user(f"z78_gc_{uuid.uuid4().hex[:6]}")
    house = new_house(owner_h, "GC动态家")

    with SessionLocal() as db:
        before = (
            db.query(models.HouseActivityLog)
            .filter(
                models.HouseActivityLog.house_id == house,
                models.HouseActivityLog.action == "maintenance_gc",
            )
            .count()
        )

    # 无孤儿可删 → 不写动态
    with SessionLocal() as db:
        user = db.get(models.User, owner_id)
        none_deleted = maintenance.run_image_gc(grace_hours=24, db=db, user=user)
    assert none_deleted["deleted_count"] == 0
    with SessionLocal() as db:
        assert (
            db.query(models.HouseActivityLog)
            .filter(
                models.HouseActivityLog.house_id == house,
                models.HouseActivityLog.action == "maintenance_gc",
            )
            .count()
            == before
        )

    orphan = _old_file(IMAGES_DIR, f"{uuid.uuid4()}.jpg")
    try:
        with SessionLocal() as db:
            user = db.get(models.User, owner_id)
            ran = maintenance.run_image_gc(grace_hours=24, db=db, user=user)
        assert ran["deleted_count"] >= 1
        assert not orphan.exists()

        with SessionLocal() as db:
            rows = (
                db.query(models.HouseActivityLog)
                .filter(
                    models.HouseActivityLog.house_id == house,
                    models.HouseActivityLog.action == "maintenance_gc",
                )
                .all()
            )
        assert len(rows) == before + 1, "删了东西必须写一条 maintenance_gc 动态"
        row = rows[-1]
        meta = json.loads(row.meta) if isinstance(row.meta, str) else (row.meta or {})
        assert meta.get("actor_id") == owner_id
        assert meta.get("deleted_count") == ran["deleted_count"]
        assert meta.get("deleted_bytes") == ran["deleted_bytes"]
        assert "孤儿文件" in row.summary
    finally:
        if orphan.exists():
            orphan.unlink()


def test_04_image_cache_control_tightened_to_60s():
    owner_h, _ = make_user(f"z78_cache_{uuid.uuid4().hex[:6]}")
    house = new_house(owner_h, "缓存家")
    space_id = client.post(
        "/api/spaces", json={"house_id": house, "name": "客厅", "type": "room"}, headers=owner_h
    ).json()["id"]
    buf = io.BytesIO()
    Image.new("RGB", (32, 32), "blue").save(buf, format="JPEG")
    r = client.post(
        "/api/images/upload",
        files={"file": ("c.jpg", buf.getvalue(), "image/jpeg")},
        headers=owner_h,
    )
    assert r.status_code == 201, r.text
    names = r.json()
    for url in (
        f"/api/images/thumb/{names['thumb']}",
        f"/api/images/medium/{names['medium']}",
        f"/api/images/original/{names['original']}",
    ):
        resp = client.get(url, headers=owner_h)
        assert resp.status_code == 200, (url, resp.text)
        assert resp.headers.get("Cache-Control") == "private, max-age=60", (
            url,
            resp.headers.get("Cache-Control"),
        )
    # 动态响应仍 no-store
    assert client.get("/api/auth/me", headers=owner_h).headers.get("Cache-Control") == "no-store"
    _ = space_id
