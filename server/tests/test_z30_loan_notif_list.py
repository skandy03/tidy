# -*- coding: utf-8 -*-
"""v1.13.7 第 6 项（a）：借还通知精确清理、延期提醒同步与借出列表批量预取。

覆盖：
1. 同一成员对同一物品两笔 active 借单，归还第一笔后未读 loan_due 提醒仍为 is_read=False；
2. 第二笔归还 / 取消后提醒才标已读；
3. list_loans() 20 条记录时 Item 查询次数有界（before_cursor_execute 断言，不再 N+1）；
4. 延期后站内未读 loan_due 提醒文案含新 due_date、旧到期日提醒已标已读；
5. 外部借用人（borrower_user_id=None）不产生通知，借还/延期/取消不回归。
"""
from datetime import timedelta

from sqlalchemy import event

from app.database import engine
from app.timeutil import utc_now_naive
from tests.collab_helpers import add_member, client, make_user, new_house, new_item, new_space


def _day(n: int) -> str:
    """v1.13.11 第 9 项：借出提醒只在「到期日 − 3 天 ≤ 今天」时写，用例必须用近日期。"""
    return (utc_now_naive() + timedelta(days=n)).date().isoformat()


def _setup(tag="a", quantity=10):
    owner_h, owner_id = make_user(f"z30_{tag}_owner")
    borrower_h, borrower_id = make_user(f"z30_{tag}_borrower")
    house = new_house(owner_h, f"借还家_{tag}")
    add_member(house, borrower_id, "editor", f"借用人{tag}")
    space = new_space(owner_h, house, "工具间")
    item = new_item(owner_h, house, space, "电钻", quantity=quantity)
    return {
        "owner_h": owner_h, "owner_id": owner_id,
        "borrower_h": borrower_h, "borrower_id": borrower_id,
        "house": house, "space": space, "item": item,
    }


def _loan(d, quantity=1, borrower_user_id=None, borrower_name=None, due_date=_day(1)):
    body = {"item_id": d["item"], "quantity": quantity}
    if borrower_user_id is not None:
        body["borrower_user_id"] = borrower_user_id
    if borrower_name:
        body["borrower_name"] = borrower_name
    if due_date:
        body["due_date"] = due_date
    r = client.post(f"/api/houses/{d['house']}/loans", json=body, headers=d["owner_h"])
    assert r.status_code == 201, r.text
    return r.json()


def _return_full(d, loan_id):
    det = client.get(f"/api/houses/{d['house']}/loans/{loan_id}", headers=d["owner_h"]).json()
    line = det["lines"][0]
    r = client.post(
        f"/api/houses/{d['house']}/loans/{loan_id}/return",
        json={"line_id": line["id"], "quantity": line["quantity"], "result": "returned"},
        headers=d["owner_h"],
    )
    assert r.status_code == 200, r.text


def _cancel(d, loan_id):
    r = client.post(
        f"/api/houses/{d['house']}/loans/{loan_id}/cancel", json={"note": "取消"}, headers=d["owner_h"]
    )
    assert r.status_code == 200, r.text


def _loan_due_notes(d):
    notes = client.get("/api/notifications", headers=d["borrower_h"]).json()
    return [n for n in notes if n["type"] == "loan_due" and n["item_id"] == d["item"]]


def test_01_two_active_loans_keep_notification_until_last_settled():
    d = _setup("t01")
    l1 = _loan(d, quantity=1, borrower_user_id=d["borrower_id"], due_date=_day(1))
    l2 = _loan(d, quantity=1, borrower_user_id=d["borrower_id"], due_date=_day(2))
    notes = _loan_due_notes(d)
    assert len(notes) == 2 and all(n["is_read"] is False for n in notes)

    # 归还第一笔：第二笔仍 active → 提醒不得被清理
    _return_full(d, l1["id"])
    notes = _loan_due_notes(d)
    assert len(notes) == 2, notes
    assert all(n["is_read"] is False for n in notes), notes

    # 再归还第二笔（该借用人对本物品已无 active）→ 全部标已读
    _return_full(d, l2["id"])
    notes = _loan_due_notes(d)
    assert notes and all(n["is_read"] is True for n in notes), notes


def test_02_cancel_last_loan_clears_but_mid_cancel_keeps():
    d = _setup("t02")
    l1 = _loan(d, quantity=1, borrower_user_id=d["borrower_id"])
    l2 = _loan(d, quantity=1, borrower_user_id=d["borrower_id"])
    _cancel(d, l1["id"])
    notes = _loan_due_notes(d)
    assert all(n["is_read"] is False for n in notes), notes
    _cancel(d, l2["id"])
    notes = _loan_due_notes(d)
    assert notes and all(n["is_read"] is True for n in notes), notes


def test_03_list_loans_bounded_item_queries():
    d = _setup("t03", quantity=100)
    for i in range(20):
        _loan(d, quantity=1, borrower_user_id=d["borrower_id"], due_date=f"2030-01-{i % 28 + 1:02d}")

    count = {"n": 0, "item_sql": 0}

    def _before(conn, cursor, statement, parameters, context, executemany):
        count["n"] += 1
        low = statement.lower()
        if "from items" in low and "item_loans" not in low:
            count["item_sql"] += 1

    event.listen(engine, "before_cursor_execute", _before)
    try:
        r = client.get(f"/api/houses/{d['house']}/loans", headers=d["owner_h"])
        assert r.status_code == 200
        body = r.json()
        assert len(body) >= 20
        assert all(x["item_name"] == "电钻" for x in body)
    finally:
        event.remove(engine, "before_cursor_execute", _before)
    # 批量预取：Item 查询只有 1 条（而非 20 条 N+1）
    assert count["item_sql"] <= 2, count
    assert count["n"] <= 10, count


def test_04_extend_syncs_due_notification():
    d = _setup("t04")
    l1 = _loan(d, quantity=1, borrower_user_id=d["borrower_id"], due_date=_day(1))
    # 延期到新日期
    r = client.post(
        f"/api/houses/{d['house']}/loans/{l1['id']}/extend",
        json={"due_date": _day(3), "note": "再宽限"},
        headers=d["owner_h"],
    )
    assert r.status_code == 200, r.text
    assert r.json()["due_date"] == _day(3)
    notes = _loan_due_notes(d)
    unread = [n for n in notes if n["is_read"] is False]
    read = [n for n in notes if n["is_read"] is True]
    # 旧到期日提醒已标已读，新增一条含新日期的未读提醒
    assert read, notes
    assert unread and all(_day(3) in n["body"] for n in unread), unread
    assert not any(_day(1) in n["body"] for n in unread), unread


def test_05_external_borrower_no_notification_and_flows():
    d = _setup("t05")
    loan = _loan(d, quantity=2, borrower_name="外部老王", due_date="2030-01-01")
    r = client.get("/api/notifications", headers=d["owner_h"]).json()
    assert not any(n["type"] == "loan_due" and n["item_id"] == d["item"] for n in r)
    # 延期不报错且不改出通知
    re = client.post(
        f"/api/houses/{d['house']}/loans/{loan['id']}/extend",
        json={"due_date": "2030-05-05"},
        headers=d["owner_h"],
    )
    assert re.status_code == 200, re.text
    # 外部借用人取消正常
    _cancel(d, loan["id"])
