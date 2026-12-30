# -*- coding: utf-8 -*-
"""v1.13.7 第 4 项（a）：跨家庭空间转移的业务边界（T402）。

覆盖：
1. 子树内有 active 借单 → 409 且物品 / 空间 / 附件 house_id 不变；
2. 仅 returned / cancelled 借单 → 允许转移且历史借单归属不变；
3. 源家庭有 active 盘点任务 → 409；
4. 有 closed 盘点历史 → 允许转移且历史任务仍属源家庭；
5. 短码冲突解绑与正常转移回归不破坏；
6. 双端权限不足仍 403。
"""
from app import models
from app.database import DOCUMENTS_DIR, SessionLocal
from tests.collab_helpers import add_member, client, make_user, new_house, new_item, new_space

PDF = b"%PDF-1.4\n" + b"PDF-BODY" * 3


def _setup(tag):
    owner_h, owner_id = make_user(f"mv_{tag}_owner")
    editor_h, editor_id = make_user(f"mv_{tag}_editor")
    viewer_h, viewer_id = make_user(f"mv_{tag}_viewer")
    home = new_house(owner_h, f"搬家源_{tag}")
    office = new_house(owner_h, f"搬家族_{tag}")
    add_member(home, editor_id, "editor", "编辑")
    add_member(home, viewer_id, "viewer", "只读")
    add_member(office, viewer_id, "viewer", "只读")
    room = new_space(owner_h, home, "书房")
    shelf = new_space(owner_h, home, "书架")
    item = new_item(owner_h, home, room, "词典", quantity=3)
    return {
        "owner_h": owner_h, "owner_id": owner_id,
        "editor_h": editor_h, "editor_id": editor_id,
        "viewer_h": viewer_h, "viewer_id": viewer_id,
        "home": home, "office": office, "room": room, "shelf": shelf, "item": item,
    }


def _loan(owner_h, house_id, item_id, user_id, quantity=1, due_date="2030-01-01"):
    r = client.post(
        f"/api/houses/{house_id}/loans",
        json={
            "item_id": item_id, "quantity": quantity,
            "borrower_user_id": user_id, "due_date": due_date,
        },
        headers=owner_h,
    )
    assert r.status_code == 201, r.text
    return r.json()


def _return_full(owner_h, house_id, loan_id):
    det = client.get(f"/api/houses/{house_id}/loans/{loan_id}", headers=owner_h).json()
    line = det["lines"][0]
    r = client.post(
        f"/api/houses/{house_id}/loans/{loan_id}/return",
        json={"line_id": line["id"], "quantity": line["quantity"], "result": "returned"},
        headers=owner_h,
    )
    assert r.status_code == 200, r.text


def _house_id(fn):
    return fn()


def _hids():
    with SessionLocal() as db:
        return {
            "items": {i.id: i.house_id for i in db.query(models.Item).all()},
            "spaces": {s.id: s.house_id for s in db.query(models.Space).all()},
            "docs": {d.id: d.house_id for d in db.query(models.ItemDocument).all()},
            "loans": {l.id: l.house_id for l in db.query(models.ItemLoan).all()},
            "sessions": {s.id: s.house_id for s in db.query(models.InventorySession).all()},
        }


def _upload_doc(h, item_id):
    r = client.post(
        f"/api/items/{item_id}/documents",
        files={"file": ("说明书.pdf", PDF, "application/octet-stream")},
        headers=h,
    )
    assert r.status_code == 201, r.text
    return r.json()["id"]


def test_01_active_loan_blocks_transfer():
    d = _setup("t01")
    _upload_doc(d["owner_h"], d["item"])
    _loan(d["owner_h"], d["home"], d["item"], d["editor_id"], quantity=1)
    before = _hids()
    r = client.post(
        f"/api/spaces/{d['room']}/move-house", json={"house_id": d["office"]}, headers=d["owner_h"]
    )
    assert r.status_code == 409, r.text
    assert "借单" in r.json()["detail"]
    after = _hids()
    assert after["items"] == before["items"]
    assert after["spaces"] == before["spaces"]
    assert after["docs"] == before["docs"]
    assert after["loans"] == before["loans"]


def test_02_history_only_loan_allows_transfer():
    d = _setup("t02")
    loan = _loan(d["owner_h"], d["home"], d["item"], d["editor_id"], quantity=1)
    _return_full(d["owner_h"], d["home"], loan["id"])
    # cancelled 借单也不应阻止转移
    loan2 = _loan(d["owner_h"], d["home"], d["item"], d["editor_id"], quantity=1)
    r = client.post(
        f"/api/houses/{d['home']}/loans/{loan2['id']}/cancel",
        json={"note": "不借了"},
        headers=d["owner_h"],
    )
    assert r.status_code == 200, r.text

    r = client.post(
        f"/api/spaces/{d['room']}/move-house", json={"house_id": d["office"]}, headers=d["owner_h"]
    )
    assert r.status_code == 200, r.text
    assert r.json()["items"] == 1
    hids = _hids()
    assert hids["items"][d["item"]] == d["office"]
    assert hids["spaces"][d["room"]] == d["office"]
    # 历史借单归属不变（仍在源家庭）
    assert hids["loans"][loan["id"]] == d["home"]
    assert hids["loans"][loan2["id"]] == d["home"]


def test_03_active_inventory_blocks_transfer():
    d = _setup("t03")
    r = client.post(
        f"/api/houses/{d['home']}/inventory/sessions",
        json={
            "space_id": d["room"], "title": "周清点",
            "assignee_user_ids": [d["owner_id"]],
        },
        headers=d["owner_h"],
    )
    assert r.status_code == 201, r.text
    sess_id = r.json()["id"]
    before = _hids()
    r = client.post(
        f"/api/spaces/{d['room']}/move-house", json={"house_id": d["office"]}, headers=d["owner_h"]
    )
    assert r.status_code == 409, r.text
    assert "盘点" in r.json()["detail"]
    after = _hids()
    assert after["items"] == before["items"]
    assert after["spaces"] == before["spaces"]
    assert after["sessions"][sess_id] == d["home"]


def test_04_closed_inventory_allows_transfer_and_keeps_history():
    d = _setup("t04")
    r = client.post(
        f"/api/houses/{d['home']}/inventory/sessions",
        json={
            "space_id": d["room"], "title": "周清点",
            "assignee_user_ids": [d["owner_id"]],
        },
        headers=d["owner_h"],
    )
    sess_id = r.json()["id"]
    # v1.13.13 第 8 项：未盘完关闭需显式 force=true（本用例只验证关闭后允许转移）
    r = client.post(
        f"/api/houses/{d['home']}/inventory/sessions/{sess_id}/close?force=true",
        headers=d["owner_h"],
    )
    assert r.status_code == 200, r.text

    r = client.post(
        f"/api/spaces/{d['room']}/move-house", json={"house_id": d["office"]}, headers=d["owner_h"]
    )
    assert r.status_code == 200, r.text
    hids = _hids()
    assert hids["items"][d["item"]] == d["office"]
    assert hids["sessions"][sess_id] == d["home"]  # 历史盘点仍属源家庭


def test_05_short_code_conflict_and_normal_transfer_regression():
    d = _setup("t05")
    # 让源子树（物品）与目标家庭某空间同码：短码跨家庭允许同码，转移时源侧冲突码被解绑
    tgt_space = new_space(d["owner_h"], d["office"], "目标书架")
    r = client.post(f"/api/spaces/{tgt_space}/bind-code", json={"code": "MV23"}, headers=d["owner_h"])
    assert r.status_code == 200, r.text
    # 源空间（子树根）绑同码，触发与目标家庭同码冲突
    r = client.post(f"/api/spaces/{d['room']}/bind-code", json={"code": "MV23"}, headers=d["owner_h"])
    assert r.status_code == 200, r.text

    r = client.post(
        f"/api/spaces/{d['room']}/move-house", json={"house_id": d["office"]}, headers=d["owner_h"]
    )
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["items"] == 1
    assert body["spaces"] >= 1
    assert body["reset_short_codes"] >= 1, body
    hids = _hids()
    assert hids["items"][d["item"]] == d["office"]
    assert hids["spaces"][d["room"]] == d["office"]
    with SessionLocal() as db:
        assert db.get(models.Space, d["room"]).short_code is None
        tgt = db.get(models.Space, tgt_space)
        assert tgt is not None and tgt.house_id == d["office"] and tgt.short_code == "MV23"


def test_06_permission_403_both_sides():
    d = _setup("t06")
    # viewer 在源家庭无 editor 权限 → 403
    r = client.post(
        f"/api/spaces/{d['room']}/move-house", json={"house_id": d["office"]}, headers=d["viewer_h"]
    )
    assert r.status_code == 403, r.text
    # owner 到目标家庭有 owner 权限，但目标不存在 → 404 或 403；这里验证非成员
    h_out, _ = make_user("mv_t06_outsider")
    r = client.post(
        f"/api/spaces/{d['room']}/move-house", json={"house_id": d["office"]}, headers=h_out
    )
    assert r.status_code in (403, 404), r.text
