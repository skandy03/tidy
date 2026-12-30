# -*- coding: utf-8 -*-
"""v8 A 轻盘点：任务/分派快照/三态 upsert/权限矩阵/diff/我的分派。

命名 test_z8_ 排在 test_smoke 之后（B12），复用 collab_helpers。
"""
import json

from tests.collab_helpers import add_member, client, make_user, new_house, new_item, new_space


def _setup():
    owner_h, owner_id = make_user("inv_owner")
    editor_h, editor_id = make_user("inv_editor")
    viewer_h, viewer_id = make_user("inv_viewer")
    house_id = new_house(owner_h, "盘点家庭")
    add_member(house_id, editor_id, "editor", "二哥")
    add_member(house_id, viewer_id, "viewer", "小妹")
    space_id = new_space(owner_h, house_id, "客厅")
    i1 = new_item(owner_h, house_id, space_id, "遥控器", quantity=3)
    i2 = new_item(owner_h, house_id, space_id, "充电线", quantity=5)
    return {
        "owner_h": owner_h, "owner_id": owner_id,
        "editor_h": editor_h, "editor_id": editor_id,
        "viewer_h": viewer_h, "viewer_id": viewer_id,
        "house_id": house_id, "space_id": space_id, "items": [i1, i2],
    }


def _create(d, **kw):
    body = {
        "space_id": d["space_id"],
        "title": kw.get("title", "周末清点"),
        "assignee_user_ids": kw.get("assignees", [d["owner_id"]]),
    }
    if kw.get("due_date"):
        body["due_date"] = kw["due_date"]
    r = client.post(
        f"/api/houses/{d['house_id']}/inventory/sessions", json=body, headers=d["owner_h"]
    )
    return r


def test_create_session_snapshot_and_progress():
    d = _setup()
    r = _create(d, assignees=[d["owner_id"], d["editor_id"]], due_date="2026-12-31")
    assert r.status_code == 201, r.text
    sess = r.json()
    assert sess["status"] == "active" and sess["space_id"] == d["space_id"]

    # 列表含进度汇总
    lst = client.get(f"/api/houses/{d['house_id']}/inventory/sessions", headers=d["owner_h"]).json()
    assert any(s["id"] == sess["id"] for s in lst)
    item = next(s for s in lst if s["id"] == sess["id"])
    assert item["progress"]["total"] == 2 and item["progress"]["assignees"] == 2

    # 详情：分派快照冻结（expected_item_ids 含两个物品）
    mine = client.get(
        f"/api/houses/{d['house_id']}/inventory/assignments/mine", headers=d["owner_h"]
    ).json()
    asg = next(a for a in mine if a["session_id"] == sess["id"])
    assert set(json.loads(asg["expected_item_ids"])) == set(d["items"])
    assert asg["total_count"] == 2

    # 家庭动态：创建盘点落一条 inventory_create
    feed = client.get(f"/api/houses/{d['house_id']}/activity", headers=d["owner_h"]).json()
    row = next(x for x in feed if x["action"] == "inventory_create" and x["target_id"] == sess["id"])
    assert "清点" in row["summary"]


def test_check_upsert_and_done():
    d = _setup()
    r = _create(d, assignees=[d["owner_id"]])
    sess_id = r.json()["id"]
    asg = client.get(
        f"/api/houses/{d['house_id']}/inventory/assignments/mine", headers=d["owner_h"]
    ).json()[0]

    # 勾 present → found=1
    r1 = client.post(
        f"/api/houses/{d['house_id']}/inventory/assignments/{asg['id']}/check",
        json={"item_id": d["items"][0], "result": "present"}, headers=d["owner_h"],
    )
    assert r1.status_code == 200, r1.text
    det = client.get(
        f"/api/houses/{d['house_id']}/inventory/assignments/{asg['id']}", headers=d["owner_h"]
    ).json()
    assert det["assignment"]["found_count"] == 1

    # upsert 覆盖：改成 missing
    client.post(
        f"/api/houses/{d['house_id']}/inventory/assignments/{asg['id']}/check",
        json={"item_id": d["items"][0], "result": "missing"}, headers=d["owner_h"],
    )
    det = client.get(
        f"/api/houses/{d['house_id']}/inventory/assignments/{asg['id']}", headers=d["owner_h"]
    ).json()
    assert det["assignment"]["found_count"] == 0 and det["assignment"]["missing_count"] == 1
    assert det["items"][0]["result"] == "missing"

    # 勾完所有 → done
    client.post(
        f"/api/houses/{d['house_id']}/inventory/assignments/{asg['id']}/check",
        json={"item_id": d["items"][1], "result": "present"}, headers=d["owner_h"],
    )
    det = client.get(
        f"/api/houses/{d['house_id']}/inventory/assignments/{asg['id']}", headers=d["owner_h"]
    ).json()
    assert det["assignment"]["status"] == "done" and det["assignment"]["completed_at"]


def test_check_not_in_snapshot():
    d = _setup()
    r = _create(d, assignees=[d["owner_id"]])
    asg = client.get(
        f"/api/houses/{d['house_id']}/inventory/assignments/mine", headers=d["owner_h"]
    ).json()[0]
    # 快照外的物品（建任务后新增）
    other = new_item(d["owner_h"], d["house_id"], d["space_id"], "新增物")
    r = client.post(
        f"/api/houses/{d['house_id']}/inventory/assignments/{asg['id']}/check",
        json={"item_id": other, "result": "present"}, headers=d["owner_h"],
    )
    assert r.status_code == 400 and "不在本次任务" in r.json()["detail"]


def test_permissions_matrix():
    d = _setup()
    # viewer 建任务 403
    r = client.post(
        f"/api/houses/{d['house_id']}/inventory/sessions",
        json={"space_id": d["space_id"], "title": "x", "assignee_user_ids": [d["owner_id"]]},
        headers=d["viewer_h"],
    )
    assert r.status_code == 403
    # viewer 读列表 200
    assert client.get(
        f"/api/houses/{d['house_id']}/inventory/sessions", headers=d["viewer_h"]
    ).status_code == 200

    # 分派给 owner；editor 勾别人分派 → 403
    r = _create(d, assignees=[d["owner_id"]])
    asg = client.get(
        f"/api/houses/{d['house_id']}/inventory/assignments/mine", headers=d["owner_h"]
    ).json()[0]
    r = client.post(
        f"/api/houses/{d['house_id']}/inventory/assignments/{asg['id']}/check",
        json={"item_id": d["items"][0], "result": "present"}, headers=d["editor_h"],
    )
    assert r.status_code == 403 and "别人的盘点" in r.json()["detail"]
    # owner 代勾 → 200
    r = client.post(
        f"/api/houses/{d['house_id']}/inventory/assignments/{asg['id']}/check",
        json={"item_id": d["items"][0], "result": "present"}, headers=d["owner_h"],
    )
    assert r.status_code == 200, r.text

    # 跨家庭 404
    h2 = new_house(d["owner_h"], "别家")
    r = client.post(
        f"/api/houses/{h2}/inventory/sessions",
        json={"space_id": d["space_id"], "title": "x", "assignee_user_ids": [d["owner_id"]]},
        headers=d["owner_h"],
    )
    assert r.status_code == 404  # 空间不属于 h2


def test_close_then_check_blocked():
    d = _setup()
    r = _create(d, assignees=[d["owner_id"]])
    sess_id = r.json()["id"]
    asg = client.get(
        f"/api/houses/{d['house_id']}/inventory/assignments/mine", headers=d["owner_h"]
    ).json()[0]
    # 关闭（editor 亦可）
    # v1.13.13 第 8 项：未盘完关闭需显式 force=true（本用例只验证关闭后不可再勾）
    r = client.post(
        f"/api/houses/{d['house_id']}/inventory/sessions/{sess_id}/close?force=true",
        headers=d["editor_h"],
    )
    assert r.status_code == 200 and r.json()["status"] == "closed"
    # 家庭动态：关闭盘点落一条 inventory_close
    feed = client.get(f"/api/houses/{d['house_id']}/activity", headers=d["owner_h"]).json()
    assert any(x["action"] == "inventory_close" and x["target_id"] == sess_id for x in feed)
    r = client.post(
        f"/api/houses/{d['house_id']}/inventory/assignments/{asg['id']}/check",
        json={"item_id": d["items"][0], "result": "present"}, headers=d["owner_h"],
    )
    assert r.status_code == 400 and "已关闭" in r.json()["detail"]


def test_assignments_mine_and_scan_locator():
    """mine 端点返回我的分派；扫空间码定位逻辑（C3）靠客户端筛选，服务端提供 space_id。"""
    d = _setup()
    _create(d, assignees=[d["editor_id"], d["owner_id"]])
    mine = client.get(
        f"/api/houses/{d['house_id']}/inventory/assignments/mine", headers=d["editor_h"]
    ).json()
    assert len(mine) == 1 and mine[0]["space_id"] == d["space_id"]
    # owner 有 1 个自己的分派
    mine_owner = client.get(
        f"/api/houses/{d['house_id']}/inventory/assignments/mine", headers=d["owner_h"]
    ).json()
    assert len(mine_owner) == 1


def test_diff_first_and_previous():
    d = _setup()
    r = _create(d, assignees=[d["owner_id"]])
    sess_id = r.json()["id"]
    asg = client.get(
        f"/api/houses/{d['house_id']}/inventory/assignments/mine", headers=d["owner_h"]
    ).json()[0]
    client.post(
        f"/api/houses/{d['house_id']}/inventory/assignments/{asg['id']}/check",
        json={"item_id": d["items"][0], "result": "missing"}, headers=d["owner_h"],
    )
    # 首次 diff：first_inventory=True
    diff = client.get(
        f"/api/houses/{d['house_id']}/inventory/sessions/{sess_id}/diff", headers=d["owner_h"]
    ).json()
    assert diff["first_inventory"] is True and diff["summary"]["total"] == 2
    assert diff["summary"]["missing"] == 1

    # 关闭后开同空间新任务 → previous_session + last_seen
    client.post(
        f"/api/houses/{d['house_id']}/inventory/sessions/{sess_id}/close?force=true",
        headers=d["owner_h"],
    )
    r2 = _create(d, assignees=[d["owner_id"]], title="第二轮")
    sess2 = r2.json()["id"]
    diff2 = client.get(
        f"/api/houses/{d['house_id']}/inventory/sessions/{sess2}/diff", headers=d["owner_h"]
    ).json()
    assert diff2["first_inventory"] is False
    assert diff2["previous_session"]["id"] == sess_id
    row = next(x for x in diff2["rows"] if x["item_id"] == d["items"][0])
    assert row["last_seen"]["result"] == "missing"


def test_on_loan_flag_in_snapshot():
    """v7 C9：借出中的物品在快照清单标记 on_loan + 借用人（不计 found）。"""
    d = _setup()
    borrower_h, borrower_id = make_user("inv_borrower")
    add_member(d["house_id"], borrower_id, "editor", "三妹")
    # 借出 item0（2 件）
    r = client.post(
        f"/api/houses/{d['house_id']}/loans",
        json={"item_id": d["items"][0], "borrower_user_id": borrower_id, "quantity": 2},
        headers=d["owner_h"],
    )
    assert r.status_code == 201, r.text
    r = _create(d, assignees=[d["owner_id"]])
    asg = client.get(
        f"/api/houses/{d['house_id']}/inventory/assignments/mine", headers=d["owner_h"]
    ).json()[0]
    det = client.get(
        f"/api/houses/{d['house_id']}/inventory/assignments/{asg['id']}", headers=d["owner_h"]
    ).json()
    row = next(x for x in det["items"] if x["item_id"] == d["items"][0])
    assert row["on_loan"] is True and row["borrower_name"] == "三妹"
    other = next(x for x in det["items"] if x["item_id"] == d["items"][1])
    assert other["on_loan"] is False
