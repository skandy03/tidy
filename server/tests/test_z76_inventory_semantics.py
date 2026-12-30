# -*- coding: utf-8 -*-
"""v1.13.13 第 8 项（F3 / 3-D.5 / G3 T441 剩余）：盘点快照与分派口径。

覆盖：
1. 快照按空间子树收集：当前空间 + 子空间 + 孙空间物品都进快照，兄弟空间不收；
2. completed_at 只在「非 done → done」首次转档时写一次，重勾/改判不改；
3. 未盘完关闭 → 409「仍有未完成的盘点分派」；force=true 强关成功并写动态（meta.force）；
4. viewer 不可被分派 → 400「只读成员不可承接盘点分派」；
5. 分派详情与差异行带 checked_by / checked_by_name（显示名口径同 activity._display_name）。
"""
import json
from datetime import timedelta

from app import models
from app.database import SessionLocal
from app.timeutil import utc_now_naive
from tests.collab_helpers import add_member, client, make_user, new_house, new_item, new_space


def _sub_space(h, house, name, parent):
    r = client.post(
        "/api/spaces",
        json={"house_id": house, "name": name, "type": "container", "parent_id": parent},
        headers=h,
    )
    assert r.status_code in (200, 201), r.text
    return r.json()["id"]


def _setup(tag):
    owner_h, owner_id = make_user(f"z76_{tag}_owner")
    ed_h, ed_id = make_user(f"z76_{tag}_ed")
    vw_h, vw_id = make_user(f"z76_{tag}_vw")
    house = new_house(owner_h, f"盘点语义_{tag}")
    add_member(house, ed_id, "editor", "编辑甲")
    add_member(house, vw_id, "viewer", "只读乙")
    room = new_space(owner_h, house, "主卧")
    child = _sub_space(owner_h, house, "衣柜", room)
    grand = _sub_space(owner_h, house, "抽屉", child)
    other = new_space(owner_h, house, "厨房")
    i1 = new_item(owner_h, house, room, "被子", quantity=2)
    i2 = new_item(owner_h, house, child, "衣架", quantity=8)
    i3 = new_item(owner_h, house, grand, "袜子", quantity=6)
    i_other = new_item(owner_h, house, other, "锅", quantity=1)
    return {
        "owner_h": owner_h, "owner_id": owner_id,
        "ed_h": ed_h, "ed_id": ed_id,
        "vw_h": vw_h, "vw_id": vw_id,
        "house": house, "room": room, "child": child, "grand": grand, "other": other,
        "items": [i1, i2, i3], "other_item": i_other,
    }


def _create(d, assignees, title="盘点"):
    return client.post(
        f"/api/houses/{d['house']}/inventory/sessions",
        json={"space_id": d["room"], "title": title, "assignee_user_ids": assignees},
        headers=d["owner_h"],
    )


def _mine(d, h):
    return client.get(
        f"/api/houses/{d['house']}/inventory/assignments/mine", headers=h
    ).json()


def _asg_of(d, session_id, h=None):
    return next(a for a in _mine(d, h or d["owner_h"]) if a["session_id"] == session_id)


def _check(d, h, asg_id, item_id, result="present"):
    return client.post(
        f"/api/houses/{d['house']}/inventory/assignments/{asg_id}/check",
        json={"item_id": item_id, "result": result},
        headers=h,
    )


def _close(d, session_id, h=None, force=False):
    q = "?force=true" if force else ""
    return client.post(
        f"/api/houses/{d['house']}/inventory/sessions/{session_id}/close{q}",
        headers=h or d["owner_h"],
    )


def test_01_snapshot_collects_whole_subtree():
    """快照 = 当前空间 + 全部子空间（含多层孙空间）；兄弟空间不收。"""
    d = _setup("sub")
    r = _create(d, [d["owner_id"]])
    assert r.status_code == 201, r.text
    asg = _asg_of(d, r.json()["id"])
    ids = json.loads(asg["expected_item_ids"])
    assert set(ids) == set(d["items"]), ids
    assert d["other_item"] not in ids
    assert asg["total_count"] == 3


def test_02_completed_at_written_once():
    """完成时间只在首次盘完时写一次：之后重勾/改判不刷新 completed_at。"""
    d = _setup("done")
    sess_id = _create(d, [d["owner_id"]]).json()["id"]
    asg = _asg_of(d, sess_id)
    for iid in d["items"]:
        assert _check(d, d["owner_h"], asg["id"], iid).status_code == 200

    detail = client.get(
        f"/api/houses/{d['house']}/inventory/assignments/{asg['id']}",
        headers=d["owner_h"],
    ).json()["assignment"]
    assert detail["status"] == "done"
    assert detail["completed_at"] is not None

    # 把完成时间改成已知的过去时刻，再重勾一件（改判 missing）
    fixed = utc_now_naive() - timedelta(days=3)
    with SessionLocal() as db:
        row = db.get(models.InventoryAssignment, asg["id"])
        row.completed_at = fixed
        db.commit()
    r = _check(d, d["owner_h"], asg["id"], d["items"][0], "missing")
    assert r.status_code == 200, r.text

    after = client.get(
        f"/api/houses/{d['house']}/inventory/assignments/{asg['id']}",
        headers=d["owner_h"],
    ).json()["assignment"]
    assert after["status"] == "done"
    with SessionLocal() as db:
        row = db.get(models.InventoryAssignment, asg["id"])
        assert abs((row.completed_at - fixed).total_seconds()) < 1, row.completed_at
    assert after["missing_count"] == 1


def test_03_close_pending_409_then_force_with_activity():
    """未盘完关闭 → 409；force=true 才能关，并写一条带 force 标记的动态。"""
    d = _setup("close")
    sess_id = _create(d, [d["owner_id"]]).json()["id"]
    asg = _asg_of(d, sess_id)
    assert _check(d, d["owner_h"], asg["id"], d["items"][0]).status_code == 200

    r = _close(d, sess_id)
    assert r.status_code == 409, r.text
    assert "未完成的盘点分派" in r.json()["detail"], r.json()
    sess = client.get(
        f"/api/houses/{d['house']}/inventory/sessions/{sess_id}", headers=d["owner_h"]
    ).json()
    assert sess["status"] == "active"  # 409 不改变状态

    # viewer 无权强关
    assert _close(d, sess_id, h=d["vw_h"], force=True).status_code == 403

    r = _close(d, sess_id, h=d["ed_h"], force=True)
    assert r.status_code == 200, r.text
    assert r.json()["status"] == "closed"

    feed = client.get(f"/api/houses/{d['house']}/activity", headers=d["owner_h"]).json()
    row = next(x for x in feed if x["action"] == "inventory_close" and x["target_id"] == sess_id)
    assert "强制关闭" in row["summary"], row["summary"]
    meta = row["meta"] if isinstance(row["meta"], dict) else json.loads(row["meta"] or "{}")
    assert meta.get("force") is True
    assert meta.get("pending_assignments") == 1


def test_04_viewer_cannot_be_assignee():
    d = _setup("viewer")
    r = _create(d, [d["vw_id"]])
    assert r.status_code == 400, r.text
    assert "只读成员不可承接盘点分派" in r.json()["detail"], r.json()
    r2 = _create(d, [d["owner_id"], d["vw_id"]])
    assert r2.status_code == 400, r2.text
    assert _create(d, [d["ed_id"]]).status_code == 201


def test_05_detail_and_diff_show_checked_by_name():
    """详情与差异行都带核验人显示名（家庭内 display_name 优先）。"""
    d = _setup("actor")
    sess_id = _create(d, [d["owner_id"], d["ed_id"]]).json()["id"]
    asg_ed = _asg_of(d, sess_id, d["ed_h"])
    assert _check(d, d["ed_h"], asg_ed["id"], d["items"][0], "present").status_code == 200

    det = client.get(
        f"/api/houses/{d['house']}/inventory/assignments/{asg_ed['id']}",
        headers=d["owner_h"],
    ).json()
    row = next(x for x in det["items"] if x["item_id"] == d["items"][0])
    assert row["checked_by"] == d["ed_id"]
    assert row["checked_by_name"] == "编辑甲"

    diff = client.get(
        f"/api/houses/{d['house']}/inventory/sessions/{sess_id}/diff",
        headers=d["owner_h"],
    ).json()
    drow = next(x for x in diff["rows"] if x["item_id"] == d["items"][0])
    assert drow["checked_by"] == d["ed_id"]
    assert drow["checked_by_name"] == "编辑甲"
    # 未检查的行：核验人为空
    un = next(x for x in diff["rows"] if x["item_id"] == d["items"][1])
    assert un["checked_by"] is None and un["checked_by_name"] is None
