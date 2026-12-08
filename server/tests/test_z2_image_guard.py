"""图片路径穿越防护（P0-1）：入口 400 + 删除兜底不越界。"""
import os

from fastapi.testclient import TestClient

from app.database import IMAGES_DIR
from app.images_utils import delete_image_files, is_safe_filename
from app.main import app

client = TestClient(app)
client.__enter__()


def _setup():
    r = client.post("/api/auth/register", json={"username": "admin", "password": "pass-123456"})
    if r.status_code != 201:
        r = client.post("/api/auth/login", data={"username": "admin", "password": "pass-123456"})
    h = {"Authorization": f"Bearer {r.json()['access_token']}"}
    house = client.post("/api/houses", json={"name": "家"}, headers=h).json()
    room = client.post(
        "/api/spaces", json={"house_id": house["id"], "name": "厨房", "type": "room"}, headers=h
    ).json()
    return h, house, room


def test_is_safe_filename_rejects_traversal():
    assert is_safe_filename("0123abcd-0000-1111-2222-333344445555.jpg")
    assert is_safe_filename("0123abcd-0000-1111-2222-333344445555.webp")
    assert not is_safe_filename("../secret.txt")
    assert not is_safe_filename("..\\secret.txt")
    assert not is_safe_filename("not-a-uuid.jpg")
    assert not is_safe_filename("0123abcd-0000-1111-2222-333344445555.jpg/../../x")
    assert not is_safe_filename("")
    assert not is_safe_filename(None)


def test_item_create_rejects_traversal_image_file():
    h, house, room = _setup()
    r = client.post(
        "/api/items",
        json={
            "house_id": house["id"],
            "space_id": room["id"],
            "name": "恶意物品",
            "image_file": "../../etc/passwd.jpg",
        },
        headers=h,
    )
    assert r.status_code == 400
    assert "image_file" in r.json()["detail"]


def test_space_create_rejects_traversal_image_file():
    h, house, _room = _setup()
    r = client.post(
        "/api/spaces",
        json={"house_id": house["id"], "name": "恶意空间", "image_file": "../evil.jpg"},
        headers=h,
    )
    assert r.status_code == 400


def test_delete_image_files_never_escapes_images_dir():
    """即使 DB 里已被写入非法文件名，删除也只局限在 IMAGES_DIR 内（防御兜底）。"""
    victim = os.path.join(os.path.dirname(IMAGES_DIR), "victim.jpg")
    with open(victim, "w") as f:
        f.write("do-not-delete")
    try:
        delete_image_files("../victim.jpg")
        assert os.path.exists(victim), "路径穿越删掉了 IMAGES_DIR 外的文件！"
    finally:
        os.remove(victim)

    # 合法 uuid 名：文件不存在时静默跳过，不报错
    delete_image_files("0123abcd-0000-1111-2222-333344445555.jpg")
