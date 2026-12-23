"""v1.9.0 A 组：v7 头像端点 / F1 跨家庭转移短码冲突 / F2 zip 解压预算。"""
import io
import json
import zipfile
import uuid

from fastapi.testclient import TestClient

from app.database import IMAGES_DIR, MEDIUM_DIR, THUMBS_DIR
from app.main import app

client = TestClient(app)
client.__enter__()


def _setup():
    r = client.post("/api/auth/register", json={"username": "admin", "password": "pass-123456"})
    if r.status_code != 201:
        r = client.post("/api/auth/login", data={"username": "admin", "password": "pass-123456"})
        assert r.status_code == 200, r.text
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


def _make_avatar_files() -> str:
    """造三档假图片文件（内容无所谓，端点只校验存在性）。"""
    stem = str(uuid.uuid4())
    from PIL import Image
    img = Image.new("RGB", (8, 8), (10, 20, 30))
    original = f"{stem}.webp"
    img.save(IMAGES_DIR / original, format="WEBP")
    img.save(MEDIUM_DIR / f"{stem}_m.webp", format="WEBP")
    img.save(THUMBS_DIR / f"{stem}_t.webp", format="WEBP")
    return original


# ---------- C 组头像端点 ----------

def test_set_avatar_success_and_clear():
    h = _setup()
    original = _make_avatar_files()
    r = client.put("/api/auth/me/avatar", json={"original": original}, headers=h)
    assert r.status_code == 200, r.text
    assert r.json()["avatar_file"] == original

    me = client.get("/api/auth/me", headers=h).json()
    assert me["avatar_file"] == original

    r = client.delete("/api/auth/me/avatar", headers=h)
    assert r.status_code == 200
    assert r.json()["avatar_file"] is None


def test_set_avatar_rejects_bad_name_and_missing_file():
    h = _setup()
    r = client.put("/api/auth/me/avatar", json={"original": "../evil.webp"}, headers=h)
    assert r.status_code == 400
    r = client.put("/api/auth/me/avatar", json={"original": f"{uuid.uuid4()}.webp"}, headers=h)
    assert r.status_code == 400
    assert "不存在" in r.json()["detail"]


def test_member_out_has_avatar_file_field():
    h = _setup()
    house = client.post("/api/houses", json={"name": "头像字段家"}, headers=h).json()
    members = client.get(f"/api/houses/{house['id']}/members", headers=h).json()
    assert members and "avatar_file" in members[0]
    houses = client.get("/api/houses", headers=h).json()
    own = next(x for x in houses if x["id"] == house["id"])
    assert "member_avatar_files" in own
    assert len(own["member_avatar_files"]) == len(own["member_avatars"])


# ---------- F1 跨家庭转移短码冲突 ----------

def test_move_house_clears_conflicting_short_codes():
    h = _setup()
    a = client.post("/api/houses", json={"name": "F1源家"}, headers=h).json()
    b = client.post("/api/houses", json={"name": "F1目标家"}, headers=h).json()
    # 源家庭：一间房 + 两个物品，分别绑码（含将被转移的）
    room = client.post(
        "/api/spaces", json={"house_id": a["id"], "name": "转移房", "type": "room"}, headers=h
    ).json()
    it1 = client.post(
        "/api/items", json={"house_id": a["id"], "space_id": room["id"], "name": "物1"}, headers=h
    ).json()
    it2 = client.post(
        "/api/items", json={"house_id": a["id"], "space_id": room["id"], "name": "物2"}, headers=h
    ).json()
    assert client.post(f"/api/spaces/{room['id']}/bind-code", json={"code": "AAA2"}, headers=h).status_code == 200
    assert client.post(f"/api/items/{it1['id']}/bind-code", json={"code": "BBB2"}, headers=h).status_code == 200
    assert client.post(f"/api/items/{it2['id']}/bind-code", json={"code": "CCC3"}, headers=h).status_code == 200
    # 目标家庭：占用 AAA2（空间码）与 BBB2（物品码），各命名空间独立
    room_b = client.post(
        "/api/spaces", json={"house_id": b["id"], "name": "目标房", "type": "room"}, headers=h
    ).json()
    it_b = client.post(
        "/api/items", json={"house_id": b["id"], "space_id": room_b["id"], "name": "已有的物"}, headers=h
    ).json()
    assert client.post(f"/api/spaces/{room_b['id']}/bind-code", json={"code": "AAA2"}, headers=h).status_code == 200
    assert client.post(f"/api/items/{it_b['id']}/bind-code", json={"code": "BBB2"}, headers=h).status_code == 200

    r = client.post(f"/api/spaces/{room['id']}/move-house", json={"house_id": b["id"]}, headers=h)
    assert r.status_code == 200, r.text
    assert r.json()["reset_short_codes"] == 2, r.json()  # 空间码 + 物品码各冲突 1

    # 冲突的被清空、未冲突的保留，且全部落到目标家庭
    spaces = {s["id"]: s for s in client.get("/api/spaces", headers=h).json()}
    assert spaces[room["id"]]["short_code"] is None
    assert spaces[room["id"]]["house_id"] == b["id"]
    items = {i["id"]: i for i in client.get("/api/items", headers=h).json()}
    assert items[it1["id"]]["short_code"] is None
    assert items[it1["id"]]["house_id"] == b["id"]
    assert items[it2["id"]]["short_code"] == "CCC3"  # 未冲突保留

    # 源家庭动态留痕含重置说明
    acts = client.get(f"/api/houses/{a['id']}/activity", headers=h).json()
    assert any("短码因与目标家庭冲突已重置" in (x.get("summary") or "") for x in acts)


def test_move_house_no_conflict_reset_zero():
    h = _setup()
    a = client.post("/api/houses", json={"name": "F1无冲突源"}, headers=h).json()
    b = client.post("/api/houses", json={"name": "F1无冲突目标"}, headers=h).json()
    room = client.post(
        "/api/spaces", json={"house_id": a["id"], "name": "干净房", "type": "room"}, headers=h
    ).json()
    r = client.post(f"/api/spaces/{room['id']}/move-house", json={"house_id": b["id"]}, headers=h)
    assert r.status_code == 200, r.text
    assert r.json()["reset_short_codes"] == 0


# ---------- F2 zip 三重预算 ----------

def _zip_bytes(entries: dict[str, bytes]) -> bytes:
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as zf:
        for name, data in entries.items():
            zf.writestr(name, data)
    return buf.getvalue()


def _manifest_json() -> bytes:
    return json.dumps({"tables": {}}, ensure_ascii=False).encode()


def test_import_zip_rejects_too_many_entries(monkeypatch):
    h = _setup()
    from app.routers import export
    monkeypatch.setattr(export, "MAX_ZIP_ENTRIES", 3)
    entries = {"manifest.json": _manifest_json()}
    for i in range(5):
        entries[f"images/{i}.webp"] = b"x" * 10
    r = client.post(
        "/api/import", files={"file": ("bomb.zip", _zip_bytes(entries), "application/zip")},
        headers=h,
    )
    assert r.status_code == 400, r.text
    assert "条目数" in r.json()["detail"]


def test_import_zip_rejects_single_file_over_limit(monkeypatch):
    h = _setup()
    from app.routers import export
    monkeypatch.setattr(export, "MAX_UNCOMPRESSED_PER_FILE", 1024)
    entries = {"manifest.json": _manifest_json(), "images/big.webp": b"x" * 2048}
    r = client.post(
        "/api/import", files={"file": ("bomb.zip", _zip_bytes(entries), "application/zip")},
        headers=h,
    )
    assert r.status_code == 400, r.text
    assert "100MB" in r.json()["detail"]


def test_import_zip_rejects_total_over_limit(monkeypatch):
    h = _setup()
    from app.routers import export
    monkeypatch.setattr(export, "MAX_UNCOMPRESSED_PER_FILE", 1024)
    monkeypatch.setattr(export, "MAX_UNCOMPRESSED_TOTAL", 1000)
    entries = {"manifest.json": _manifest_json()}
    for i in range(3):
        entries[f"images/{i}.webp"] = b"x" * 400
    r = client.post(
        "/api/import", files={"file": ("bomb.zip", _zip_bytes(entries), "application/zip")},
        headers=h,
    )
    assert r.status_code == 400, r.text
    assert "800MB" in r.json()["detail"]  # v10 预算 400→800MB


def test_import_zip_normal_still_works():
    h = _setup()
    entries = {"manifest.json": _manifest_json(), "images/ok.webp": b"x" * 10}
    r = client.post(
        "/api/import", files={"file": ("ok.zip", _zip_bytes(entries), "application/zip")},
        headers=h,
    )
    assert r.status_code == 200, r.text
