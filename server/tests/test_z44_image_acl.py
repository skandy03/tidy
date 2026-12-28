# -*- coding: utf-8 -*-
"""v1.13.10 第 1 项（M-8）：图片三档读取归属闸。

覆盖：
1. 上传者本人未绑定预览窗口内可读三档（相机来源上传后删本地副本、回退服务器图）；
2. 跨家庭读原图 / medium / thumb 一律 404，且与「文件不存在」同文案（不透露存在性）；
3. 同家庭 viewer / editor / owner 全放行，200 响应为 private, max-age=60（v1.13.13 收紧）；
4. 404 响应为 Cache-Control: no-store（不进客户端/反代缓存）；
5. 头像：本人与同家庭成员可读，他家庭 404（member_avatar 用网络 URL 展示成员头像）；
6. 空间封面（Space.image_file）同闸；
7. stem 含 % / _ 时不被当作 LIKE 通配误放行。
"""
import io
import uuid

from PIL import Image

from app import models
from app.database import SessionLocal
from tests.collab_helpers import add_member, client, make_user, new_house, new_item, new_space

IMAGE_CACHE = "private, max-age=60"  # v1.13.13 第 10 项（B6）：图片缓存收紧到 60 秒


def _tag(prefix: str) -> str:
    return f"z44-{prefix}-{uuid.uuid4().hex[:8]}"


def _jpeg(color=(90, 140, 60)) -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", (48, 48), color).save(buf, format="JPEG")
    return buf.getvalue()


def _upload(headers, name="photo.jpg") -> str:
    r = client.post(
        "/api/images/upload",
        files={"file": (name, _jpeg(), "application/octet-stream")},
        headers=headers,
    )
    assert r.status_code == 201, r.text
    return r.json()["original"]


def _get(tier: str, filename: str, headers):
    return client.get(f"/api/images/{tier}/{filename}", headers=headers)


def _bind_item_image(item_id: str, filename: str) -> None:
    with SessionLocal() as db:
        db.get(models.Item, item_id).image_file = filename
        db.commit()


def _bind_space_image(space_id: str, filename: str) -> None:
    with SessionLocal() as db:
        db.get(models.Space, space_id).image_file = filename
        db.commit()


def _bind_avatar(user_id: str, filename: str) -> None:
    with SessionLocal() as db:
        db.get(models.User, user_id).avatar_file = filename
        db.commit()


def test_01_uploader_preview_before_bind():
    """上传者本人在未绑定窗口内三档可读（相机来源上传后删本地副本的预览路径）。"""
    h, _uid = make_user(_tag("up"))
    name = _upload(h)
    stem = name.rsplit(".", 1)[0]
    for tier, fn in (
        ("original", name),
        ("medium", f"{stem}_m.webp"),
        ("thumb", f"{stem}_t.webp"),
    ):
        r = _get(tier, fn, h)
        assert r.status_code == 200, f"{tier}: {r.text}"


def test_02_cross_house_404_all_tiers():
    """他家庭用户读已绑定图片的三档全 404，且与不存在文件同文案。"""
    h_a, _ = make_user(_tag("a"))
    house_a = new_house(h_a, _tag("ha"))
    space_a = new_space(h_a, house_a, _tag("sa"))
    item_a = new_item(h_a, house_a, space_a, _tag("ia"))
    name = _upload(h_a)
    stem = name.rsplit(".", 1)[0]
    _bind_item_image(item_a, name)

    h_b, _ = make_user(_tag("b"))
    new_house(h_b, _tag("hb"))

    for tier, fn in (
        ("original", name),
        ("medium", f"{stem}_m.webp"),
        ("thumb", f"{stem}_t.webp"),
    ):
        r = _get(tier, fn, h_b)
        assert r.status_code == 404, f"{tier}: {r.status_code} {r.text}"

    # 不透露存在性：无权访问与真正不存在同文案
    r_missing = _get("original", "no-such-stem.webp", h_b)
    r_denied = _get("original", name, h_b)
    assert r_missing.status_code == r_denied.status_code == 404
    assert r_missing.json()["detail"] == r_denied.json()["detail"]


def test_03_same_house_roles_allowed_and_cache_headers():
    """同家庭 viewer / editor / owner 全放行；200 为 60 秒私有缓存，404 为 no-store。"""
    h_owner, uid_owner = make_user(_tag("own"))
    house = new_house(h_owner, _tag("h"))
    space = new_space(h_owner, house, _tag("s"))
    item = new_item(h_owner, house, space, _tag("i"))
    name = _upload(h_owner)
    stem = name.rsplit(".", 1)[0]
    _bind_item_image(item, name)

    h_viewer, uid_viewer = make_user(_tag("vw"))
    add_member(house, uid_viewer, "viewer")
    h_editor, uid_editor = make_user(_tag("ed"))
    add_member(house, uid_editor, "editor")

    for headers in (h_owner, h_viewer, h_editor):
        r = _get("thumb", f"{stem}_t.webp", headers)
        assert r.status_code == 200, r.text
        assert r.headers["cache-control"] == IMAGE_CACHE, r.headers.get("cache-control")

    h_out, _ = make_user(_tag("out"))
    r404 = _get("thumb", f"{stem}_t.webp", h_out)
    assert r404.status_code == 404
    assert r404.headers["cache-control"] == "no-store", r404.headers.get("cache-control")


def test_04_avatar_owner_and_family_member():
    """头像：本人与同家庭成员可读，他家庭 404（member_avatar 展示成员头像的场景）。"""
    h_a, uid_a = make_user(_tag("ava"))
    house = new_house(h_a, _tag("hav"))
    name = _upload(h_a)
    stem = name.rsplit(".", 1)[0]
    _bind_avatar(uid_a, name)

    h_mate, uid_mate = make_user(_tag("mate"))
    add_member(house, uid_mate, "editor")

    h_out, _ = make_user(_tag("avout"))

    assert _get("thumb", f"{stem}_t.webp", h_a).status_code == 200
    assert _get("thumb", f"{stem}_t.webp", h_mate).status_code == 200
    assert _get("thumb", f"{stem}_t.webp", h_out).status_code == 404


def test_05_space_cover_gated():
    """空间封面同闸：同家庭可读、他家庭 404。"""
    h_a, _ = make_user(_tag("sp"))
    house = new_house(h_a, _tag("hsp"))
    space = new_space(h_a, house, _tag("ssp"))
    name = _upload(h_a)
    stem = name.rsplit(".", 1)[0]
    _bind_space_image(space, name)

    assert _get("medium", f"{stem}_m.webp", h_a).status_code == 200

    h_b, _ = make_user(_tag("spb"))
    new_house(h_b, _tag("hspb"))
    assert _get("medium", f"{stem}_m.webp", h_b).status_code == 404


def test_06_no_like_wildcard_injection():
    """stem 含 % / _ 不被当 LIKE 通配：带 % 的伪造文件名不得读到任何真实图片。"""
    h_a, _ = make_user(_tag("like"))
    house = new_house(h_a, _tag("hl"))
    space = new_space(h_a, house, _tag("sl"))
    item = new_item(h_a, house, space, _tag("il"))
    name = _upload(h_a)
    _bind_item_image(item, name)

    h_out, _ = make_user(_tag("likeout"))
    new_house(h_out, _tag("hlo"))
    r = _get("original", "%.webp", h_out)
    assert r.status_code in (400, 404), r.text
    r2 = _get("original", "_____%2Ewebp", h_out)
    assert r2.status_code in (400, 404), r2.text
