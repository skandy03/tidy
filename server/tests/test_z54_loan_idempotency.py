# -*- coding: utf-8 -*-
"""v1.13.11 第 3 项（T303）：借出 / 归还 / 延期三端点 `Idempotency-Key`。

口径：可选 header；同 (用户, 端点, key) 重放返回首次响应，不重复建单 / 不二次扣库存 /
不重复延期；不传 header 行为与旧版完全一致。
"""
import uuid
from datetime import date, timedelta

from tests.collab_helpers import client, make_user, new_house, new_item, new_space


def _tag(prefix: str) -> str:
    return f"z54-{prefix}-{uuid.uuid4().hex[:8]}"


def _setup(tag: str):
    owner_h, _ = make_user(_tag(tag))
    house = new_house(owner_h, _tag("h"))
    room = new_space(owner_h, house, _tag("room"))
    return owner_h, house, room


def _future(days: int = 10) -> str:
    return (date.today() + timedelta(days=days)).isoformat()


def _create(owner_h, house, item_id, qty=2, key=None, borrower_name=None):
    h = dict(owner_h)
    if key is not None:
        h["Idempotency-Key"] = key
    return client.post(
        f"/api/houses/{house}/loans",
        json={"item_id": item_id, "borrower_name": borrower_name or _tag("b"), "quantity": qty},
        headers=h,
    )


def _loans(owner_h, house):
    r = client.get(f"/api/houses/{house}/loans", headers=owner_h)
    assert r.status_code == 200, r.text
    return r.json()


def test_01_create_loan_replay_single_loan():
    owner_h, house, room = _setup("create")
    item = new_item(owner_h, house, room, _tag("i"), quantity=10)
    key = _tag("k")
    borrower = _tag("b")

    r1 = _create(owner_h, house, item, 2, key, borrower_name=borrower)
    assert r1.status_code == 201, r1.text
    loan_id = r1.json()["id"]

    # 重放：同 key + 同请求体 → 返回首次响应，库里只有一条借单
    r2 = _create(owner_h, house, item, 2, key, borrower_name=borrower)
    assert r2.status_code == 201, r2.text
    assert r2.json()["id"] == loan_id
    # v1.14.0 S9：同 key 不同请求体 → 409，不回放也不重复建单
    assert _create(owner_h, house, item, 2, key, borrower_name=_tag("other")).status_code == 409
    assert len(_loans(owner_h, house)) == 1
    # 可用量只被扣一次（10 - 2 = 8）
    assert client.get(f"/api/items/{item}", headers=owner_h).json()["quantity"] == 10
    det = client.get(f"/api/houses/{house}/loans/{loan_id}", headers=owner_h).json()
    assert det["loan"]["quantity"] == 2, det["loan"]


def test_02_create_loan_no_key_unchanged():
    owner_h, house, room = _setup("nokey")
    item = new_item(owner_h, house, room, _tag("i"), quantity=10)

    assert _create(owner_h, house, item, 2).status_code == 201
    assert _create(owner_h, house, item, 2).status_code == 201
    assert len(_loans(owner_h, house)) == 2


def test_03_return_replay_does_not_double_return_or_deduct():
    owner_h, house, room = _setup("return")
    item = new_item(owner_h, house, room, _tag("i"), quantity=10)
    loan = _create(owner_h, house, item, 5).json()
    det = client.get(f"/api/houses/{house}/loans/{loan['id']}", headers=owner_h).json()
    line = det["lines"][0]
    key = _tag("r")

    body = {"line_id": line["id"], "quantity": 2, "result": "lost"}  # lost 会扣库存，便于查二次扣
    h = dict(owner_h)
    h["Idempotency-Key"] = key
    r1 = client.post(
        f"/api/houses/{house}/loans/{loan['id']}/return", json=body, headers=h
    )
    assert r1.status_code == 200, r1.text
    qty_after_first = client.get(f"/api/items/{item}", headers=owner_h).json()["quantity"]
    assert qty_after_first == 8, qty_after_first
    lines_after_first = len(r1.json()["lines"])

    # 重放：响应同首次、行数不变、库存不再被扣
    r2 = client.post(
        f"/api/houses/{house}/loans/{loan['id']}/return", json=body, headers=h
    )
    assert r2.status_code == 200, r2.text
    assert len(r2.json()["lines"]) == lines_after_first
    assert client.get(f"/api/items/{item}", headers=owner_h).json()["quantity"] == 8

    det2 = client.get(f"/api/houses/{house}/loans/{loan['id']}", headers=owner_h).json()
    assert det2["loan"]["returned_quantity"] == 2, det2["loan"]


def test_04_extend_replay_keeps_due_date_and_single_event():
    owner_h, house, room = _setup("extend")
    item = new_item(owner_h, house, room, _tag("i"), quantity=10)
    loan = _create(owner_h, house, item, 2).json()
    key = _tag("e")
    due = _future(20)

    h = dict(owner_h)
    h["Idempotency-Key"] = key
    r1 = client.post(
        f"/api/houses/{house}/loans/{loan['id']}/extend",
        json={"due_date": due},
        headers=h,
    )
    assert r1.status_code == 200 and r1.json()["due_date"] == due, r1.text

    # 同 key 同 body → 回放首次响应
    r2 = client.post(
        f"/api/houses/{house}/loans/{loan['id']}/extend",
        json={"due_date": due},
        headers=h,
    )
    assert r2.status_code == 200 and r2.json()["due_date"] == due, r2.text
    # v1.14.0 S9：同 key 不同 body → 409，既不改到期日也不追加事件
    r3 = client.post(
        f"/api/houses/{house}/loans/{loan['id']}/extend",
        json={"due_date": _future(30)},
        headers=h,
    )
    assert r3.status_code == 409, r3.text

    det = client.get(f"/api/houses/{house}/loans/{loan['id']}", headers=owner_h).json()
    assert det["loan"]["due_date"] == due
    assert [e["event_type"] for e in det["events"]].count("extended") == 1, det["events"]


def test_05_no_key_return_and_extend_unchanged():
    owner_h, house, room = _setup("plain")
    item = new_item(owner_h, house, room, _tag("i"), quantity=10)
    loan = _create(owner_h, house, item, 4).json()
    det = client.get(f"/api/houses/{house}/loans/{loan['id']}", headers=owner_h).json()
    line = det["lines"][0]

    due = _future(25)
    r = client.post(
        f"/api/houses/{house}/loans/{loan['id']}/extend",
        json={"due_date": due},
        headers=owner_h,
    )
    assert r.status_code == 200 and r.json()["due_date"] == due, r.text

    r = client.post(
        f"/api/houses/{house}/loans/{loan['id']}/return",
        json={"line_id": line["id"], "quantity": 4, "result": "returned"},
        headers=owner_h,
    )
    assert r.status_code == 200 and r.json()["loan"]["status"] == "returned", r.text


def test_06_invalid_key_rejected_on_loans():
    owner_h, house, room = _setup("bad")
    item = new_item(owner_h, house, room, _tag("i"), quantity=10)

    r = _create(owner_h, house, item, 1, "y" * 70)
    assert r.status_code == 400 and "幂等键非法" in r.json()["detail"], r.text
    assert _loans(owner_h, house) == []
