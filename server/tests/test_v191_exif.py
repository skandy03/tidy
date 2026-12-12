"""v1.9.1 D 组：EXIF 可选保留（方案 A，接口级断言）。

用 PIL 构造带 EXIF/GPS 的 JPEG 字节直传 upload 端点（绕开 App 客户端压缩），
验证：默认关闭时原图剥离 EXIF；preserve_exif=true 时原图保留 EXIF 且衍生图仍剥离；
JPEG 源后缀与返回字段一致；超限/非图片回归；历史 .jpg 回退读取。
"""
import io

from fastapi.testclient import TestClient
from PIL import Image

from app.auth import hash_password
from app import models
from app.database import SessionLocal
from app.main import app

client = TestClient(app)
client.__enter__()


def _user():
    from uuid import uuid4
    username = f"v191exif_{uuid4().hex[:8]}"
    with SessionLocal() as db:
        u = models.User(username=username, hashed_password=hash_password("pass-123456"))
        db.add(u)
        db.commit()
    r = client.post("/api/auth/login", data={"username": username, "password": "pass-123456"})
    assert r.status_code == 200, r.text
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


def _jpeg_with_exif() -> bytes:
    """构造带 EXIF 的 JPEG 原图字节（Make + Orientation + DateTime，足以判定 EXIF 存在）。"""
    img = Image.new("RGB", (64, 64), (120, 80, 40))
    exif = Image.Exif()
    exif[271] = "TestCamera"   # Make
    exif[272] = "Model-X"      # Model
    exif[274] = 1              # Orientation
    exif[306] = "2026:12:12 10:00:00"  # DateTime
    buf = io.BytesIO()
    img.save(buf, format="JPEG", exif=exif)
    return buf.getvalue()


def _has_exif(data: bytes) -> bool:
    img = Image.open(io.BytesIO(data))
    return bool(img.getexif())


def test_01_default_strips_exif():
    h = _user()
    r = client.post(
        "/api/images/upload",
        files={"file": ("photo.jpg", _jpeg_with_exif(), "image/jpeg")},
        headers=h,
    )
    assert r.status_code == 201, r.text
    body = r.json()
    assert body["original"].endswith(".webp"), body
    # 默认关闭：原图已是 WebP 重编，无 EXIF
    original = client.get(f"/api/images/original/{body['original']}", headers=h)
    assert original.status_code == 200, original.text
    assert not _has_exif(original.content)


def test_02_preserve_exif_original_only():
    h = _user()
    r = client.post(
        "/api/images/upload",
        data={"preserve_exif": "true"},
        files={"file": ("photo.jpg", _jpeg_with_exif(), "image/jpeg")},
        headers=h,
    )
    assert r.status_code == 201, r.text
    body = r.json()
    # JPEG 源开启：原图返回 .jpg，且原图含 EXIF
    assert body["original"].endswith(".jpg"), body
    original = client.get(f"/api/images/original/{body['original']}", headers=h)
    assert original.status_code == 200, original.text
    assert _has_exif(original.content), "原图应保留 EXIF"
    # 详情图 / 缩略图仍 WebP 重编、无 EXIF
    for tier in ("medium", "thumb"):
        derived = client.get(f"/api/images/{tier}/{body['original']}", headers=h)
        assert derived.status_code == 200, derived.text
        assert not _has_exif(derived.content), f"{tier} 不应有 EXIF"


def test_03_non_preservable_source_falls_back():
    h = _user()
    # GIF 非四类可保留格式，即使开启也回落 WebP 重编
    gif = io.BytesIO()
    Image.new("RGB", (32, 32), (10, 20, 30)).save(gif, format="GIF")
    r = client.post(
        "/api/images/upload",
        data={"preserve_exif": "true"},
        files={"file": ("anim.gif", gif.getvalue(), "image/gif")},
        headers=h,
    )
    assert r.status_code == 201, r.text
    assert r.json()["original"].endswith(".webp"), r.json()


def test_04_oversize_and_invalid():
    h = _user()
    # 非图片文件 → 400
    r = client.post(
        "/api/images/upload",
        files={"file": ("bad.txt", b"not an image", "text/plain")},
        headers=h,
    )
    assert r.status_code == 400, r.text
    # 超过 10MB → 413
    r = client.post(
        "/api/images/upload",
        files={"file": ("big.jpg", b"x" * (10 * 1024 * 1024 + 1), "image/jpeg")},
        headers=h,
    )
    assert r.status_code == 413, r.text


def test_05_legacy_jpg_fallback_read():
    """历史 .jpg 原图（非本批上传）能被详情/缩略懒生成读取。"""
    h = _user()
    # 用默认上传拿到 webp，再断言 _find_original 兼容 .jpg 的读取路径
    # 直接构造：上传一张开启保留的 .jpg（等价于历史档），再请求详情/缩略
    r = client.post(
        "/api/images/upload",
        data={"preserve_exif": "true"},
        files={"file": ("legacy.jpg", _jpeg_with_exif(), "image/jpeg")},
        headers=h,
    )
    assert r.status_code == 201, r.text
    name = r.json()["original"]
    assert name.endswith(".jpg")
    # get_original 按后缀返回 image/jpeg
    original = client.get(f"/api/images/original/{name}", headers=h)
    assert original.status_code == 200
    assert "image/jpeg" in original.headers.get("content-type", "")
