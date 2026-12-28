# -*- coding: utf-8 -*-
"""v1.13.14 第 10 项：回收站与图片管线残留（P2，§3-F F6）。

覆盖：
1. 透明通道统一白底合成（不再出「幽灵色」），并在上传响应如实回报 alpha_flattened；
2. WebP / 动图 EXIF / 动画降级如实回报，不再静默承诺落空；
3. 头像写入校验上传者 / 同家庭归属，禁止拿别人的图片 uuid 当自己的头像；
4. GC 清理 images/tidy-img-* 过期临时目录，24h 上传→绑定窗口内避让。
"""
import io
import os
import time
import uuid

from PIL import Image

from app import models
from app.database import IMAGES_DIR, SessionLocal
from app.image_gc import scan_orphans
from app.routers import images as images_router
from tests.collab_helpers import client, make_user, new_house, new_item, new_space


def _tag(prefix: str) -> str:
    return f"z84-{prefix}-{uuid.uuid4().hex[:8]}"


def _upload(headers, content: bytes, name: str = "photo.png", mime: str = "image/png", **fields):
    return client.post(
        "/api/images/upload",
        files={"file": (name, content, mime)},
        data=fields,
        headers=headers,
    )


def _jpeg_with_exif() -> bytes:
    img = Image.new("RGB", (24, 24), (120, 80, 40))
    exif = Image.Exif()
    exif[271] = "TestCamera"
    buf = io.BytesIO()
    img.save(buf, format="JPEG", exif=exif)
    return buf.getvalue()


def _rgba_png() -> bytes:
    img = Image.new("RGBA", (16, 16), (0, 0, 0, 0))
    img.putpixel((2, 2), (255, 0, 0, 255))
    buf = io.BytesIO()
    img.save(buf, format="PNG")
    return buf.getvalue()


def _animated_gif() -> bytes:
    a = Image.new("RGB", (16, 16), (255, 0, 0))
    b = Image.new("RGB", (16, 16), (0, 0, 255))
    buf = io.BytesIO()
    a.save(buf, format="GIF", save_all=True, append_images=[b], duration=100, loop=0)
    return buf.getvalue()


def test_01_alpha_flattened_to_white():
    """带透明通道的 PNG → 三档统一白底合成，透明像素不再是幽灵色。"""
    h, _ = make_user(_tag("alpha"))
    r = _upload(h, _rgba_png())
    assert r.status_code == 201, r.text
    body = r.json()
    assert body["alpha_flattened"] is True, body
    assert body["animated_dropped"] is False, body
    original = client.get(f"/api/images/original/{body['original']}", headers=h)
    assert original.status_code == 200, original.text
    im = Image.open(io.BytesIO(original.content)).convert("RGB")
    assert im.getpixel((8, 8)) == (255, 255, 255), im.getpixel((8, 8))
    r0, g0, b0 = im.getpixel((2, 2))
    assert r0 > g0 + 30 and r0 > b0 + 30, (r0, g0, b0)
    # 派生图同样白底
    for key in ("medium", "thumb"):
        d = client.get(f"/api/images/{key}/{body[key]}", headers=h)
        assert d.status_code == 200, (key, d.text)
        dim = Image.open(io.BytesIO(d.content)).convert("RGB")
        px = dim.getpixel((dim.width // 2, dim.height // 2))
        assert px == (255, 255, 255), (key, px)


def test_02_webp_and_animated_downgrade_honestly_reported():
    """WebP 保留 EXIF 静默失效 / 动图仅首帧：响应字段如实回报，不再骗人。"""
    h, _ = make_user(_tag("downgrade"))
    exif = Image.Exif()
    exif[271] = "WebPCamera"
    webp = io.BytesIO()
    Image.new("RGB", (16, 16), (30, 60, 90)).save(webp, format="WEBP", exif=exif)
    r = _upload(h, webp.getvalue(), "source.webp", "image/webp", preserve_exif="true")
    assert r.status_code == 201, r.text
    b = r.json()
    assert b["preserve_exif_requested"] is True
    assert b["exif_preserved"] is False
    assert b["original"].endswith(".webp")

    r_gif = _upload(h, _animated_gif(), "ani.gif", "image/gif")
    assert r_gif.status_code == 201, r_gif.text
    g = r_gif.json()
    assert g["animated_dropped"] is True, g
    assert g["original"].endswith(".webp")

    # JPEG 源 + preserve_exif=true 仍能真保留
    r_jpg = _upload(h, _jpeg_with_exif(), "photo.jpg", "image/jpeg", preserve_exif="true")
    assert r_jpg.status_code == 201, r_jpg.text
    j = r_jpg.json()
    assert j["exif_preserved"] is True
    assert j["original"].endswith(".jpg")


def test_03_avatar_ownership_gate():
    """头像不能随便拿别人的图片 uuid 当自己的；本人上传 / 本人当前头像可重设。"""
    ha, ua = make_user(_tag("a"))
    hb, ub = make_user(_tag("b"))
    r = _upload(ha, _jpeg_with_exif(), "mine.jpg", "image/jpeg")
    assert r.status_code == 201, r.text
    name = r.json()["original"]
    assert client.put("/api/auth/me/avatar", json={"original": name}, headers=ha).status_code == 200
    bad = client.put("/api/auth/me/avatar", json={"original": name}, headers=hb)
    assert bad.status_code == 400, bad.text
    assert "只能使用本人上传" in bad.json()["detail"]

    rb = _upload(hb, _jpeg_with_exif(), "b.jpg", "image/jpeg")
    assert rb.status_code == 201, rb.text
    assert client.put(
        "/api/auth/me/avatar", json={"original": rb.json()["original"]}, headers=hb
    ).status_code == 200
    # 上传窗口过期后，重设自己当前头像仍允许
    images_router._recent_uploads.clear()
    assert client.put("/api/auth/me/avatar", json={"original": name}, headers=ha).status_code == 200

    # 他家物品绑定的图片即便上传窗口已过，也不能被外家庭成员据为头像
    house_a = new_house(ha, "A 的家")
    space_a = new_space(ha, house_a, "客厅")
    bound = _upload(ha, _rgba_png(), "bound.png")
    assert bound.status_code == 201, bound.text
    bound_name = bound.json()["original"]
    bound_item = new_item(ha, house_a, space_a, "绑定图物品")
    with SessionLocal() as db:
        db.query(models.Item).filter(models.Item.id == bound_item).update(
            {"image_file": bound_name}, synchronize_session=False
        )
        db.commit()
    images_router._recent_uploads.clear()
    bad2 = client.put("/api/auth/me/avatar", json={"original": bound_name}, headers=hb)
    assert bad2.status_code == 400, bad2.text


def test_04_gc_cleans_tidy_img_tmpdirs_and_spares_upload_window():
    """GC 清过期 tidy-img-* 目录；24h 上传→绑定窗口内避让，绑定写入不被抢跑。"""
    h, _ = make_user(_tag("gc"))
    old = time.time() - 48 * 3600
    stem = uuid.uuid4().hex
    tmpdir = IMAGES_DIR / f"tidy-img-{stem}-deadbeef"
    tmpdir.mkdir(exist_ok=True)
    payload = tmpdir / "frag.webp"
    payload.write_bytes(b"x" * 64)
    os.utime(tmpdir, (old, old))
    recent_dir = IMAGES_DIR / f"tidy-img-{uuid.uuid4().hex}-fresh"
    recent_dir.mkdir(exist_ok=True)
    (recent_dir / "frag.webp").write_bytes(b"y" * 32)
    try:
        with SessionLocal() as db:
            preview = scan_orphans(db, grace_hours=24, dry_run=True)
        rows = {o["name"]: o for o in preview["orphans"]}
        assert tmpdir.name in rows, rows.keys()
        assert rows[tmpdir.name]["kind"] == "images_tmpdir"
        assert rows[tmpdir.name]["path"] == f"images/{tmpdir.name}"
        assert rows[tmpdir.name]["bytes"] == 64
        assert recent_dir.name not in rows

        # 24h 上传窗口：即使把 mtime 改旧、grace 收窄到 1h，也不得删未绑定新图
        up = _upload(h, _rgba_png())
        assert up.status_code == 201, up.text
        fresh_file = IMAGES_DIR / up.json()["original"]
        os.utime(fresh_file, (old, old))

        with SessionLocal() as db:
            ran = scan_orphans(db, grace_hours=1, dry_run=False)
        assert not tmpdir.exists(), "过期 tidy-img-* 目录未清理"
        assert recent_dir.exists(), "未过期目录被误删"
        assert fresh_file.exists(), "上传→绑定窗口内的图片被 GC 抢跑"
        assert ran["deleted_count"] >= 1
    finally:
        if tmpdir.exists():
            import shutil
            shutil.rmtree(tmpdir, ignore_errors=True)
        if recent_dir.exists():
            import shutil
            shutil.rmtree(recent_dir, ignore_errors=True)


def test_05_docs_and_client_honesty():
    """文档写明透明白底与降级；设置页明确提示 WebP / 动图不支持。"""
    api = open("../docs/API.md", encoding="utf-8").read()
    assert "白色背景合成" in api
    assert "exif_preserved=false" in api
    assert "tidy-img-" in api
    page = open("../app/lib/pages/profile/server_connection_page.dart", encoding="utf-8").read()
    assert "WebP / 动图不支持" in page
    assert "WebP 与动图不支持保留 EXIF 或动画" in page
    rc = open("app/routers/images.py", encoding="utf-8").read()
    assert "def avatar_stem_claimable(" in rc
    assert "def in_upload_window(" in rc
