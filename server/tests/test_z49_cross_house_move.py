# -*- coding: utf-8 -*-
"""v1.13.10 第 7 项（T418）：单件跨家庭移动的借单/盘点闸 + check_item 归属复核。

与 spaces.move_space_house 同口径：活跃借单 / 源家庭在盘点 → 409；
check_item 补物品当前 house_id 复核（他家/已删除一律 404）。
"""
import uuid

from app import models
from app.database import SessionLocal
from tests.collab_helpers import client, make_user, new_house, new_item, new_space


def _tag(prefix: str) -> str:
    return f"z49-{prefix}-{uuid.uuid4().hex[:8]}"


def _setup(tag: str):
    owner_h, owner_id = make_user(_tag(tag))
    house_a = new_house(owner_h, _tag("A"))
    house_b = new_house(owner_h, _tag("B"))
    room_a = new_space(owner_h, house_a, _tag("ra"))
    room_b = new_space(owner_h, house_b, _tag("rb"))
    return owner_h, owner_id, house_a, house_b, room_a, room_b


def _move(owner_h, item_id, space_id):
    return client.post(
        f"/api/items/{item_id}/move", json={"space_id": space_id}, headers=owner_h
    )


def test_01_active_loan_blocks_then_cancel_allows():
    owner_h, owner_id, house_a, house_b, room_a, room_b = _setup("loan")
    item = new_item(owner_h, house_a, room_a, _tag("i"), quantity=3)
    r = client.post(
        f"/api/houses/{house_a}/loans",
        json={"item_id": item, "borrower_name": _tag("b"), "quantity": 1},
        headers=owner_h,
    )
    assert r.status_code == 201, r.text
    loan = r.json()["id"]

    r = _move(owner_h, item, room_b)
    assert r.status_code == 409, r.text
    assert "未归还借单" in r.json()["detail"], r.json()
    # 同家庭移动不受影响
    assert _move(owner_h, item, room_a).status_code == 200

    r = client.post(f"/api/houses/{house_a}/loans/{loan}/cancel", headers=owner_h)
    assert r.status_code == 200, r.text
    r = _move(owner_h, item, room_b)
    assert r.status_code == 200, r.text
    assert r.json()["house_id"] == house_b


def test_02_active_inventory_blocks_then_close_allows():
    owner_h, owner_id, house_a, house_b, room_a, room_b = _setup("inv")
    item = new_item(owner_h, house_a, room_a, _tag("i"))
    r = client.post(
        f"/api/houses/{house_a}/inventory/sessions",
        json={"space_id": room_a, "title": _tag("盘点"), "assignee_user_ids": [owner_id]},
        headers=owner_h,
    )
    assert r.status_code == 201, r.text
    session = r.json()["id"]

    r = _move(owner_h, item, room_b)
    assert r.status_code == 409, r.text
    assert "盘点" in r.json()["detail"], r.json()

    r = client.post(
        f"/api/houses/{house_a}/inventory/sessions/{session}/close?force=true",
        headers=owner_h,
    )
    assert r.status_code == 200, r.text
    r = _move(owner_h, item, room_b)
    assert r.status_code == 200, r.text
    assert r.json()["house_id"] == house_b


def test_03_no_conflict_move_ok():
    owner_h, owner_id, house_a, house_b, room_a, room_b = _setup("ok")
    item = new_item(owner_h, house_a, room_a, _tag("i"))
    r = _move(owner_h, item, room_b)
    assert r.status_code == 200, r.text
    assert r.json()["house_id"] == house_b
    # 文档冗余归属同步（v10 语义保持）
    r = client.get(f"/api/items/{item}", headers=owner_h)
    assert r.status_code == 200 and r.json()["house_id"] == house_b, r.text


def test_04_check_item_rejects_item_from_other_house():
    owner_h, owner_id, house_a, house_b, room_a, room_b = _setup("check")
    item = new_item(owner_h, house_a, room_a, _tag("i"))
    r = client.post(
        f"/api/houses/{house_a}/inventory/sessions",
        json={"space_id": room_a, "title": _tag("盘点"), "assignee_user_ids": [owner_id]},
        headers=owner_h,
    )
    assert r.status_code == 201, r.text
    session = r.json()["id"]
    mine = client.get(
        f"/api/houses/{house_a}/inventory/assignments/mine", headers=owner_h
    ).json()
    asg = next(a for a in mine if a["session_id"] == session)

    def _check(result="present"):
        return client.post(
            f"/api/houses/{house_a}/inventory/assignments/{asg['id']}/check",
            json={"item_id": item, "result": result},
            headers=owner_h,
        )

    assert _check().status_code == 200
    # 模拟历史脏数据：物品已在 B 家庭，A 的旧快照仍引用它（新闸已挡住这条写入路径）
    with SessionLocal() as db:
        db.get(models.Item, item).house_id = house_b
        db.commit()
    r = _check("missing")
    assert r.status_code == 404, r.text
    from app.deps import RESOURCE_NOT_FOUND_DETAIL
    assert r.json()["detail"] == RESOURCE_NOT_FOUND_DETAIL, r.json()
