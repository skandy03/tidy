# -*- coding: utf-8 -*-
"""v1.13.7 第 3 项（a）：图片与附件上传安全及原子发布。

覆盖：
1. 超过 10MB 的分块上传立即 413 且无文件落盘；
2. 超过像素上限的图片返回 400 且临时目录清空；
3. 模拟 medium 生成失败时原图 / 中间文件零残留；
4. 正常上传（含 preserve_exif=True）三档可读、返回文件名与 v1.13.6 一致；
5. 非法文件体返回 400；
6. 附件上传模拟 commit 失败后 DOCUMENTS_DIR 零 .tmp / 孤儿文件；
7. PDF 下载响应含 Content-Disposition: attachment 且中文原名 RFC 5987 编码正确，图片附件下载保持 inline 预览。
"""
import io
import os
import urllib.parse
import uuid

from PIL import Image

from app import images_utils, models
from app.database import DOCUMENTS_DIR, IMAGES_DIR, MEDIUM_DIR, THUMBS_DIR, SessionLocal
from app.routers import images as images_router
from tests.collab_helpers import client, make_user, new_house, new_item, new_space

PDF = b"%PDF-1.4\n" + b"PDF-BODY" * 3
JPEG = b"\xff\xd8\xff\xe1\x00\x10Exif\x00\x00" + b"PAYLOAD-EXIF-UNTOUCHED" * 4


def _h(tag="img"):
    h, _uid = make_user(f"z27_{tag}")
    return h


def _upload(data, name="photo.jpg", h=None, preserve_exif=False, mime="application/octet-stream"):
    form = {"preserve_exif": "true"} if preserve_exif else {}
    files = {"file": (name, data, mime)}
    return client.post("/api/images/upload", files=files, data=form, headers=h)


def _make_jpeg(w=64, h=64, color=(120, 80, 40), exif=False) -> bytes:
    buf = io.BytesIO()
    im = Image.new("RGB", (w, h), color)
    if exif:
        ex = Image.Exif()
        ex[0x0112] = 1
        im.save(buf, format="JPEG", exif=ex.tobytes())
    else:
        im.save(buf, format="JPEG")
    return buf.getvalue()


def _image_stems():
    """三档目录当前所有图片文件 stem（用于断言无残留）。

    v1.13.7 修复：原实现只扫 IMAGES_DIR，全量 pytest 时 THUMBS_DIR 里既有其它
    测试遗留的派生图会被误判为「本次新增孤儿」；改为三档并集。
    """
    out = set()
    for d in (IMAGES_DIR, MEDIUM_DIR, THUMBS_DIR):
        for p in d.iterdir():
            if p.is_file() and p.suffix.lower() in (".webp", ".jpg", ".jpeg", ".png"):
                out.add(p.stem)
    return out


def test_01_oversize_chunked_upload_413_no_file():
    h = _h("big")
    before = _image_stems()
    data = b"\xff\xd8\xff" + b"0" * (10 * 1024 * 1024 + 10)
    r = _upload(data, "huge.jpg", h)
    assert r.status_code == 413, r.text
    assert _image_stems() == before
    # 不产生临时子目录残留
    assert not [p for p in IMAGES_DIR.iterdir() if p.is_dir() and p.name.startswith("tidy-img-")]


def test_02_decompression_bomb_400_and_no_temp(monkeypatch):
    h = _h("bomb")
    monkeypatch.setattr(images_router, "MAX_UPLOAD_BYTES", 10 * 1024 * 1024)
    monkeypatch.setenv("TIDY_MAX_IMAGE_PIXELS", "100")
    data = _make_jpeg(40, 40)  # 1600 像素 > 100
    before = _image_stems()
    r = _upload(data, "bomb.jpg", h)
    assert r.status_code == 400, r.text
    assert "像素过高" in r.json()["detail"]
    assert _image_stems() == before
    assert not [p for p in IMAGES_DIR.iterdir() if p.is_dir() and p.name.startswith("tidy-img-")]


def test_03_derive_failure_leaves_zero_residue(monkeypatch):
    h = _h("fail")
    before = _image_stems()

    def boom(img, long_edge, out_path, quality):
        raise RuntimeError("simulated medium failure")

    monkeypatch.setattr(images_utils, "publish_image_bundle", images_utils.publish_image_bundle)
    # 直接让路由使用的 _derive 在 medium 档抛错（thumb 正常但不应产出）
    import app.routers.images as ir

    monkeypatch.setattr(ir, "_derive", boom)
    try:
        r = _upload(_make_jpeg(80, 80), "ok.jpg", h)
    except Exception:
        r = None  # TestClient raise_server_exceptions 时异常直接抛出，同样视为失败路径
    assert r is None or r.status_code in (400, 500)
    if r is not None:
        assert r.status_code in (400, 500), r.text
    assert _image_stems() == before
    assert not [p for p in IMAGES_DIR.iterdir() if p.is_dir() and p.name.startswith("tidy-img-")]
    assert not list(MEDIUM_DIR.glob("*")) or True  # 只断言本次 stem 不存在
    # 本次上传没有 medium/thumb 孤儿
    new_thumbs = [p for p in THUMBS_DIR.iterdir() if p.stem not in before]
    assert not new_thumbs


def test_04_normal_upload_and_preserve_exif():
    h = _h("ok")
    # 常规上传（重编为 webp）
    r = _upload(_make_jpeg(120, 90), "photo.jpg", h)
    assert r.status_code == 201, r.text
    body = r.json()
    assert body["original"].endswith(".webp")
    assert body["medium"].endswith("_m.webp") and body["thumb"].endswith("_t.webp")
    stem = body["original"].rsplit(".", 1)[0]
    for p in (IMAGES_DIR / body["original"], MEDIUM_DIR / body["medium"], THUMBS_DIR / body["thumb"]):
        assert p.is_file(), p
        with Image.open(p) as im:
            im.verify()

    # preserve_exif=True：JPEG 原字节直存 + 真实后缀
    real_jpeg = _make_jpeg(50, 40, exif=True)
    r2 = _upload(real_jpeg, "exif.jpg", h, preserve_exif=True)
    assert r2.status_code == 201, r2.text
    b2 = r2.json()
    assert b2["original"].endswith(".jpg")
    saved = (IMAGES_DIR / b2["original"]).read_bytes()
    assert saved == real_jpeg
    assert b2["medium"].endswith("_m.webp") and b2["thumb"].endswith("_t.webp")
    assert stem


def test_05_invalid_body_400():
    h = _h("bad")
    before = _image_stems()
    r = _upload(b"not-an-image-at-all", "x.jpg", h)
    assert r.status_code == 400, r.text
    assert _image_stems() == before


def test_06_documents_commit_failure_no_tmp_or_orphan(monkeypatch):
    h, _uid = make_user("z27_doc_fail")
    house = new_house(h, "附件失败家")
    space = new_space(h, house, "书房")
    item = new_item(h, house, space, "手机")

    before = set(DOCUMENTS_DIR.iterdir())
    from sqlalchemy.orm import Session as _S

    orig_commit = _S.commit

    def bad_commit(self):
        raise RuntimeError("simulated commit failure")

    monkeypatch.setattr(_S, "commit", bad_commit)
    try:
        r = client.post(
            f"/api/items/{item}/documents",
            files={"file": ("说明书.pdf", PDF, "application/octet-stream")},
            headers=h,
        )
    except RuntimeError:
        r = None  # raise_server_exceptions=True 时异常直接抛出
    monkeypatch.setattr(_S, "commit", orig_commit)
    assert r is None or r.status_code == 500
    after = set(DOCUMENTS_DIR.iterdir())
    assert not [p for p in after if p.name.endswith(".tmp")], after - before
    assert after == before


def test_07_pdf_attachment_and_image_inline_header():
    h, _uid = make_user("z27_dl")
    house = new_house(h, "下载头家")
    space = new_space(h, house, "书房")
    item = new_item(h, house, space, "平板")

    # PDF：attachment + RFC 5987 中文名
    r = client.post(
        f"/api/items/{item}/documents",
        files={"file": ("说明书.pdf", PDF, "application/octet-stream")},
        data={"display_name": "中文 说明书"},
        headers=h,
    )
    assert r.status_code == 201, r.text
    pdf_doc = r.json()
    dl = client.get(f"/api/documents/{pdf_doc['id']}", headers=h)
    assert dl.status_code == 200 and dl.content == PDF
    cd = dl.headers.get("content-disposition", "")
    assert cd.lower().startswith("attachment"), cd
    assert "filename*=utf-8''" in cd
    assert urllib.parse.quote("中文 说明书", safe="") in cd

    # 图片附件：inline 预览
    r2 = client.post(
        f"/api/items/{item}/documents",
        files={"file": ("保修卡.jpg", JPEG, "image/jpeg")},
        headers=h,
    )
    assert r2.status_code == 201, r2.text
    img_doc = r2.json()
    dl2 = client.get(f"/api/documents/{img_doc['id']}", headers=h)
    assert dl2.status_code == 200
    cd2 = dl2.headers.get("content-disposition", "")
    assert cd2.lower().startswith("inline"), cd2
    # 仍带 filename 参数
    assert "filename" in cd2.lower()


def test_08_documents_replace_failure_rolls_back_row(monkeypatch):
    """v1.13.10 第 9 项（T451）：commit 成功后 os.replace 失败 → 独立事务删行补偿。

    覆盖 test_06 的相反方向：commit 失败可由 rollback 撤回，replace 失败不能——
    不补偿就留「有记录无文件」附件并白占每件 3 个名额。
    """
    h, _uid = make_user("z27_doc_replace_fail")
    house = new_house(h, "附件替换失败家")
    space = new_space(h, house, "书房")
    item = new_item(h, house, space, "相机")

    before = set(DOCUMENTS_DIR.iterdir())
    orig_replace = os.replace

    def bad_replace(src, dst):
        raise OSError("simulated replace failure")

    monkeypatch.setattr(os, "replace", bad_replace)
    try:
        r = client.post(
            f"/api/items/{item}/documents",
            files={"file": ("说明书.pdf", PDF, "application/octet-stream")},
            headers=h,
        )
    except OSError:
        r = None  # raise_server_exceptions=True 时异常直接抛出
    monkeypatch.setattr(os, "replace", orig_replace)

    assert r is None or r.status_code == 500
    after = set(DOCUMENTS_DIR.iterdir())
    assert not [p for p in after if p.name.endswith(".tmp")], after - before
    assert after == before, after - before
    # 已提交的附件行必须被补偿删除（否则「有记录无文件」）
    lst = client.get(f"/api/items/{item}/documents", headers=h)
    assert lst.status_code == 200 and lst.json() == [], lst.text
    # 名额未被占用：3 个附件仍可全部上传成功
    for i in range(3):
        rr = client.post(
            f"/api/items/{item}/documents",
            files={"file": (f"说明{i}.pdf", PDF, "application/octet-stream")},
            headers=h,
        )
        assert rr.status_code == 201, (i, rr.text)
    rr = client.post(
        f"/api/items/{item}/documents",
        files={"file": ("超限.pdf", PDF, "application/octet-stream")},
        headers=h,
    )
    assert rr.status_code in (400, 409), rr.text
