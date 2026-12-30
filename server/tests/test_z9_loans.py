# -*- coding: utf-8 -*-
"""v8 B 借出归还：数量上限/serial 强制 1/逐行归还/C8 拆行/通知/外部代还/删除联动。

命名 test_z9_ 排在 smoke 之后（B12）。v7 C1：不写 quantity_logs、不改 items.quantity。
"""
from datetime import timedelta

from app.timeutil import utc_now_naive
from tests.collab_helpers import add_member, client, make_user, new_house, new_item, new_space


def _setup(quantity=5, tracking="qty"):
    owner_h, owner_id = make_user("loan_owner")
    borrower_h, borrower_id = make_user("loan_borrower")
    house_id = new_house(owner_h, "借出家庭")
    add_member(house_id, borrower_id, "editor", "借用人")
    space_id = new_space(owner_h, house_id, "工具间")
    item_id = new_item(owner_h, house_id, space_id, "电钻", quantity=quantity, tracking_mode=tracking)
    return {
        "owner_h": owner_h, "owner_id": owner_id,
        "borrower_h": borrower_h, "borrower_id": borrower_id,
        "house_id": house_id, "space_id": space_id, "item_id": item_id,
    }


def _loan(d, quantity=2, borrower_user_id=None, borrower_name=None, due_date=None):
    body = {"item_id": d["item_id"], "quantity": quantity}
    if borrower_user_id is not None:
        body["borrower_user_id"] = borrower_user_id
    if borrower_name:
        body["borrower_name"] = borrower_name
    if due_date:
        body["due_date"] = due_date
    return client.post(f"/api/houses/{d['house_id']}/loans", json=body, headers=d["owner_h"])


def test_create_loan_and_notification():
    d = _setup()
    # v1.13.11 第 9 项：借出提醒只在到期前 3 天内写，用例用「明天到期」
    soon = (utc_now_naive() + timedelta(days=1)).date().isoformat()
    r = _loan(d, quantity=2, borrower_user_id=d["borrower_id"], due_date=soon)
    assert r.status_code == 201, r.text
    loan = r.json()
    assert loan["item_name"] == "电钻" and loan["status"] == "active"
    assert loan["borrower_name_snapshot"] == "借用人"

    # 借用人收到 loan_due 通知（owner_id 正确）
    notes = client.get("/api/notifications", headers=d["borrower_h"]).json()
    assert any(n["type"] == "loan_due" and n["item_id"] == d["item_id"] for n in notes)
    # 出借人不可见
    owner_notes = client.get("/api/notifications", headers=d["owner_h"]).json()
    assert not any(n["type"] == "loan_due" and n["item_id"] == d["item_id"] for n in owner_notes)

    # 详情含行 + 事件
    det = client.get(
        f"/api/houses/{d['house_id']}/loans/{loan['id']}", headers=d["owner_h"]
    ).json()
    assert len(det["lines"]) == 1 and det["lines"][0]["status"] == "active"
    assert det["events"][0]["event_type"] == "created"

    # 家庭动态：创建借出落一条 loan_create
    feed = client.get(f"/api/houses/{d['house_id']}/activity", headers=d["owner_h"]).json()
    row = next(x for x in feed if x["action"] == "loan_create" and x["target_id"] == loan["id"])
    assert "电钻" in row["summary"] and "借用人" in row["summary"]


def test_quantity_cap_and_serial():
    # qty 上限：借 5（=在库）OK，再借 1 → 400
    d = _setup(quantity=5)
    assert _loan(d, quantity=5, borrower_user_id=d["borrower_id"]).status_code == 201
    r = _loan(d, quantity=1, borrower_user_id=d["borrower_id"])
    assert r.status_code == 400 and "可用 0" in r.json()["detail"]

    # serial 强制 1：借 2 → 400
    d2 = _setup(quantity=1, tracking="serial")
    r = _loan(d2, quantity=2, borrower_user_id=d2["borrower_id"])
    assert r.status_code == 400 and "逐件" in r.json()["detail"]
    assert _loan(d2, quantity=1, borrower_user_id=d2["borrower_id"]).status_code == 201


def test_borrower_validation():
    d = _setup()
    # 借用人不是家庭成员
    outsider_h, outsider_id = make_user("loan_out")
    r = _loan(d, borrower_user_id=outsider_id)
    assert r.status_code == 400 and "不是家庭成员" in r.json()["detail"]
    # 两者都空
    r = _loan(d, borrower_user_id=None, borrower_name="")
    assert r.status_code == 400 and "不能为空" in r.json()["detail"]


def test_return_full_line():
    d = _setup()
    r = _loan(d, quantity=3, borrower_user_id=d["borrower_id"])
    loan_id = r.json()["id"]
    det = client.get(f"/api/houses/{d['house_id']}/loans/{loan_id}", headers=d["owner_h"]).json()
    line_id = det["lines"][0]["id"]

    rr = client.post(
        f"/api/houses/{d['house_id']}/loans/{loan_id}/return",
        json={"line_id": line_id, "quantity": 3, "result": "returned"}, headers=d["owner_h"],
    )
    assert rr.status_code == 200, rr.text
    out = rr.json()
    assert out["loan"]["status"] == "returned" and out["loan"]["returned_quantity"] == 3
    assert out["lines"][0]["status"] == "returned"
    # 事件流水：returned
    assert any(e["event_type"] == "returned" for e in out["events"])
    # 家庭动态：归还落一条 loan_return（摘要含件数与「归还」）
    feed = client.get(f"/api/houses/{d['house_id']}/activity", headers=d["owner_h"]).json()
    row = next(x for x in feed if x["action"] == "loan_return" and x["target_id"] == loan_id)
    assert "归还" in row["summary"]


def test_return_partial_split_c8():
    """借 3 还 2 → 拆行（新结清行 + 原行剩 1 active）；再还 1 damaged → 整行结清。"""
    d = _setup()
    r = _loan(d, quantity=3, borrower_user_id=d["borrower_id"])
    loan_id = r.json()["id"]
    det = client.get(f"/api/houses/{d['house_id']}/loans/{loan_id}", headers=d["owner_h"]).json()
    line_id = det["lines"][0]["id"]

    rr = client.post(
        f"/api/houses/{d['house_id']}/loans/{loan_id}/return",
        json={"line_id": line_id, "quantity": 2, "result": "returned"}, headers=d["owner_h"],
    )
    out = rr.json()
    statuses = sorted(l["status"] for l in out["lines"])
    qty = sorted(l["quantity"] for l in out["lines"])
    assert statuses == ["active", "returned"] and qty == [1, 2]  # 拆行成功
    assert out["loan"]["status"] == "active"  # 未全结清
    assert out["loan"]["returned_quantity"] == 2

    # 剩余 active 行整行结清为 damaged
    active_line = next(l for l in out["lines"] if l["status"] == "active")
    rr = client.post(
        f"/api/houses/{d['house_id']}/loans/{loan_id}/return",
        json={"line_id": active_line["id"], "quantity": 1, "result": "damaged"}, headers=d["owner_h"],
    )
    out = rr.json()
    assert out["loan"]["status"] == "returned"
    assert any(l["status"] == "damaged" for l in out["lines"])
    assert any(e["event_type"] == "returned" and "损坏" in (e["note"] or "") for e in out["events"])


def test_overdue_filter_and_local_date():
    d = _setup()
    # 过期借用：due_date 过去
    r = _loan(d, quantity=1, borrower_user_id=d["borrower_id"], due_date="2020-01-01")
    assert r.status_code == 201, r.text
    # 未过期
    r2 = _loan(d, quantity=1, borrower_user_id=d["borrower_id"], due_date="2099-01-01")
    overdue = client.get(
        f"/api/houses/{d['house_id']}/loans?overdue=true&tz_offset_minutes=480", headers=d["owner_h"]
    ).json()
    assert len(overdue) == 1 and overdue[0]["due_date"] == "2020-01-01"
    all_loans = client.get(f"/api/houses/{d['house_id']}/loans", headers=d["owner_h"]).json()
    assert len(all_loans) == 2
    mine = client.get(
        f"/api/houses/{d['house_id']}/loans?mine=true", headers=d["borrower_h"]
    ).json()
    assert len(mine) == 2


def test_external_borrower_no_notification_and_owner_return():
    d = _setup()
    r = _loan(d, quantity=2, borrower_name="邻居老王")
    assert r.status_code == 201, r.text
    loan_id = r.json()["id"]
    # 外部借用人无账号 → 不产生任何用户的 loan_due 通知
    owner_notes = client.get("/api/notifications", headers=d["owner_h"]).json()
    assert not any(n["type"] == "loan_due" and n["item_id"] == d["item_id"] for n in owner_notes)
    # owner 代还
    det = client.get(f"/api/houses/{d['house_id']}/loans/{loan_id}", headers=d["owner_h"]).json()
    rr = client.post(
        f"/api/houses/{d['house_id']}/loans/{loan_id}/return",
        json={"line_id": det["lines"][0]["id"], "quantity": 2, "result": "returned"},
        headers=d["owner_h"],
    )
    assert rr.status_code == 200 and rr.json()["loan"]["status"] == "returned"


def test_cancel_and_extend():
    d = _setup()
    # v1.13.11 第 9 项：借出提醒只在到期前 3 天内写，用例用「明天到期」
    soon = (utc_now_naive() + timedelta(days=1)).date().isoformat()
    r = _loan(d, quantity=2, borrower_user_id=d["borrower_id"], due_date=soon)
    loan_id = r.json()["id"]
    # 延期
    ext = client.post(
        f"/api/houses/{d['house_id']}/loans/{loan_id}/extend",
        json={"due_date": "2027-01-15"}, headers=d["owner_h"],
    )
    assert ext.status_code == 200 and ext.json()["due_date"] == "2027-01-15"
    # 取消
    cc = client.post(
        f"/api/houses/{d['house_id']}/loans/{loan_id}/cancel", json={"note": "不想借了"}, headers=d["owner_h"]
    )
    assert cc.status_code == 200 and cc.json()["status"] == "cancelled"
    det = client.get(f"/api/houses/{d['house_id']}/loans/{loan_id}", headers=d["owner_h"]).json()
    assert any(e["event_type"] == "cancelled" and e["quantity"] == 2 for e in det["events"])
    # 家庭动态：取消落一条 loan_cancel
    feed = client.get(f"/api/houses/{d['house_id']}/activity", headers=d["owner_h"]).json()
    assert any(x["action"] == "loan_cancel" and x["target_id"] == loan_id for x in feed)


def test_item_delete_cancels_active_loan_c7():
    """物品软删（移回收站）→ 活跃借用自动 cancelled + 借用人收到说明通知。"""
    d = _setup()
    r = _loan(d, quantity=2, borrower_user_id=d["borrower_id"])
    loan_id = r.json()["id"]
    dr = client.delete(f"/api/items/{d['item_id']}", headers=d["owner_h"])
    assert dr.status_code == 204
    det = client.get(f"/api/houses/{d['house_id']}/loans/{loan_id}", headers=d["owner_h"]).json()
    assert det["loan"]["status"] == "cancelled"
    assert any(e["event_type"] == "cancelled" for e in det["events"])
    notes = client.get("/api/notifications", headers=d["borrower_h"]).json()
    assert any(n["title"] == "借用已取消" for n in notes)
