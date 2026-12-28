# -*- coding: utf-8 -*-
"""v1.13.12 第 6 项（§四-C.8）：只读成员不得经「使用+1」链路写物品。

「使用+1」在客户端写的是物品属性（PUT /items/{id}/attributes），
库存增减走 POST /items/{id}/quantity；两者服务端都是 editor+ 闸，
viewer 一律 403「没有编辑权限」。
"""
import uuid

from tests.collab_helpers import add_member, client, make_user, new_house, new_item, new_space


def _tag(prefix: str) -> str:
    return f"z67-{prefix}-{uuid.uuid4().hex[:8]}"


def _setup(tag: str):
    owner_h, owner_id = make_user(_tag(tag + "-o"))
    viewer_h, viewer_id = make_user(_tag(tag + "-v"))
    house = new_house(owner_h, _tag("H"))
    room = new_space(owner_h, house, _tag("r"))
    item = new_item(owner_h, house, room, _tag("i"), quantity=3)
    add_member(house, viewer_id, "viewer")
    return owner_h, viewer_h, house, room, item


def test_01_viewer_cannot_change_quantity_or_attributes():
    owner_h, viewer_h, house, room, item = _setup("viewer")

    # 使用+1（属性写）
    r = client.put(
        f"/api/items/{item}/attributes",
        json={"attributes": [{"attribute_id": "usage", "value": "1"}]},
        headers=viewer_h,
    )
    assert r.status_code == 403, r.text
    assert r.json()["detail"] == "没有编辑权限"

    # 库存增减
    r = client.post(f"/api/items/{item}/quantity", json={"delta": 1}, headers=viewer_h)
    assert r.status_code == 403, r.text
    assert r.json()["detail"] == "没有编辑权限"

    # 只读成员仍可读
    assert client.get(f"/api/items/{item}", headers=viewer_h).status_code == 200

    # editor 可写（对照）
    editor_h, editor_id = make_user(_tag("editor"))
    add_member(house, editor_id, "editor")
    r = client.post(f"/api/items/{item}/quantity", json={"delta": 1}, headers=editor_h)
    assert r.status_code == 200, r.text
    assert r.json()["quantity"] == 4
