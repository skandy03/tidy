# -*- coding: utf-8 -*-
"""v1.13.7 第 2 项（a）：删除家庭时清理 ItemDocument 记录与 DOCUMENTS_DIR 文件（T401）。"""
import os
import time
import uuid

from fastapi.testclient import TestClient

from app import models
from app.database import DOCUMENTS_DIR, SessionLocal
from app.image_gc import scan_orphans
from app.main import app

client = TestClient(app)
client.__enter__()

PDF = b"%PDF-1.4\n" + b"PDF-BODY" * 3
JPEG = b"\xff\xd8\xff\xe1\x00\x10Exif\x00\x00" + b"PAYLOAD" * 4


def _setup():
    """注册或登录 admin（兼容其它测试已注册的场景）。"""
    r = client.post("/api/auth/register", json={"username": "admin", "password": "pass-123456"})
    if r.status_code != 201:
        r = client.post("/api/auth/login", data={"username": "admin", "password": "pass-123456"})
        assert r.status_code == 200, r.text
    h = {"Authorization": f"Bearer {r.json()['access_token']}"}
    tag = uuid.uuid4().hex[:6]
    house = client.post("/api/houses", json={"name": f"删档家A_{tag}"}, headers=h).json()
    house_b = client.post("/api/houses", json={"name": f"保留家B_{tag}"}, headers=h).json()
    space = client.post(
        "/api/spaces", json={"house_id": house["id"], "name": "书房", "type": "room"}, headers=h
    ).json()
    space_b = client.post(
        "/api/spaces", json={"house_id": house_b["id"], "name": "书房", "type": "room"}, headers=h
    ).json()
    item = client.post(
        "/api/items",
        json={"house_id": house["id"], "space_id": space["id"], "name": "相机", "quantity": 2},
        headers=h,
    ).json()
    item_b = client.post(
        "/api/items",
        json={"house_id": house_b["id"], "space_id": space_b["id"], "name": "镜头", "quantity": 2},
        headers=h,
    ).json()
    return {
        "h": h, "house": house, "house_b": house_b, "item": item, "item_b": item_b,
    }


def _upload(h, item_id, data=PDF, name="说明书.pdf", display_name=None):
    files = {"file": (name, data, "application/octet-stream")}
    form = {}
    if display_name is not None:
        form["display_name"] = display_name
    return client.post(f"/api/items/{item_id}/documents", files=files, data=form, headers=h)


def test_delete_house_removes_documents_and_files():
    d = _setup()
    h = d["h"]
    r_a = _upload(h, d["item"]["id"], PDF, "说明书.pdf")
    r_a2 = _upload(h, d["item"]["id"], JPEG, "保修卡.jpg")
    r_b = _upload(h, d["item_b"]["id"], PDF, "保留.doc.pdf")
    assert r_a.status_code == 201 and r_a2.status_code == 201 and r_b.status_code == 201, r_a.text
    with SessionLocal() as db:
        fa = db.get(models.ItemDocument, r_a.json()["id"]).filename
        fa2 = db.get(models.ItemDocument, r_a2.json()["id"]).filename
        fb = db.get(models.ItemDocument, r_b.json()["id"]).filename
    file_a = DOCUMENTS_DIR / fa
    file_a2 = DOCUMENTS_DIR / fa2
    file_b = DOCUMENTS_DIR / fb
    assert file_a.is_file() and file_a2.is_file() and file_b.is_file()

    # 删除家庭 A
    r = client.delete(f"/api/houses/{d['house']['id']}", headers=h)
    assert r.status_code == 204, r.text

    # ① 家庭 A 的附件记录全部消失
    with SessionLocal() as db:
        left_a = (
            db.query(models.ItemDocument)
            .filter(models.ItemDocument.house_id == d["house"]["id"])
            .count()
        )
        assert left_a == 0
        left_item = (
            db.query(models.ItemDocument)
            .filter(models.ItemDocument.item_id == d["item"]["id"])
            .count()
        )
        assert left_item == 0
        # ③ 家庭 B 的附件记录完好
        b_rows = (
            db.query(models.ItemDocument)
            .filter(models.ItemDocument.house_id == d["house_b"]["id"])
            .all()
        )
        assert len(b_rows) == 1

    # ② 家庭 A 的附件文件已删
    assert not file_a.exists()
    assert not file_a2.exists()
    # ③ 家庭 B 的附件文件完好
    assert file_b.is_file()

    # ⑤ GC 能识别遗留孤儿（模拟 unlink 失败场景留下的文件）
    orphan_id = str(uuid.uuid4())
    orphan = DOCUMENTS_DIR / f"{orphan_id}.pdf"
    orphan.write_bytes(PDF)
    old = time.time() - 48 * 3600
    os.utime(orphan, (old, old))
    try:
        with SessionLocal() as db:
            rep = scan_orphans(db, dry_run=True)
        names = [o["name"] for o in rep.get("orphans", [])]
        assert orphan.name in names, rep
        # 清理后文件消失
        with SessionLocal() as db:
            rep2 = scan_orphans(db, dry_run=False)
        assert orphan.name in [o["name"] for o in rep2.get("orphans", [])]
        assert not orphan.exists()
    finally:
        orphan.unlink(missing_ok=True)


def test_non_owner_delete_403_and_assets_intact():
    d = _setup()
    h = d["h"]
    r = _upload(h, d["item"]["id"], PDF, "手册.pdf")
    assert r.status_code == 201, r.text
    with SessionLocal() as db:
        fname = db.get(models.ItemDocument, r.json()["id"]).filename
    path = DOCUMENTS_DIR / fname
    assert path.is_file()

    # 造一个 viewer 成员（直插）
    from app.auth import create_access_token, hash_password
    with SessionLocal() as db:
        u = models.User(
            username="z26_viewer_" + uuid.uuid4().hex[:6],
            hashed_password=hash_password("pass-123456"),
        )
        db.add(u)
        db.flush()
        db.add(models.HouseMembership(
            house_id=d["house"]["id"], user_id=u.id, role="viewer", display_name="只读"
        ))
        db.commit()
        viewer_h = {"Authorization": f"Bearer {create_access_token(u.id, 0)}"}

    r = client.delete(f"/api/houses/{d['house']['id']}", headers=viewer_h)
    assert r.status_code == 403, r.text

    # 记录与文件不动
    with SessionLocal() as db:
        row = (
            db.query(models.ItemDocument)
            .filter(models.ItemDocument.filename == fname)
            .first()
        )
        assert row is not None
    assert path.is_file()
