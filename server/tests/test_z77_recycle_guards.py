# -*- coding: utf-8 -*-
"""v1.13.13 第 9 项（F6 剩余）：回收站物品只读与悬空原位置修复。

口径（A2 定稿）：
- trash（数量清零自动移入）/ recycle（用户主动删除移入）里的物品视为归档只读：
  禁止新绑短码（409）、禁止上传附件（409）；借出闸沿用 v1.13.10 第 5 项（三种特殊空间全挡）。
- pending（待整理）不是归档态：仍可绑码、可传附件。
- 删空间把物品移入回收站时，原位置若落在待删子树则置 NULL（不再悬空），恢复改为手动选位置。
- trash / recycle 的进入语义不变。
"""
from tests.collab_helpers import client, make_user, new_house, new_item, new_space

PDF = b"%PDF-1.4\n" + b"PDF-BODY" * 3


def _spaces(h, house):
    rows = client.get(f"/api/spaces?house_id={house}", headers=h).json()
    return {s["type"]: s["id"] for s in rows if s["type"] in ("pending", "trash", "recycle")}


def _setup(tag):
    owner_h, owner_id = make_user(f"z77_{tag}_owner")
    house = new_house(owner_h, f"回收站闸_{tag}")
    room = new_space(owner_h, house, "客厅")
    return {"h": owner_h, "uid": owner_id, "house": house, "room": room, "sp": _spaces(owner_h, house)}


def _move(h, item_id, space_id):
    return client.post(f"/api/items/{item_id}/move", json={"space_id": space_id}, headers=h)


def _bind(h, item_id, code=None):
    body = {"code": code} if code else None
    return client.post(f"/api/items/{item_id}/bind-code", json=body, headers=h)


def _upload(h, item_id):
    files = {"file": ("a.pdf", PDF, "application/octet-stream")}
    return client.post(f"/api/items/{item_id}/documents", files=files, headers=h)


def test_01_borrow_gate_regression_all_special_spaces():
    """已落地的借出闸回归：三种特殊空间（含 pending）都 409，普通空间 201。"""
    d = _setup("loan")
    for key in ("pending", "trash", "recycle"):
        item = new_item(d["h"], d["house"], d["sp"][key], f"借出_{key}", quantity=2)
        r = client.post(
            f"/api/houses/{d['house']}/loans",
            json={"item_id": item, "quantity": 1, "borrower_name": "邻居"},
            headers=d["h"],
        )
        assert r.status_code == 409, (key, r.text)
        assert "特殊空间" in r.json()["detail"], r.json()
    ok = new_item(d["h"], d["house"], d["room"], "可借", quantity=2)
    r = client.post(
        f"/api/houses/{d['house']}/loans",
        json={"item_id": ok, "quantity": 1, "borrower_name": "邻居"},
        headers=d["h"],
    )
    assert r.status_code == 201, r.text


def test_02_bind_code_blocked_in_trash_recycle_allowed_in_pending():
    d = _setup("bind")
    item = new_item(d["h"], d["house"], d["room"], "词典", quantity=1)

    for key in ("recycle", "trash"):
        assert _move(d["h"], item, d["sp"][key]).status_code == 200
        r = _bind(d["h"], item)
        assert r.status_code == 409, (key, r.text)
        assert "无法绑定短码" in r.json()["detail"], r.json()
        # 已绑过码的物品在归档态下也不会被重新发码
        assert client.get(f"/api/items/{item}", headers=d["h"]).json()["short_code"] is None

    # pending 待整理仍可绑码
    assert _move(d["h"], item, d["sp"]["pending"]).status_code == 200
    r = _bind(d["h"], item)
    assert r.status_code == 200, r.text
    assert r.json()["code"]

    # 恢复出特殊空间后闸门解除（换一个码重绑）
    assert _move(d["h"], item, d["room"]).status_code == 200
    r2 = _bind(d["h"], item, "ABCD")
    assert r2.status_code == 200, r2.text
    assert r2.json()["code"] == "ABCD"


def test_03_upload_blocked_in_trash_recycle_allowed_in_pending():
    d = _setup("doc")
    item = new_item(d["h"], d["house"], d["room"], "相机", quantity=1)
    for key in ("recycle", "trash"):
        assert _move(d["h"], item, d["sp"][key]).status_code == 200
        r = _upload(d["h"], item)
        assert r.status_code == 409, (key, r.text)
        assert "无法上传附件" in r.json()["detail"], r.json()
        assert client.get(f"/api/items/{item}/documents", headers=d["h"]).json() == []

    assert _move(d["h"], item, d["sp"]["pending"]).status_code == 200
    r = _upload(d["h"], item)
    assert r.status_code == 201, r.text

    assert _move(d["h"], item, d["room"]).status_code == 200
    assert _upload(d["h"], item).status_code == 201


def test_04_delete_space_no_dangling_original_space():
    """删父空间：子空间物品进回收站且原位置置 NULL；恢复手动选位置不再 404。"""
    d = _setup("del")
    room = new_space(d["h"], d["house"], "书房")
    shelf = client.post(
        "/api/spaces",
        json={"house_id": d["house"], "name": "书架", "type": "container", "parent_id": room},
        headers=d["h"],
    ).json()["id"]
    item = new_item(d["h"], d["house"], shelf, "词典", quantity=1)

    r = client.delete(f"/api/spaces/{room}", headers=d["h"])
    assert r.status_code == 204, r.text
    row = client.get(f"/api/items/{item}", headers=d["h"]).json()
    assert row["space_id"] == d["sp"]["recycle"]
    assert row["original_space_id"] is None, row  # 不再悬空指向已删的 shelf

    # 恢复：手动选位置（待整理/任意普通空间）均 200，不 404
    assert _move(d["h"], item, d["sp"]["pending"]).status_code == 200
    assert _move(d["h"], item, d["room"]).status_code == 200
    assert client.get(f"/api/items/{item}", headers=d["h"]).json()["space_id"] == d["room"]


def test_05_trash_and_recycle_entry_semantics_unchanged():
    """清零 → 垃圾桶；主动删除 → 回收站；两者互不串。"""
    d = _setup("sem")
    a = new_item(d["h"], d["house"], d["room"], "消耗品", quantity=1)
    r = client.post(f"/api/items/{a}/quantity", json={"delta": -1, "source": "manual"}, headers=d["h"])
    assert r.status_code == 200, r.text
    assert r.json()["space_id"] == d["sp"]["trash"]

    b = new_item(d["h"], d["house"], d["room"], "闲置", quantity=1)
    assert client.delete(f"/api/items/{b}", headers=d["h"]).status_code == 204
    row_b = client.get(f"/api/items/{b}", headers=d["h"]).json()
    assert row_b["space_id"] == d["sp"]["recycle"]
    assert row_b["original_space_id"] == d["room"]
