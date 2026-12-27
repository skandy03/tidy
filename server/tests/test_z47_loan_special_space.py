# -*- coding: utf-8 -*-
"""v1.13.10 第 5 项（T422/G1 最小口径）：特殊空间物品不可借出。

垃圾桶/回收站/pending 里的物品 create_loan 409；普通空间不受影响；
物品恢复出特殊空间后可再借。不强制取消既有借单（维持现状）。
"""
import uuid

from tests.collab_helpers import client, make_user, new_house, new_item, new_space


def _tag(prefix: str) -> str:
    return f"z47-{prefix}-{uuid.uuid4().hex[:8]}"


def _setup(tag: str):
    owner_h, _ = make_user(_tag(tag))
    house = new_house(owner_h, _tag("h"))
    room = new_space(owner_h, house, _tag("room"))
    spaces = client.get(f"/api/spaces?house_id={house}", headers=owner_h).json()
    special = {s["type"]: s["id"] for s in spaces if s.get("type") in ("pending", "trash", "recycle")}
    assert set(special) == {"pending", "trash", "recycle"}, special
    return owner_h, house, room, special


def _loan(owner_h, house, item_id):
    return client.post(
        f"/api/houses/{house}/loans",
        json={"item_id": item_id, "borrower_name": _tag("borrower"), "quantity": 1},
        headers=owner_h,
    )


def _move_to(owner_h, item_id, space_id):
    r = client.post(f"/api/items/{item_id}/move", json={"space_id": space_id}, headers=owner_h)
    assert r.status_code == 200, r.text


def test_01_special_spaces_blocked_normal_ok():
    owner_h, house, room, special = _setup("sp")
    # 普通空间：借出正常
    ok_item = new_item(owner_h, house, room, _tag("ok"))
    r = _loan(owner_h, house, ok_item)
    assert r.status_code == 201, r.text

    for kind, space_id in special.items():
        item = new_item(owner_h, house, room, _tag(kind))
        if kind == "trash":
            r = client.delete(f"/api/items/{item}", headers=owner_h)
            assert r.status_code == 204, r.text
        else:
            _move_to(owner_h, item, space_id)
        r = _loan(owner_h, house, item)
        assert r.status_code == 409, (kind, r.text)
        assert r.json()["detail"] == "该物品已在特殊空间，无法借出", (kind, r.json())


def test_02_restored_from_trash_can_loan_again():
    owner_h, house, room, special = _setup("restore")
    item = new_item(owner_h, house, room, _tag("r"))
    r = client.delete(f"/api/items/{item}", headers=owner_h)
    assert r.status_code == 204, r.text
    r = _loan(owner_h, house, item)
    assert r.status_code == 409, r.text
    # 移回普通空间 = 恢复
    _move_to(owner_h, item, room)
    r = _loan(owner_h, house, item)
    assert r.status_code == 201, r.text


def test_03_due_date_must_be_real_calendar_date():
    """v1.13.10 第 11 项（M-12 切片）：due_date 非法日历日期 422，空值不受影响。"""
    owner_h, house, room, special = _setup("due")
    item = new_item(owner_h, house, room, _tag("i"))

    def _create(due):
        body = {"item_id": item, "borrower_name": _tag("b"), "quantity": 1}
        if due is not None:
            body["due_date"] = due
        return client.post(f"/api/houses/{house}/loans", json=body, headers=owner_h)

    r = _create("2026-02-31")
    assert r.status_code == 422, r.text
    assert "到期日不存在" in r.text
    r = _create("2027-02-28")
    assert r.status_code == 201, r.text
    loan = r.json()["id"]
    # 空值/缺省不受影响
    r = _create(None)
    assert r.status_code == 201, r.text
    # 空串不是「不传」：路由层既有格式闸仍按 400 拒（本项不改该语义）
    r = _create("")
    assert r.status_code == 400, r.text

    # 延期入口同样校验
    r = client.post(
        f"/api/houses/{house}/loans/{loan}/extend",
        json={"due_date": "2027-13-01"},
        headers=owner_h,
    )
    assert r.status_code == 422, r.text
    r = client.post(
        f"/api/houses/{house}/loans/{loan}/extend",
        json={"due_date": "2027-03-01"},
        headers=owner_h,
    )
    assert r.status_code == 200, r.text
