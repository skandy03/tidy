# -*- coding: utf-8 -*-
"""v1.13.12 第 5 项（F1）：物品/空间/家庭级 404 文案收口。

统一后同一端点内「资源不存在」与「跨家庭/无权访问」同码同文案
（`deps.RESOURCE_NOT_FOUND_DETAIL`），不再构成存在性预言机；
角色不足仍是 403「没有编辑权限」，与 404 语义分开。
"""
import uuid

from app.deps import RESOURCE_NOT_FOUND_DETAIL
from tests.collab_helpers import (
    add_member,
    client,
    make_user,
    new_house,
    new_item,
    new_space,
)


def _tag(prefix: str) -> str:
    return f"z66-{prefix}-{uuid.uuid4().hex[:8]}"


def _nope() -> str:
    return uuid.uuid4().hex


def _setup(tag: str):
    owner_h, owner_id = make_user(_tag(tag + "-o"))
    stranger_h, stranger_id = make_user(_tag(tag + "-s"))
    house = new_house(owner_h, _tag("H"))
    room = new_space(owner_h, house, _tag("r"))
    item = new_item(owner_h, house, room, _tag("i"), quantity=5)
    return owner_h, owner_id, stranger_h, stranger_id, house, room, item


def test_01_item_404_text_identical_across_scenarios():
    owner_h, _oid, stranger_h, _sid, house, room, item = _setup("item")
    item_body = {"house_id": house, "space_id": room, "name": _tag("put")}

    # 跨家庭（存在）vs 不存在：同码同文案
    cases = [
        client.get(f"/api/items/{item}", headers=stranger_h),
        client.get(f"/api/items/{_nope()}", headers=stranger_h),
        client.put(f"/api/items/{item}", json=item_body, headers=stranger_h),
        client.put(f"/api/items/{_nope()}", json=item_body, headers=stranger_h),
        client.post(f"/api/items/{item}/quantity", json={"delta": 1}, headers=stranger_h),
        client.post(f"/api/items/{_nope()}/quantity", json={"delta": 1}, headers=stranger_h),
        client.post(f"/api/items/{item}/move", json={"space_id": room}, headers=stranger_h),
        client.delete(f"/api/items/{item}", headers=stranger_h),
    ]
    for r in cases:
        assert r.status_code == 404, r.text
        assert r.json()["detail"] == RESOURCE_NOT_FOUND_DETAIL, r.json()


def test_02_space_404_text_identical_across_scenarios():
    owner_h, _oid, stranger_h, _sid, house, room, _item = _setup("space")
    other_house = new_house(stranger_h, _tag("HB"))
    space_body = {"house_id": house, "name": _tag("put"), "type": "room"}

    cases = [
        client.put(f"/api/spaces/{room}", json=space_body, headers=stranger_h),
        client.put(f"/api/spaces/{_nope()}", json=space_body, headers=stranger_h),
        client.delete(f"/api/spaces/{room}", headers=stranger_h),
        # 建空间：他人家庭 / 不存在的家庭
        client.post("/api/spaces", json=space_body, headers=stranger_h),
        client.post(
            "/api/spaces",
            json={"house_id": _nope(), "name": _tag("s"), "type": "room"},
            headers=stranger_h,
        ),
    ]
    for r in cases:
        assert r.status_code == 404, r.text
        assert r.json()["detail"] == RESOURCE_NOT_FOUND_DETAIL, r.json()

    # move-house：源空间跨家庭 / 目标家庭非成员 / 目标家庭不存在 —— 三者同文案
    move_cases = [
        client.post(
            f"/api/spaces/{room}/move-house", json={"house_id": other_house}, headers=stranger_h
        ),
        client.post(
            f"/api/spaces/{_nope()}/move-house", json={"house_id": other_house}, headers=stranger_h
        ),
        client.post(
            f"/api/spaces/{room}/move-house", json={"house_id": other_house}, headers=owner_h
        ),
        client.post(
            f"/api/spaces/{room}/move-house", json={"house_id": _nope()}, headers=owner_h
        ),
    ]
    for r in move_cases:
        assert r.status_code == 404, r.text
        assert r.json()["detail"] == RESOURCE_NOT_FOUND_DETAIL, r.json()


def test_03_house_404_text_identical():
    owner_h, _oid, stranger_h, _sid, house, _room, _item = _setup("house")
    house_body = {"name": _tag("rename")}
    cases = [
        client.get(f"/api/houses/{house}", headers=stranger_h),
        client.get(f"/api/houses/{_nope()}", headers=stranger_h),
        client.put(f"/api/houses/{house}", json=house_body, headers=stranger_h),
        client.put(f"/api/houses/{_nope()}", json=house_body, headers=stranger_h),
        client.delete(f"/api/houses/{house}", headers=stranger_h),
        client.delete(f"/api/houses/{_nope()}", headers=stranger_h),
    ]
    for r in cases:
        assert r.status_code == 404, r.text
        assert r.json()["detail"] == RESOURCE_NOT_FOUND_DETAIL, r.json()


def test_04_other_routers_item_space_404():
    owner_h, _oid, stranger_h, _sid, house, room, item = _setup("other")
    other_house = new_house(owner_h, _tag("H2"))
    other_room = new_space(owner_h, other_house, _tag("r2"))
    other_item = new_item(owner_h, other_house, other_room, _tag("i2"))

    cases = [
        # 绑码 / 箱号：空间、物品
        client.post(f"/api/spaces/{room}/bind-code", headers=stranger_h),
        client.post(f"/api/spaces/{_nope()}/bind-code", headers=stranger_h),
        client.post(f"/api/spaces/{room}/box-no", headers=stranger_h),
        client.post(f"/api/items/{item}/bind-code", headers=stranger_h),
        client.post(f"/api/items/{_nope()}/bind-code", headers=stranger_h),
        # 附件列表
        client.get(f"/api/items/{item}/documents", headers=stranger_h),
        client.get(f"/api/items/{_nope()}/documents", headers=stranger_h),
        # 借单：他人物品 / 不存在的物品（本家庭建单）
        client.post(
            f"/api/houses/{house}/loans",
            json={"item_id": other_item, "borrower_name": _tag("b"), "quantity": 1},
            headers=owner_h,
        ),
        client.post(
            f"/api/houses/{house}/loans",
            json={"item_id": _nope(), "borrower_name": _tag("b"), "quantity": 1},
            headers=owner_h,
        ),
    ]
    for r in cases:
        assert r.status_code == 404, r.text
        assert r.json()["detail"] == RESOURCE_NOT_FOUND_DETAIL, r.json()


def test_05_normal_paths_still_ok_and_role_gate_stays_403():
    owner_h, owner_id, stranger_h, stranger_id, house, room, item = _setup("ok")
    add_member(house, stranger_id, "viewer")

    # 读路径：屋主与只读成员都 200
    assert client.get(f"/api/items/{item}", headers=owner_h).status_code == 200
    assert client.get(f"/api/items/{item}", headers=stranger_h).status_code == 200
    assert client.get(f"/api/houses/{house}", headers=stranger_h).status_code == 200

    # 写路径：只读成员 403（角色不足，不是 404）
    r = client.post(f"/api/items/{item}/quantity", json={"delta": 1}, headers=stranger_h)
    assert r.status_code == 403, r.text
    assert r.json()["detail"] == "没有编辑权限"
    r = client.put(
        f"/api/items/{item}",
        json={"house_id": house, "space_id": room, "name": _tag("put")},
        headers=stranger_h,
    )
    assert r.status_code == 403, r.text
    r = client.put(
        f"/api/spaces/{room}",
        json={"house_id": house, "name": _tag("sp"), "type": "room"},
        headers=stranger_h,
    )
    assert r.status_code == 403, r.text

    # 正常写路径：屋主改物品 / 改空间 / 整棵子树跨家庭转移 200
    r = client.post(f"/api/items/{item}/quantity", json={"delta": 1}, headers=owner_h)
    assert r.status_code == 200, r.text
    assert r.json()["quantity"] == 6
    r = client.put(
        f"/api/spaces/{room}",
        json={"house_id": house, "name": _tag("sp"), "type": "room"},
        headers=owner_h,
    )
    assert r.status_code == 200, r.text
    target_house = new_house(owner_h, _tag("HT"))
    r = client.post(
        f"/api/spaces/{room}/move-house", json={"house_id": target_house}, headers=owner_h
    )
    assert r.status_code == 200, r.text
    assert r.json()["spaces"] >= 1
