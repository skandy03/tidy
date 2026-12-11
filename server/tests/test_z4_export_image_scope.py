"""v1.8.1 S1 回归：export 图片白名单空集不得短路成"打包全库"。

历史缺陷（点检终稿 P0-3）：`if allowed_stems and f.stem not in allowed_stems`
在屋主名下无任何图片时短路跳过过滤 → 全 NAS 图片被打进导出包（跨家庭泄露）。
正确语义：空集 = 导出零图片。
"""
import io
import zipfile

from fastapi.testclient import TestClient

from app import models
from app.database import IMAGES_DIR, SessionLocal
from app.main import app

client = TestClient(app)
client.__enter__()


def _admin_headers() -> dict:
    r = client.post("/api/auth/register", json={"username": "admin", "password": "pass-123456"})
    if r.status_code != 201:
        r = client.post("/api/auth/login", data={"username": "admin", "password": "pass-123456"})
    assert r.status_code in (200, 201), r.text
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


def test_export_empty_stem_set_exports_no_images(tmp_path):
    """他人家庭有图片、自己名下零图片 → 导出 zip 不应包含任何 images/medium/thumbs 文件。"""
    h = _admin_headers()
    # 我的名下建一个家庭（无任何图片）
    house = client.post("/api/houses", json={"name": "空图之家"}, headers=h).json()

    # 库里落一个不属于我名下任何条目的"图片"文件（模拟他人家庭的图/孤儿图；
    # 共享库已初始化不能再注册第二用户，未引用文件足以验证"空集→零导出"）
    foreign = IMAGES_DIR / "foreign-image-not-referenced.jpg"
    foreign.write_bytes(b"\xff\xd8fakejpeg")
    try:
        r = client.get(
            "/api/export",
            params={"include_images": True},
            headers=h,
        )
        assert r.status_code == 200, r.text
        zf = zipfile.ZipFile(io.BytesIO(r.content))
        image_entries = [
            n for n in zf.namelist()
            if n.startswith(("images/", "medium/", "thumbs/")) and not n.endswith("/")
        ]
        assert image_entries == [], f"空集导出不应包含任何图片: {image_entries}"
        manifest = __import__("json").loads(zf.read("manifest.json").decode("utf-8"))
        # 共享库中 admin 名下可能已有多个家庭（先行用例创建），只断言本家庭在导出范围内
        assert any(x["id"] == house["id"] for x in manifest["tables"]["houses"])
    finally:
        foreign.unlink(missing_ok=True)
