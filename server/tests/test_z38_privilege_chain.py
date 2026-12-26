# -*- coding: utf-8 -*-
"""v1.13.8 第 9 项 9.1：第七轮 H-2+H-3+H-4 提权链闭环回归。

零前置 id 攻击链：viewer 自建家庭 → 导出全实例 item_attributes / app_notifications
→ 定点回灌受害家庭。断言导出范围与导入归属闸均堵住该链。
"""
import io
import json
import uuid
import zipfile

from app import models
from app.database import IMAGES_DIR
from app.database import SessionLocal
from tests.collab_helpers import add_member, client, make_user, new_house, new_item, new_space


def _tag(prefix: str) -> str:
    return f"z38-{prefix}-{uuid.uuid4().hex[:8]}"


def test_01_export_scoped_and_import_rejects_foreign_house():
    victim_h, victim_id = make_user(_tag("victim"))
    attacker_h, attacker_id = make_user(_tag("attacker"))
    viewer_h, viewer_id = make_user(_tag("viewer"))

    v_house = new_house(victim_h, _tag("vhouse"))
    v_space = new_space(victim_h, v_house, _tag("vspace"))
    v_item = new_item(victim_h, v_house, v_space, _tag("vitem"))
    a_house = new_house(attacker_h, _tag("ahouse"))
    add_member(v_house, viewer_id, "viewer")
    # 复现第七轮 PoC：被邀请 viewer 自建家庭 → 成为自己家庭屋主，获得导出权限
    viewer_own_house = new_house(viewer_h, _tag("viewerhouse"))

    # 受害家庭的私密属性值与通知
    with SessionLocal() as db:
        db.add(models.ItemAttribute(item_id=v_item, attribute_id=_tag("attr"), value="victim-secret"))
        db.add(models.AppNotification(
            id=_tag("notif"), title="受害通知", body="victim-secret",
            type="expire", owner_id=victim_id, item_id=v_item,
        ))
        db.commit()

    # 被邀请 viewer 自建家庭后成为自己家庭的 owner，但不得导出受害家庭的属性/通知
    r = client.get("/api/export", headers=viewer_h)
    assert r.status_code == 200, r.text
    manifest = r.json()
    assert all(row["item_id"] != v_item for row in manifest["tables"]["item_attributes"])
    assert all(row["id"] != _tag("notif") for row in manifest["tables"]["app_notifications"])

    # 构造含受害家庭 house_id 的恶意导入包 → 403
    evil = {
        "tables": {
            "houses": [{"id": v_house, "name": "受害家庭"}],
            "spaces": [{"id": new_space(victim_h, v_house, _tag("evilspace")), "house_id": v_house, "name": "evil", "type": "room"}],
            "item_attributes": [{"item_id": v_item, "attribute_id": _tag("attr"), "value": "injected"}],
        }
    }
    r = client.post("/api/import?dry_run=false", files={"file": ("evil.json", json.dumps(evil).encode(), "application/json")}, headers=viewer_h)
    assert r.status_code == 403, r.text

    # 单独写受害家庭物品的属性也不得放行
    evil2 = {"tables": {"item_attributes": [{"item_id": v_item, "attribute_id": "a", "value": "x"}]}}
    r = client.post("/api/import?dry_run=false", files={"file": ("evil2.json", json.dumps(evil2).encode(), "application/json")}, headers=viewer_h)
    assert r.status_code == 403, r.text

    # 导入通知强制 owner_id 为当前导入者（不得伪造他人通知）
    evil3 = {"tables": {"app_notifications": [{"id": _tag("n2"), "title": "t", "body": "b", "owner_id": victim_id}]}}
    r = client.post("/api/import?dry_run=false", files={"file": ("evil3.json", json.dumps(evil3).encode(), "application/json")}, headers=viewer_h)
    assert r.status_code == 200, r.text
    with SessionLocal() as db:
        row = db.get(models.AppNotification, evil3["tables"]["app_notifications"][0]["id"])
        assert row.owner_id == viewer_id


def test_02_zip_image_only_writes_referenced_stems():
    h, _ = make_user(_tag("zipowner"))
    house = new_house(h, _tag("zh"))
    space = new_space(h, house, _tag("zs"))
    stem = _tag("img")
    unreferenced = _tag("foreign")

    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as zf:
        zf.writestr("manifest.json", json.dumps({"tables": {}}))
        zf.writestr(f"images/{unreferenced}.webp", b"evil")
    r = client.post("/api/import?dry_run=false", files={"file": ("z.zip", buf.getvalue(), "application/zip")}, headers=h)
    assert r.status_code == 200, r.text
    assert r.json()["images_written"] == 0
    assert not (IMAGES_DIR / f"{unreferenced}.webp").exists()

    # 仅允许写入 manifest 实际引用的 stem
    item = new_item(h, house, space, _tag("zi"), 1)
    buf2 = io.BytesIO()
    with zipfile.ZipFile(buf2, "w") as zf:
        zf.writestr("manifest.json", json.dumps({"tables": {"items": [{"id": item, "house_id": house, "space_id": space, "name": "n", "image_file": f"{stem}.webp"}]}}))
        zf.writestr(f"images/{stem}.webp", b"ok")
    r = client.post("/api/import?dry_run=false", files={"file": ("z2.zip", buf2.getvalue(), "application/zip")}, headers=h)
    assert r.status_code == 200, r.text
    assert (IMAGES_DIR / f"{stem}.webp").read_bytes() == b"ok"
    (IMAGES_DIR / f"{stem}.webp").unlink(missing_ok=True)
