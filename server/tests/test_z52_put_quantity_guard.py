# -*- coding: utf-8 -*-
"""v1.13.11 第 1 项（M-1）：PUT 编辑物品的数量/计数方式与 quantity 端点同口径。

口径（计划 §2.1 + §五.1 定稿）：
- PUT 的 quantity 与库内值不同且低于未归还借出量 → 409；
- PUT 允许落到 0（纯数值编辑，不触发「移垃圾桶 + 重置 1」）；
- 有未归还借单时 tracking_mode 互切 → 409；无借单互切 200；
- PUT 仍不写 quantity_logs（流水只由 quantity 端点记）。
"""
import uuid

from tests.collab_helpers import client, make_user, new_house, new_item, new_space


def _tag(prefix: str) -> str:
    return f"z52-{prefix}-{uuid.uuid4().hex[:8]}"


def _setup(tag: str):
    owner_h, _ = make_user(_tag(tag))
    house = new_house(owner_h, _tag("h"))
    room = new_space(owner_h, house, _tag("room"))
    return owner_h, house, room


def _payload(owner_h, item_id: str, **over) -> dict:
    """以当前 GET 结果为基础构造 PUT 全量体（ItemIn 全字段覆盖语义）。"""
    cur = client.get(f"/api/items/{item_id}", headers=owner_h)
    assert cur.status_code == 200, cur.text
    body = cur.json()
    body.update(over)
    return body


def _put(owner_h, item_id: str, **over):
    return client.put(f"/api/items/{item_id}", json=_payload(owner_h, item_id, **over), headers=owner_h)


def _loan(owner_h, house, item_id, qty: int):
    r = client.post(
        f"/api/houses/{house}/loans",
        json={"item_id": item_id, "borrower_name": _tag("b"), "quantity": qty},
        headers=owner_h,
    )
    assert r.status_code == 201, r.text
    return r.json()


def test_01_put_quantity_cannot_drop_below_unreturned_loan():
    owner_h, house, room = _setup("floor")
    item = new_item(owner_h, house, room, _tag("i"), quantity=10)
    _loan(owner_h, house, item, 3)

    # 10 → 2 < 借出 3 → 409
    r = _put(owner_h, item, quantity=2)
    assert r.status_code == 409, r.text
    assert "未归还借出数量" in r.json()["detail"], r.json()
    # 库内值未被改动
    assert client.get(f"/api/items/{item}", headers=owner_h).json()["quantity"] == 10

    # 10 → 3 == 借出 3 → 恰好落点放行
    r = _put(owner_h, item, quantity=3)
    assert r.status_code == 200 and r.json()["quantity"] == 3, r.text

    # 3 → 1 < 3 → 409
    r = _put(owner_h, item, quantity=1)
    assert r.status_code == 409, r.text

    # 未改数量（3 → 3）不触发借出量查询，正常 200
    r = _put(owner_h, item, quantity=3)
    assert r.status_code == 200, r.text


def test_02_put_zero_allowed_without_trash_move():
    owner_h, house, room = _setup("zero")
    item = new_item(owner_h, house, room, _tag("i"), quantity=5)
    before = client.get(f"/api/items/{item}", headers=owner_h).json()

    # 定稿：PUT 允许 quantity=0 落库，纯数值编辑，不触发 quantity 端点的清零分支
    r = _put(owner_h, item, quantity=0)
    assert r.status_code == 200, r.text
    after = client.get(f"/api/items/{item}", headers=owner_h).json()
    assert after["quantity"] == 0, after
    assert after["space_id"] == before["space_id"], "PUT 清零不得把物品挪进垃圾桶"


def test_03_put_quantity_does_not_write_quantity_logs():
    owner_h, house, room = _setup("log")
    item = new_item(owner_h, house, room, _tag("i"), quantity=5)

    r = _put(owner_h, item, quantity=9)
    assert r.status_code == 200, r.text
    logs = client.get(f"/api/items/{item}/quantity-logs", headers=owner_h).json()
    assert logs == [], "PUT 改数量不计流水（契约不变）"

    # quantity 端点仍照常记流水
    r = client.post(f"/api/items/{item}/quantity", json={"delta": 1}, headers=owner_h)
    assert r.status_code == 200, r.text
    logs = client.get(f"/api/items/{item}/quantity-logs", headers=owner_h).json()
    assert len(logs) == 1, logs


def test_04_put_tracking_mode_switch_blocked_by_active_loan():
    owner_h, house, room = _setup("mode")
    item = new_item(owner_h, house, room, _tag("i"), quantity=10)
    _loan(owner_h, house, item, 2)

    # 有未归还借单：qty → serial 互切 409
    r = _put(owner_h, item, tracking_mode="serial")
    assert r.status_code == 409, r.text
    assert "不能切换计数方式" in r.json()["detail"], r.json()
    assert client.get(f"/api/items/{item}", headers=owner_h).json()["tracking_mode"] == "qty"

    # 同值（qty → qty）不算互切，放行
    r = _put(owner_h, item, tracking_mode="qty")
    assert r.status_code == 200, r.text


def test_05_put_tracking_mode_switch_allowed_without_loan():
    owner_h, house, room = _setup("mode2")
    item = new_item(owner_h, house, room, _tag("i"), quantity=4)

    r = _put(owner_h, item, tracking_mode="serial")
    assert r.status_code == 200 and r.json()["tracking_mode"] == "serial", r.text
    r = _put(owner_h, item, tracking_mode="qty")
    assert r.status_code == 200 and r.json()["tracking_mode"] == "qty", r.text


def test_06_put_floor_released_after_full_return():
    owner_h, house, room = _setup("return")
    item = new_item(owner_h, house, room, _tag("i"), quantity=10)
    loan = _loan(owner_h, house, item, 4)

    r = _put(owner_h, item, quantity=1)
    assert r.status_code == 409, r.text

    # 全部归还后下限解除，可改到 1（乃至 0）
    det = client.get(f"/api/houses/{house}/loans/{loan['id']}", headers=owner_h).json()
    line = det["lines"][0]
    r = client.post(
        f"/api/houses/{house}/loans/{loan['id']}/return",
        json={"line_id": line["id"], "quantity": line["quantity"], "result": "returned"},
        headers=owner_h,
    )
    assert r.status_code == 200, r.text
    r = _put(owner_h, item, quantity=1)
    assert r.status_code == 200 and r.json()["quantity"] == 1, r.text
