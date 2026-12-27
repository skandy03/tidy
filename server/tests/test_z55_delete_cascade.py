# -*- coding: utf-8 -*-
"""v1.13.11 第 4 项（M-3）：删空间子树家庭过滤 / 删家庭清借单三表 / 头像引用计数。

- 脏数据（他家庭空间 parent 指向本家庭空间）下删空间不得连带删他家；
- 删家庭后 item_loans / loan_lines / loan_events 零残留，活跃借单先取消并通知借用人；
- 物品永久删除时，仍被 users.avatar_file 引用的图片不得删盘。
"""
import uuid

from app import models
from app.database import SessionLocal
from tests.collab_helpers import (
    add_member,
    client,
    make_user,
    new_house,
    new_item,
    new_space,
)


def _tag(prefix: str) -> str:
    return f"z55-{prefix}-{uuid.uuid4().hex[:8]}"


def _space_ids(headers, house_id):
    r = client.get(f"/api/spaces?house_id={house_id}", headers=headers)
    assert r.status_code == 200, r.text
    return {s["id"] for s in r.json()}


def test_01_delete_space_does_not_touch_cross_house_children():
    a_h, _ = make_user(_tag("aowner"))
    house_a = new_house(a_h, _tag("ha"))
    root_a = new_space(a_h, house_a, _tag("root"))

    b_h, _ = make_user(_tag("bowner"))
    house_b = new_house(b_h, _tag("hb"))
    other_b = new_space(b_h, house_b, _tag("other"))

    # 脏数据：B 家庭空间的 parent 指向 A 家庭的空间（历史跨家庭残留）
    with SessionLocal() as db:
        sp = db.get(models.Space, other_b)
        sp.parent_id = root_a
        db.commit()

    r = client.delete(f"/api/spaces/{root_a}", headers=a_h)
    assert r.status_code == 204, r.text

    # 他家庭空间必须还在
    assert other_b in _space_ids(b_h, house_b), "跨家庭子空间被误删"
    # A 家庭只剩系统自带空间（垃圾桶/回收站/待整理等），root 已删
    assert root_a not in _space_ids(a_h, house_a)


def test_02_delete_house_clears_loan_tables_and_notifies_borrower():
    owner_h, owner_id = make_user(_tag("owner"))
    house = new_house(owner_h, _tag("h"))
    room = new_space(owner_h, house, _tag("room"))
    item = new_item(owner_h, house, room, _tag("i"), quantity=10)

    borrower_h, borrower_id = make_user(_tag("borrower"))
    add_member(house, borrower_id, "viewer")

    r = client.post(
        f"/api/houses/{house}/loans",
        json={"item_id": item, "borrower_user_id": borrower_id, "quantity": 2},
        headers=owner_h,
    )
    assert r.status_code == 201, r.text
    loan_id = r.json()["id"]

    r = client.delete(f"/api/houses/{house}", headers=owner_h)
    assert r.status_code == 204, r.text

    with SessionLocal() as db:
        assert db.query(models.ItemLoan).filter(models.ItemLoan.house_id == house).count() == 0
        assert db.query(models.LoanLine).filter(models.LoanLine.loan_id == loan_id).count() == 0
        assert db.query(models.LoanEvent).filter(models.LoanEvent.loan_id == loan_id).count() == 0
        assert db.query(models.Item).filter(models.Item.house_id == house).count() == 0

    # 借用人收到「借用已取消」说明（口径对齐物品物理删除）
    notif = client.get("/api/notifications", headers=borrower_h).json()
    assert any("借用已取消" in n["title"] for n in notif), notif


def test_03_avatar_reference_keeps_image_on_item_permanent_delete(monkeypatch):
    owner_h, owner_id = make_user(_tag("avatar"))
    house = new_house(owner_h, _tag("h"))
    room = new_space(owner_h, house, _tag("room"))
    image_file = f"{uuid.uuid4()}.jpg"
    item = new_item(owner_h, house, room, _tag("i"), quantity=1)
    r = client.put(
        f"/api/items/{item}",
        json={
            "house_id": house, "space_id": room, "name": _tag("i"),
            "quantity": 1, "image_file": image_file,
        },
        headers=owner_h,
    )
    assert r.status_code == 200, r.text

    # 屋主头像复用同一张图（users.avatar_file 存原图文件名）
    with SessionLocal() as db:
        u = db.get(models.User, owner_id)
        u.avatar_file = image_file
        db.commit()

    calls: list[str] = []
    monkeypatch.setattr(
        "app.routers.items.delete_image_files", lambda f: calls.append(f)
    )
    r = client.delete(f"/api/items/{item}?permanent=true", headers=owner_h)
    assert r.status_code == 204, r.text
    assert calls == [], "头像仍在引用的图片被删盘"

    # 解除头像引用后再删同类物品：计数归零即删盘（回归正常语义）
    with SessionLocal() as db:
        u = db.get(models.User, owner_id)
        u.avatar_file = None
        db.commit()
    item2 = new_item(owner_h, house, room, _tag("j"), quantity=1)
    r = client.put(
        f"/api/items/{item2}",
        json={
            "house_id": house, "space_id": room, "name": _tag("j"),
            "quantity": 1, "image_file": image_file,
        },
        headers=owner_h,
    )
    assert r.status_code == 200, r.text
    r = client.delete(f"/api/items/{item2}?permanent=true", headers=owner_h)
    assert r.status_code == 204, r.text
    assert calls == [image_file], calls


def test_04_delete_space_normal_path_still_works():
    owner_h, _ = make_user(_tag("normal"))
    house = new_house(owner_h, _tag("h"))
    root = new_space(owner_h, house, _tag("root"))
    child = new_space(owner_h, house, _tag("child"))
    # 建子空间：直接改 parent（创建端点不支持嵌套参数时也覆盖树形路径）
    with SessionLocal() as db:
        sp = db.get(models.Space, child)
        sp.parent_id = root
        db.commit()

    r = client.delete(f"/api/spaces/{root}", headers=owner_h)
    assert r.status_code == 204, r.text
    left = _space_ids(owner_h, house)
    assert root not in left and child not in left, "子树应整体删除（含子空间）"
