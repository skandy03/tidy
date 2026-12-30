# -*- coding: utf-8 -*-
"""v1.12.0 批次 B：物品文档附件（原样直存 / 自定义名 / GC / 导出导入 / 删除口径）。"""
import io
import json
import os
import threading
import time
import urllib.parse
import uuid
import zipfile
from concurrent.futures import ThreadPoolExecutor

from app import models
from app.database import DOCUMENTS_DIR, SessionLocal
from app.image_gc import scan_orphans
from app.routers import documents as docs_router
from app.routers import export as export_router
from tests.collab_helpers import add_member, client, make_user, new_house, new_item, new_space

JPEG = b"\xff\xd8\xff\xe1\x00\x10Exif\x00\x00" + b"PAYLOAD-EXIF-UNTOUCHED" * 4
PNG = b"\x89PNG\r\n\x1a\n" + b"PNG-BODY"
WEBP = b"RIFF\x00\x00\x00\x00WEBP" + b"WEBP-BODY"
PDF = b"%PDF-1.4\n" + b"PDF-BODY" * 3


def _setup(tag: str):
    owner_h, owner_id = make_user(f"doc_owner_{tag}")
    house_id = new_house(owner_h, f"文档家庭_{tag}")
    space_id = new_space(owner_h, house_id, "客厅")
    item_id = new_item(owner_h, house_id, space_id, f"相机_{tag}")
    return {"h": owner_h, "uid": owner_id, "house": house_id, "space": space_id, "item": item_id}


def _upload(h, item_id, data=JPEG, name="photo.jpg", display_name=None):
    files = {"file": (name, data, "application/octet-stream")}
    form = {"display_name": display_name} if display_name is not None else {}
    return client.post(f"/api/items/{item_id}/documents", files=files, data=form, headers=h)


def _filename_of(doc_id: str) -> str:
    with SessionLocal() as db:
        return db.get(models.ItemDocument, doc_id).filename


def _old_file(folder, name, hours=48):
    path = folder / name
    path.write_bytes(b"x" * 32)
    old = time.time() - hours * 3600
    os.utime(path, (old, old))
    return path


def test_01_upload_three_types_and_raw_bytes():
    d = _setup("t01")
    item2 = new_item(d["h"], d["house"], d["space"], f"相机2_{d['item'][:8]}")
    for item_id, data, name, mime, ext in (
        (d["item"], JPEG, "IMG_0001.JPG", "image/jpeg", ".jpg"),
        (d["item"], PNG, "截图.png", "image/png", ".png"),
        (d["item"], WEBP, "图.webp", "image/webp", ".webp"),
        (item2, PDF, "说明书.pdf", "application/pdf", ".pdf"),
    ):
        r = _upload(d["h"], item_id, data, name)
        assert r.status_code == 201, r.text
        out = r.json()
        assert out["mime"] == mime and out["size"] == len(data)
        assert out["original_name"] == name
        assert out["display_name"] == os.path.splitext(name)[0]
        fname = _filename_of(out["id"])
        assert fname.endswith(ext)
        assert (DOCUMENTS_DIR / fname).read_bytes() == data  # 原样直存，字节一致
        with SessionLocal() as db:
            row = db.get(models.ItemDocument, out["id"])
            assert row.house_id == d["house"] and row.item_id == item_id

    lst = client.get(f"/api/items/{d['item']}/documents", headers=d["h"])
    assert lst.status_code == 200 and len(lst.json()) == 3


def test_02_exif_and_pdf_sha256_identical():
    """含 EXIF 的 JPEG 与 PDF 落盘字节与上传字节完全相等（SHA-256 一致）。"""
    import hashlib

    d = _setup("t02")
    exif_jpeg = b"\xff\xd8\xff\xe1\x00\x20Exif\x00\x00" + bytes(range(256))
    for data, name in ((exif_jpeg, "exif.jpg"), (PDF, "保修卡.pdf")):
        r = _upload(d["h"], d["item"], data, name)
        assert r.status_code == 201, r.text
        path = DOCUMENTS_DIR / _filename_of(r.json()["id"])
        assert hashlib.sha256(path.read_bytes()).digest() == hashlib.sha256(data).digest()


def test_03_magic_whitelist_and_empty():
    d = _setup("t03")
    for data, name in (
        (b"<html><script>alert(1)</script>", "fake.png"),
        (b"not a pdf", "fake.pdf"),
        (b"HEIC\x00\x00\x00", "a.heic"),
        (b"", "empty.jpg"),
    ):
        r = _upload(d["h"], d["item"], data, name)
        assert r.status_code == 400, (name, r.status_code, r.text)


def test_04_size_boundary(monkeypatch):
    d = _setup("t04")
    monkeypatch.setattr(docs_router, "MAX_DOCUMENT_BYTES", 1024)
    ok = b"\xff\xd8\xff" + b"0" * 1021
    r = _upload(d["h"], d["item"], ok, "ok.jpg")
    assert r.status_code == 201, r.text
    bad = ok + b"1"
    r = _upload(d["h"], d["item"], bad, "big.jpg")
    assert r.status_code == 413, r.text
    # 常量本身仍为 20MB
    monkeypatch.undo()
    assert docs_router.MAX_DOCUMENT_BYTES == 20 * 1024 * 1024


def test_05_max_three_per_item():
    d = _setup("t05")
    for i in range(3):
        assert _upload(d["h"], d["item"], PDF, f"d{i}.pdf").status_code == 201
    r = _upload(d["h"], d["item"], PDF, "d4.pdf")
    assert r.status_code == 400 and "3" in r.json()["detail"]
    first = client.get(f"/api/items/{d['item']}/documents", headers=d["h"]).json()[0]
    assert client.delete(f"/api/documents/{first['id']}", headers=d["h"]).status_code == 204
    assert _upload(d["h"], d["item"], PDF, "d4.pdf").status_code == 201


def test_06_roles_and_cross_house():
    d = _setup("t06")
    viewer_h, viewer_id = make_user("doc_viewer_t06")
    editor_h, editor_id = make_user("doc_editor_t06")
    other_h, _ = make_user("doc_other_t06")
    add_member(d["house"], viewer_id, "viewer")
    add_member(d["house"], editor_id, "editor")
    other_house = new_house(other_h, "其他家庭_t06")

    assert _upload(viewer_h, d["item"]).status_code == 403
    assert _upload(editor_h, d["item"]).status_code == 201
    doc = client.get(f"/api/items/{d['item']}/documents", headers=viewer_h).json()[0]
    assert client.get(f"/api/documents/{doc['id']}", headers=viewer_h).status_code == 200
    assert client.patch(f"/api/documents/{doc['id']}", json={"display_name": "x"}, headers=viewer_h).status_code == 403
    assert client.delete(f"/api/documents/{doc['id']}", headers=viewer_h).status_code == 403
    assert client.get(f"/api/items/{d['item']}/documents", headers=other_h).status_code == 404
    assert client.get(f"/api/documents/{doc['id']}", headers=other_h).status_code == 404
    assert client.delete(f"/api/documents/{doc['id']}", headers=other_h).status_code == 404
    assert new_space(other_h, other_house, "房")  # 保持 other_h 有自己家庭（owner 校验）


def test_07_rename_and_download_header():
    d = _setup("t07")
    r = _upload(d["h"], d["item"], PDF, "收据.pdf", display_name="2026 保修卡")
    doc = r.json()
    orig_fname = _filename_of(doc["id"])
    orig_path = DOCUMENTS_DIR / orig_fname
    orig_bytes = orig_path.read_bytes()

    pr = client.patch(f"/api/documents/{doc['id']}", json={"display_name": "中文 名称.pdf"}, headers=d["h"])
    assert pr.status_code == 200, pr.text
    assert pr.json()["display_name"] == "中文 名称.pdf"
    assert _filename_of(pr.json()["id"]) == orig_fname
    assert orig_path.read_bytes() == orig_bytes

    dl = client.get(f"/api/documents/{doc['id']}", headers=d["h"])
    assert dl.status_code == 200 and dl.content == orig_bytes
    cd = dl.headers.get("content-disposition", "")
    assert "filename*=utf-8''" in cd
    assert urllib.parse.quote("中文 名称.pdf", safe="") in cd or "中文" in urllib.parse.unquote(cd)

    # 清洗非法字符
    pr = client.patch(f"/api/documents/{doc['id']}", json={"display_name": 'a/b:c*?"<>|'}, headers=d["h"])
    assert pr.status_code == 200 and pr.json()["display_name"] == "abc"
    # 清洗后为空 → 400
    pr = client.patch(f"/api/documents/{doc['id']}", json={"display_name": "///"}, headers=d["h"])
    assert pr.status_code == 400
    # 空串清回落 original_name
    pr = client.patch(f"/api/documents/{doc['id']}", json={"display_name": ""}, headers=d["h"])
    assert pr.status_code == 200 and pr.json()["display_name"] is None
    assert orig_path.read_bytes() == orig_bytes

    # 上传时显式空名 → 400
    assert _upload(d["h"], d["item"], PDF, "x.pdf", display_name="  ").status_code == 400


def test_08_delete_document():
    d = _setup("t08")
    doc = _upload(d["h"], d["item"], PDF, "x.pdf").json()
    path = DOCUMENTS_DIR / _filename_of(doc["id"])
    assert path.is_file()
    assert client.delete(f"/api/documents/{doc['id']}", headers=d["h"]).status_code == 204
    assert not path.exists()
    assert client.delete(f"/api/documents/{doc['id']}", headers=d["h"]).status_code == 404


def test_09_gc_documents_kind_and_reference():
    orphan = _old_file(DOCUMENTS_DIR, f"{uuid.uuid4()}.pdf")
    recent = _old_file(DOCUMENTS_DIR, f"{uuid.uuid4()}.jpg", hours=1)
    d = _setup("t09")
    doc = _upload(d["h"], d["item"], PDF, "keep.pdf").json()
    kept = _old_file(DOCUMENTS_DIR, _filename_of(doc["id"]))
    try:
        preview = scan_orphans(SessionLocal(), grace_hours=24, dry_run=True)
        names = {o["name"] for o in preview["orphans"]}
        assert orphan.name in names
        assert next(o["kind"] for o in preview["orphans"] if o["name"] == orphan.name) == "documents"
        assert kept.name not in names and recent.name not in names
        ran = scan_orphans(SessionLocal(), grace_hours=24, dry_run=False)
        assert not orphan.exists() and kept.exists() and recent.exists()
        assert ran["deleted_count"] >= 1
    finally:
        recent.unlink(missing_ok=True)
        kept.unlink(missing_ok=True)
        orphan.unlink(missing_ok=True)


def test_10_delete_policy_soft_vs_permanent():
    d = _setup("t10")
    doc = _upload(d["h"], d["item"], PDF, "soft.pdf").json()
    path = DOCUMENTS_DIR / _filename_of(doc["id"])
    # 软删不动附件
    assert client.delete(f"/api/items/{d['item']}", headers=d["h"]).status_code == 204
    assert path.is_file()
    with SessionLocal() as db:
        assert db.get(models.ItemDocument, doc["id"]) is not None
    # 删除所在空间也不动附件
    assert client.delete(f"/api/spaces/{d['space']}", headers=d["h"]).status_code in (204, 200)
    assert path.is_file()
    # 永久删除才清行与文件
    assert client.delete(f"/api/items/{d['item']}?permanent=true", headers=d["h"]).status_code == 204
    assert not path.exists()
    with SessionLocal() as db:
        assert db.get(models.ItemDocument, doc["id"]) is None


def test_11_export_and_import_roundtrip():
    d = _setup("t11")
    doc = _upload(d["h"], d["item"], PDF, "收据.pdf", display_name="保修卡").json()
    fname = _filename_of(doc["id"])
    other_h, _ = make_user("doc_other_t11")
    other_house = new_house(other_h, "别的家_t11")
    other_space = new_space(other_h, other_house, "房")
    other_item = new_item(other_h, other_house, other_space, "别家物")
    other_doc = _upload(other_h, other_item, PDF, "private.pdf").json()

    r = client.get("/api/export?include_images=true", headers=d["h"])
    assert r.status_code == 200, r.text
    with zipfile.ZipFile(io.BytesIO(r.content)) as zf:
        manifest = json.loads(zf.read("manifest.json"))
        assert manifest["schema_version"] == 5  # v1.13.8：+ quantity_logs
        rows = manifest["tables"]["item_documents"]
        assert any(x["id"] == doc["id"] and x["display_name"] == "保修卡" for x in rows)
        assert all(x["id"] != other_doc["id"] for x in rows)
        assert f"documents/{fname}" in zf.namelist()
        assert f"documents/{_filename_of(other_doc['id'])}" not in zf.namelist()
        exported_zip = r.content

    # 清掉本地行与文件
    with SessionLocal() as db:
        db.query(models.ItemDocument).filter(models.ItemDocument.id == doc["id"]).delete()
        db.commit()
    (DOCUMENTS_DIR / fname).unlink(missing_ok=True)

    # dry_run 不落盘
    dry = client.post("/api/import?dry_run=true", files={"file": ("b.zip", exported_zip, "application/zip")}, headers=d["h"])
    assert dry.status_code == 200, dry.text
    assert not (DOCUMENTS_DIR / fname).exists()
    with SessionLocal() as db:
        assert db.get(models.ItemDocument, doc["id"]) is None

    real = client.post("/api/import?dry_run=false", files={"file": ("b.zip", exported_zip, "application/zip")}, headers=d["h"])
    assert real.status_code == 200, real.text
    assert (DOCUMENTS_DIR / fname).read_bytes() == PDF
    with SessionLocal() as db:
        assert db.get(models.ItemDocument, doc["id"]).display_name == "保修卡"


def test_12_legacy_v3_backup_compatible():
    """v3 manifest 无 item_documents / documents/ → 导入预检通过，totals=0。"""
    d = _setup("t12")
    manifest = {"schema_version": 3, "time_convention": "instant=utc_iso8601_z;civil_date=YYYY-MM-DD",
                "exported_at": "2026-01-01T00:00:00Z", "tables": {"houses": [], "spaces": [], "items": []}}
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as zf:
        zf.writestr("manifest.json", json.dumps(manifest))
    r = client.post("/api/import?dry_run=true",
                    files={"file": ("old.zip", buf.getvalue(), "application/zip")}, headers=d["h"])
    assert r.status_code == 200, r.text
    assert r.json()["totals"]["item_documents"] == 0


def test_13_import_budget_constants():
    assert export_router.MAX_UNCOMPRESSED_TOTAL >= 800 * 1024 * 1024
    assert export_router.MAX_ZIP_ENTRIES >= 4000
    assert export_router.MAX_UNCOMPRESSED_PER_FILE >= 20 * 1024 * 1024
    assert docs_router.MAX_DOCS_PER_ITEM == 3


def test_14_concurrent_upload_never_exceeds_max():
    """P2-3（v1.13.0 B 批）：4 并发上传同一物品，最多 3 成功、磁盘无孤儿文件。

    count→校验→写盘→commit 已整段进 get_db_write（BEGIN IMMEDIATE），并发在 count 处串行化：
    前 3 个依次插入并提交，第 4 个读到 3 而 400（在写盘前拒绝，故不产生孤儿文件）。
    """
    d = _setup("t14")
    before = {p.name for p in DOCUMENTS_DIR.iterdir()}
    barrier = threading.Barrier(4)
    codes = [None] * 4

    def worker(i):
        barrier.wait()
        codes[i] = _upload(d["h"], d["item"], PDF, f"并发{i}.pdf").status_code

    with ThreadPoolExecutor(max_workers=4) as ex:
        futs = [ex.submit(worker, i) for i in range(4)]
        for f in futs:
            f.result()

    assert sorted(codes) == [201, 201, 201, 400], codes

    with SessionLocal() as db:
        n = (
            db.query(models.ItemDocument)
            .filter(models.ItemDocument.item_id == d["item"])
            .count()
        )
    assert n == 3, f"并发击穿上限：库内 {n} 条"

    # 磁盘新增文件恰为 3 个（每次成功上传 1 个），无任何无引用孤儿文件
    new = {p.name for p in DOCUMENTS_DIR.iterdir()} - before
    assert len(new) == 3, f"孤儿文件：{sorted(new)}"
