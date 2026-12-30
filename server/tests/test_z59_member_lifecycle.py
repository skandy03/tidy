# -*- coding: utf-8 -*-
"""v1.13.11 第 8 项（G3：T427/T428/T430/T441）：成员生命周期与审计（z59）。

覆盖：
- 成员名下有未归还借单时：屋主移除 → 409；成员自助退出 → 409；
- 归还后移除/退出放行（204）；
- 移除/退出/改角色三种家庭动态事件落库（action + 中文摘要 + meta 前后快照）；
- 外部借用人（borrower_user_id 为空）不阻塞成员移除。
"""
import json
import uuid

from tests.collab_helpers import add_member, client, make_user, new_house, new_item, new_space

def _setup():
    """owner 家庭 + editor 成员 + 一个物品。

    每个用例独立后缀：移除/退出会 bump token_version，跨用例共用同一账号会让
    后续用例的固定 version=0 token 直接 401。
    """
    s = uuid.uuid4().hex[:8]
    owner_h, owner_id = make_user(f"z59_owner_{s}")
    house_id = new_house(owner_h, f"成员家_{s}")
    space_id = new_space(owner_h, house_id, "工具间")
    item_id = new_item(owner_h, house_id, space_id, f"电钻_{s}", quantity=5)
    member_h, member_id = make_user(f"z59_member_{s}")
    member_name = f"成员甲_{s}"
    add_member(house_id, member_id, "editor", display_name=member_name)
    return {
        "owner_h": owner_h,
        "owner_id": owner_id,
        "house_id": house_id,
        "item_id": item_id,
        "member_h": member_h,
        "member_id": member_id,
        "member_name": member_name,
    }


def _create_loan(h: dict, item_id: str, borrower_user_id: str | None = None,
                 borrower_name: str | None = None, quantity: int = 1) -> dict:
    body = {"item_id": item_id, "quantity": quantity}
    if borrower_user_id:
        body["borrower_user_id"] = borrower_user_id
    if borrower_name:
        body["borrower_name"] = borrower_name
    r = client.post(f"/api/houses/{h['house_id']}/loans", json=body, headers=h["owner_h"])
    assert r.status_code == 201, r.text
    return r.json()


def _return_all(h: dict, loan: dict) -> None:
    det = client.get(
        f"/api/houses/{h['house_id']}/loans/{loan['id']}", headers=h["owner_h"]
    ).json()
    for line in det["lines"]:
        if line["status"] != "active":
            continue
        remaining = line["quantity"] - line.get("returned_quantity", 0)
        if remaining <= 0:
            continue
        r = client.post(
            f"/api/houses/{h['house_id']}/loans/{loan['id']}/return",
            json={"line_id": line["id"], "quantity": remaining, "result": "returned"},
            headers=h["owner_h"],
        )
        assert r.status_code == 200, r.text


def _activities(h: dict) -> list[dict]:
    r = client.get(f"/api/houses/{h['house_id']}/activity", headers=h["owner_h"])
    assert r.status_code == 200, r.text
    return r.json()


def test_01_remove_blocked_by_active_loan():
    """成员名下有未归还借单 → 移除 409；归还后 → 204 并落 member_remove 动态。"""
    h = _setup()
    loan = _create_loan(h, h["item_id"], borrower_user_id=h["member_id"])

    r = client.delete(
        f"/api/houses/{h['house_id']}/members/{h['member_id']}", headers=h["owner_h"]
    )
    assert r.status_code == 409, r.text
    assert "未归还借单" in r.json()["detail"], r.text
    # 成员仍在家庭里
    members = client.get(f"/api/houses/{h['house_id']}/members", headers=h["owner_h"]).json()
    assert any(m["user_id"] == h["member_id"] for m in members)

    _return_all(h, loan)
    r = client.delete(
        f"/api/houses/{h['house_id']}/members/{h['member_id']}", headers=h["owner_h"]
    )
    assert r.status_code == 204, r.text

    acts = [a for a in _activities(h) if a["action"] == "member_remove"]
    assert len(acts) == 1, acts
    assert h["member_name"] in acts[0]["summary"], acts[0]
    meta = json.loads(acts[0]["meta"])
    assert meta["removed_user_id"] == h["member_id"], meta


def test_02_leave_blocked_by_active_loan():
    """成员自助退出：有未归还借单 409；归还后 204 并落 member_leave 动态。"""
    h = _setup()
    loan = _create_loan(h, h["item_id"], borrower_user_id=h["member_id"])

    r = client.post(f"/api/houses/{h['house_id']}/leave", headers=h["member_h"])
    assert r.status_code == 409, r.text
    assert "未归还借单" in r.json()["detail"], r.text

    _return_all(h, loan)
    r = client.post(f"/api/houses/{h['house_id']}/leave", headers=h["member_h"])
    assert r.status_code == 204, r.text

    acts = [a for a in _activities(h) if a["action"] == "member_leave"]
    assert len(acts) == 1, acts
    assert h["member_name"] in acts[0]["summary"], acts[0]


def test_03_role_change_activity_with_snapshot():
    """改角色落 member_role_change 动态，meta 带前后角色快照。"""
    h = _setup()
    r = client.patch(
        f"/api/houses/{h['house_id']}/members/{h['member_id']}",
        json={"role": "viewer"},
        headers=h["owner_h"],
    )
    assert r.status_code == 200, r.text
    assert r.json()["role"] == "viewer"

    acts = [a for a in _activities(h) if a["action"] == "member_role_change"]
    assert len(acts) == 1, acts
    assert "可编辑" in acts[0]["summary"] and "只读" in acts[0]["summary"], acts[0]
    meta = json.loads(acts[0]["meta"])
    assert meta["before"]["role"] == "editor", meta
    assert meta["after"]["role"] == "viewer", meta

    # 只改显示名（不改角色）不写角色事件
    r = client.patch(
        f"/api/houses/{h['house_id']}/members/{h['member_id']}",
        json={"display_name": "新名字"},
        headers=h["owner_h"],
    )
    assert r.status_code == 200, r.text
    acts = [a for a in _activities(h) if a["action"] == "member_role_change"]
    assert len(acts) == 1, acts


def test_04_external_borrower_does_not_block():
    """外部借用人（只有名字快照）不阻塞成员移除。"""
    h = _setup()
    _create_loan(h, h["item_id"], borrower_name="邻居老王")
    r = client.delete(
        f"/api/houses/{h['house_id']}/members/{h['member_id']}", headers=h["owner_h"]
    )
    assert r.status_code == 204, r.text
