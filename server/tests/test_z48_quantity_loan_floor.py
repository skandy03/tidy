# -*- coding: utf-8 -*-
"""v1.13.10 第 6 项（T417）：减库存不得低于未归还借出量。

口径：delta<0 且落入增量分支（quantity+delta>0）时，目标 < 未归还借出量 → 409；
清零分支（quantity+delta<=0，重置 1 并移入垃圾桶）豁免。
"""
import uuid

from tests.collab_helpers import client, make_user, new_house, new_item, new_space


def _tag(prefix: str) -> str:
    return f"z48-{prefix}-{uuid.uuid4().hex[:8]}"


def _setup(tag: str):
    owner_h, _ = make_user(_tag(tag))
    house = new_house(owner_h, _tag("h"))
    room = new_space(owner_h, house, _tag("room"))
    spaces = client.get(f"/api/spaces?house_id={house}", headers=owner_h).json()
    trash = next(s["id"] for s in spaces if s.get("type") == "trash")
    return owner_h, house, room, trash


def _loan(owner_h, house, item_id, qty: int):
    r = client.post(
        f"/api/houses/{house}/loans",
        json={"item_id": item_id, "borrower_name": _tag("b"), "quantity": qty},
        headers=owner_h,
    )
    assert r.status_code == 201, r.text


def _delta(owner_h, item_id, delta: int):
    return client.post(
        f"/api/items/{item_id}/quantity", json={"delta": delta}, headers=owner_h
    )


def test_01_cannot_drop_below_unreturned_loan():
    owner_h, house, room, _ = _setup("floor")
    item = new_item(owner_h, house, room, _tag("i"), quantity=10)
    _loan(owner_h, house, item, 3)

    # 10-8=2 < 借出 3 → 409
    r = _delta(owner_h, item, -8)
    assert r.status_code == 409, r.text
    assert "未归还借出数量" in r.json()["detail"], r.json()
    # 10-5=5 ≥ 3 → 放行
    r = _delta(owner_h, item, -5)
    assert r.status_code == 200, r.text
    assert r.json()["quantity"] == 5
    # 5-2=3 == 借出 3 → 恰好落点放行
    r = _delta(owner_h, item, -2)
    assert r.status_code == 200 and r.json()["quantity"] == 3, r.text
    # 再减到 2 → 409
    r = _delta(owner_h, item, -1)
    assert r.status_code == 409, r.text


def test_02_zero_out_branch_exempt_and_moves_to_trash():
    owner_h, house, room, trash = _setup("zero")
    item = new_item(owner_h, house, room, _tag("i"), quantity=10)
    _loan(owner_h, house, item, 3)
    # 10-10<=0 → 清零分支：重置 1 并移入垃圾桶（豁免 409）
    r = _delta(owner_h, item, -10)
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["quantity"] == 1, body
    assert body["space_id"] == trash, body


def test_03_no_loan_unaffected_and_put_now_gated():
    owner_h, house, room, _ = _setup("noloan")
    item = new_item(owner_h, house, room, _tag("i"), quantity=10)
    r = _delta(owner_h, item, -8)
    assert r.status_code == 200 and r.json()["quantity"] == 2, r.text

    # v1.13.11 第 1 项（M-1）：PUT 全量编辑侧也补上同一道下限闸
    # （v1.13.10 本项只收紧 quantity 端点时此处为「不设闸」，现随第 1 项收口）
    item2 = new_item(owner_h, house, room, _tag("j"), quantity=10)
    _loan(owner_h, house, item2, 3)
    r = client.put(
        f"/api/items/{item2}",
        json={"house_id": house, "space_id": room, "name": _tag("j"), "quantity": 1},
        headers=owner_h,
    )
    assert r.status_code == 409, r.text
    assert "未归还借出数量" in r.json()["detail"], r.json()
