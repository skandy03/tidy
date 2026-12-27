"""M1+M2 冒烟用例：注册登录 → house/space/item 全链路 → 图片三档 → 导入导出幂等。"""
import io
import json

from fastapi.testclient import TestClient
from PIL import Image

from app.main import app

# 用 with 触发 lifespan（启动迁移）
client = TestClient(app)
client.__enter__()


def _jpg_bytes(size: int = 800, color=(20, 120, 200)) -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", (size, size // 2), color).save(buf, format="JPEG")
    return buf.getvalue()


def test_full_flow():
    # --- 注册（会话内新库，第一个用户）---
    r = client.post("/api/auth/register", json={"username": "admin", "password": "pass-123456"})
    assert r.status_code == 201, r.text
    tok = r.json()["access_token"]

    # 二次注册关闭
    assert client.post("/api/auth/register", json={"username": "x", "password": "abcdef"}).status_code == 403
    # 未登录
    assert client.get("/api/houses").status_code == 401

    h = {"Authorization": f"Bearer {tok}"}

    # --- house 自动建三个特殊空间 ---
    r = client.post("/api/houses", json={"name": "家"}, headers=h)
    assert r.status_code == 201
    house_id = r.json()["id"]
    spaces = client.get(f"/api/spaces?house_id={house_id}", headers=h).json()
    assert sorted(s["type"] for s in spaces) == ["pending", "recycle", "trash"]

    room = client.post(
        "/api/spaces", json={"house_id": house_id, "name": "厨房", "type": "room"}, headers=h
    ).json()

    # --- 图片上传：三档生成 + 尺寸校验 ---
    r = client.post(
        "/api/images/upload",
        files={"file": ("test.jpg", _jpg_bytes(), "image/jpeg")},
        headers=h,
    )
    assert r.status_code == 201, r.text
    names = r.json()
    for key in ("original", "medium", "thumb"):
        assert names[key]

    thumb_resp = client.get(f"/api/images/thumb/{names['thumb']}", headers=h)
    assert thumb_resp.status_code == 200 and thumb_resp.headers["content-type"] == "image/webp"
    im = Image.open(io.BytesIO(thumb_resp.content))
    assert max(im.size) <= 200

    medium_resp = client.get(f"/api/images/medium/{names['medium']}", headers=h)
    assert medium_resp.status_code == 200
    im = Image.open(io.BytesIO(medium_resp.content))
    assert max(im.size) <= 1080

    orig_resp = client.get(f"/api/images/original/{names['original']}", headers=h)
    # 新图统一 WebP；历史数据仍可能是 JPEG，两种都接受。
    assert orig_resp.status_code == 200
    assert names["original"].endswith(".webp"), names["original"]
    assert orig_resp.headers["content-type"] == "image/webp"

    # --- 历史 JPEG 原图兼容：删掉派生文件后仍能懒生成并读取 ---
    from app.database import IMAGES_DIR, MEDIUM_DIR, THUMBS_DIR  # noqa: E402
    legacy_stem = "legacy-jpeg-original"
    Image.new("RGB", (300, 200), (200, 60, 60)).save(
        IMAGES_DIR / f"{legacy_stem}.jpg", format="JPEG"
    )
    # v1.13.10 第 1 项：三档读取有归属闸，未绑定文件对任何人都 404；
    # 真实历史数据总被物品/空间引用，故按真实形态把 legacy 文件绑到本家庭空间封面。
    from app import models  # noqa: E402
    from app.database import SessionLocal  # noqa: E402
    with SessionLocal() as db:
        db.get(models.Space, room["id"]).image_file = f"{legacy_stem}.jpg"
        db.commit()
    for derived in (
        MEDIUM_DIR / f"{legacy_stem}_m.webp",
        THUMBS_DIR / f"{legacy_stem}_t.webp",
    ):
        if derived.exists():
            derived.unlink()
    r = client.get(f"/api/images/medium/{legacy_stem}.jpg", headers=h)
    assert r.status_code == 200 and r.headers["content-type"] == "image/webp", r.text
    r = client.get(f"/api/images/thumb/{legacy_stem}.jpg", headers=h)
    assert r.status_code == 200 and r.headers["content-type"] == "image/webp", r.text
    r = client.get(f"/api/images/original/{legacy_stem}.jpg", headers=h)
    assert r.status_code == 200 and r.headers["content-type"] == "image/jpeg", r.text

    # 无 token 读图 401
    assert client.get(f"/api/images/thumb/{names['thumb']}").status_code == 401
    # 路径穿越拒绝
    assert client.get("/api/images/thumb/..%2Fsecret.webp", headers=h).status_code in (400, 404)

    # --- 物品带图 ---
    r = client.post(
        "/api/items",
        json={
            "house_id": house_id,
            "space_id": room["id"],
            "name": "牛奶",
            "quantity": 2,
            "image_file": names["original"],
        },
        headers=h,
    )
    assert r.status_code == 201, r.text
    item_id = r.json()["id"]

    # 复制物品共享同一 image_file（引用计数 = 2）
    r = client.post(
        "/api/items",
        json={
            "house_id": house_id,
            "space_id": room["id"],
            "name": "牛奶-复制",
            "image_file": names["original"],
        },
        headers=h,
    )
    item2_id = r.json()["id"]

    # quantity 原子减到 0 → 垃圾桶
    for _ in range(2):
        r = client.post(f"/api/items/{item_id}/quantity", json={"delta": -1}, headers=h)
    body = r.json()
    trash = next(s for s in spaces if s["type"] == "trash")
    assert body["quantity"] == 1 and body["space_id"] == trash["id"]

    # 物理删除 item1：image_file 仍被 item2 引用 → 文件不删
    client.delete(f"/api/items/{item_id}?permanent=true", headers=h)
    assert client.get(f"/api/images/original/{names['original']}", headers=h).status_code == 200
    # item2 也删 → 文件清理
    client.delete(f"/api/items/{item2_id}?permanent=true", headers=h)
    assert client.get(f"/api/images/original/{names['original']}", headers=h).status_code == 404

    # --- 分类/二级分类：创建 → PUT 改名（id 不变）→ 删除 ---
    r = client.post("/api/categories", json={"name": "食品"}, headers=h)
    assert r.status_code == 201, r.text
    cat_id = r.json()["id"]
    r = client.post("/api/subcategories", json={"category_id": cat_id, "name": "乳制品"}, headers=h)
    assert r.status_code == 201, r.text
    sub_id = r.json()["id"]
    r = client.put(f"/api/subcategories/{sub_id}", json={"category_id": cat_id, "name": "奶制品"}, headers=h)
    assert r.status_code == 200 and r.json()["id"] == sub_id and r.json()["name"] == "奶制品", r.text
    assert client.delete(f"/api/categories/{cat_id}", headers=h).status_code == 204

    # --- 导出 JSON → 清空场景模拟：dry_run 预检不落库 ---
    r = client.post(
        "/api/items",
        json={"house_id": house_id, "space_id": room["id"], "name": "洗发水", "quantity": 1},
        headers=h,
    )
    assert r.status_code == 201, r.text
    shampoo_id = r.json()["id"]

    # --- 批量属性端点：一次请求带回家庭内全部物品属性（消除 N+1）---
    r = client.put(
        f"/api/items/{shampoo_id}/attributes",
        json={"attributes": [{"attribute_id": "attr-color", "value": "红色"}]},
        headers=h,
    )
    assert r.status_code == 200, r.text
    r = client.get(f"/api/items/attributes?house_id={house_id}", headers=h)
    assert r.status_code == 200, r.text
    assert any(
        row["item_id"] == shampoo_id
        and row["attribute_id"] == "attr-color"
        and row["value"] == "红色"
        for row in r.json()
    ), r.text
    assert client.get("/api/items/attributes", headers=h).status_code == 200
    r = client.get("/api/export", headers=h)
    assert r.status_code == 200
    manifest = json.loads(r.content)
    assert manifest["tables"]["items"]

    r = client.post("/api/import?dry_run=true", files={"file": ("e.json", r.content, "application/json")}, headers=h)
    assert r.status_code == 200
    report = r.json()
    assert report["dry_run"] is True
    assert report["reused"]["items"] > 0  # 幂等：全部识别为已存在

    # 真导入（同 id → reuse，不翻倍）
    r = client.post("/api/import?dry_run=false", files={"file": ("e.json", json.dumps(manifest).encode(), "application/json")}, headers=h)
    assert r.status_code == 200, r.text
    items_now = client.get(f"/api/items?house_id={house_id}", headers=h).json()
    assert len(items_now) == len(manifest["tables"]["items"])  # 幂等：没有多出来

    # --- 导出 zip 含图 ---
    r = client.post(
        "/api/images/upload",
        files={"file": ("z.jpg", _jpg_bytes(600), "image/jpeg")},
        headers=h,
    )
    client.post(
        "/api/items",
        json={"house_id": house_id, "space_id": room["id"], "name": "带图品", "image_file": r.json()["original"]},
        headers=h,
    )
    r = client.get("/api/export?include_images=true", headers=h)
    assert r.status_code == 200 and r.headers["content-type"] == "application/zip"

    # zip 回导（dry_run 预检）：DB 回滚且图片目录不得有任何新文件
    def _image_file_count():
        return sum(
            1
            for folder in (IMAGES_DIR, MEDIUM_DIR, THUMBS_DIR)
            for f in folder.iterdir()
            if f.is_file()
        )

    before = _image_file_count()
    r2 = client.post("/api/import?dry_run=true", files={"file": ("e.zip", r.content, "application/zip")}, headers=h)
    assert r2.status_code == 200, r2.text
    assert r2.json()["images_written"] > 0  # 预览报告「将会写入」
    assert "skipped" in r2.json()
    assert _image_file_count() == before  # 但一张都没真落盘

    # --- 删 house 级联（M1 补验）---
    assert client.delete(f"/api/houses/{house_id}", headers=h).status_code == 204
    assert client.get("/api/houses", headers=h).json() == []
