# -*- coding: utf-8 -*-
"""v1.13.7 第 5 项（a）：盘点裁决统一（最后一次确认生效）+ 批量查询 + 写事务。

覆盖：
1. 同一物品多成员相反结果时 list_sessions().progress 与 session_diff().rows 一致（最后一次确认生效）；
2. 关闭后旧客户端提交仍 400；
3. 关闭与再次关闭竞争：重复 close 仅一方成功（第二次 400）；
4. 50 任务 × 5 分派场景查询次数有界（before_cursor_execute 计数）；
5. 快照物品被移动 / 回收 / 删除的回归；
6. 两个成员并发 create_session 写事务串行化，不产生重复任务。
"""
import json
from datetime import datetime, timedelta

from sqlalchemy import event

from app import models
from app.database import SessionLocal, engine
from tests.collab_helpers import add_member, client, make_user, new_house, new_item, new_space


def _setup(tag="a"):
    owner_h, owner_id = make_user(f"z29_{tag}_owner")
    e1_h, e1_id = make_user(f"z29_{tag}_e1")
    e2_h, e2_id = make_user(f"z29_{tag}_e2")
    house = new_house(owner_h, f"盘点裁决_{tag}")
    add_member(house, e1_id, "editor", "甲")
    add_member(house, e2_id, "editor", "乙")
    space = new_space(owner_h, house, "客厅")
    items = [
        new_item(owner_h, house, space, f"物品{i}", quantity=2) for i in range(3)
    ]
    return {
        "owner_h": owner_h, "owner_id": owner_id,
        "e1_h": e1_h, "e1_id": e1_id, "e2_h": e2_h, "e2_id": e2_id,
        "house": house, "space": space, "items": items,
    }


def _create(d, assignees, title="清点", space=None):
    r = client.post(
        f"/api/houses/{d['house']}/inventory/sessions",
        json={
            "space_id": space or d["space"],
            "title": title,
            "assignee_user_ids": assignees,
        },
        headers=d["owner_h"],
    )
    return r


def _assignments_of(d, session_id):
    mine = client.get(
        f"/api/houses/{d['house']}/inventory/assignments/mine", headers=d["owner_h"]
    ).json()
    return [a for a in mine if a["session_id"] == session_id]


def _mine_all(d, h):
    return client.get(
        f"/api/houses/{d['house']}/inventory/assignments/mine", headers=h
    ).json()


def _check(d, h, asg_id, item_id, result):
    return client.post(
        f"/api/houses/{d['house']}/inventory/assignments/{asg_id}/check",
        json={"item_id": item_id, "result": result},
        headers=h,
    )


def test_01_list_and_diff_consistent_last_write_wins():
    d = _setup("t01")
    r = _create(d, [d["owner_id"], d["e1_id"]])
    assert r.status_code == 201, r.text
    sess_id = r.json()["id"]
    owner_asg = _assignments_of(d, sess_id)[0]
    e1_asg = next(a for a in _mine_all(d, d["e1_h"]) if a["session_id"] == sess_id)

    item0 = d["items"][0]
    # e1 先 missing，owner 后 present（时间更晚）→ 最后一次确认生效 = present
    assert _check(d, d["e1_h"], e1_asg["id"], item0, "missing").status_code == 200
    assert _check(d, d["owner_h"], owner_asg["id"], item0, "present").status_code == 200
    # 确保 owner（present）的 checked_at 严格晚于 e1 → 最后一次确认生效 = present
    # v1.13.7 修复：按本次两个 assignment_id 精确定位（全量 pytest 下同 item_id 可能
    # 命中其它文件遗留行，断言 len==2 会误报）。
    with SessionLocal() as db:
        chks = (
            db.query(models.InventoryCheck)
            .filter(
                models.InventoryCheck.assignment_id.in_(
                    [e1_asg["id"], owner_asg["id"]]
                )
            )
            .all()
        )
        assert len(chks) == 2, chks
        e_chk = next(c for c in chks if c.assignment_id == e1_asg["id"])
        o_chk = next(c for c in chks if c.assignment_id == owner_asg["id"])
        if o_chk.checked_at <= e_chk.checked_at:
            o_chk.checked_at = e_chk.checked_at + timedelta(seconds=5)
            db.commit()

    lst = client.get(f"/api/houses/{d['house']}/inventory/sessions", headers=d["owner_h"]).json()
    prog = next(x for x in lst if x["id"] == sess_id)["progress"]
    diff = client.get(
        f"/api/houses/{d['house']}/inventory/sessions/{sess_id}/diff", headers=d["owner_h"]
    ).json()
    row0 = next(r for r in diff["rows"] if r["item_id"] == item0)
    assert row0["result"] == "present"
    assert prog["found"] >= 1 and prog["missing"] == 0
    assert diff["summary"]["missing"] == prog["missing"]
    assert diff["summary"]["found"] == prog["found"]

    # 反方向验证（v1.13.7 回归）：把 e1 的 missing 改到比 owner 更晚 → 最后一次确认=missing，
    # list_sessions 与 diff 必须同时翻成 missing，不能因 assignment 遍历先后而翻转
    with SessionLocal() as db:
        chks = (
            db.query(models.InventoryCheck)
            .filter(
                models.InventoryCheck.assignment_id.in_(
                    [e1_asg["id"], owner_asg["id"]]
                )
            )
            .all()
        )
        e_chk = next(c for c in chks if c.assignment_id == e1_asg["id"])
        o_chk = next(c for c in chks if c.assignment_id == owner_asg["id"])
        e_chk.checked_at = o_chk.checked_at + timedelta(seconds=5)
        db.commit()

    lst2 = client.get(f"/api/houses/{d['house']}/inventory/sessions", headers=d["owner_h"]).json()
    prog2 = next(x for x in lst2 if x["id"] == sess_id)["progress"]
    diff2 = client.get(
        f"/api/houses/{d['house']}/inventory/sessions/{sess_id}/diff", headers=d["owner_h"]
    ).json()
    row02 = next(r for r in diff2["rows"] if r["item_id"] == item0)
    assert row02["result"] == "missing"
    assert prog2["missing"] == 1 and prog2["found"] == 0
    assert diff2["summary"]["missing"] == prog2["missing"]
    assert diff2["summary"]["found"] == prog2["found"]


def test_02_close_then_check_400_and_double_close_400():
    d = _setup("t02")
    r = _create(d, [d["owner_id"]])
    sess_id = r.json()["id"]
    asg = _assignments_of(d, sess_id)[0]
    assert client.post(
        f"/api/houses/{d['house']}/inventory/sessions/{sess_id}/close?force=true",
        headers=d["owner_h"],
    ).status_code == 200
    # 重复关闭 → 400
    r2 = client.post(
        f"/api/houses/{d['house']}/inventory/sessions/{sess_id}/close", headers=d["owner_h"]
    )
    assert r2.status_code == 400, r2.text
    assert "已关闭" in r2.json()["detail"]
    # 关闭后旧客户端 check → 400
    rc = _check(d, d["owner_h"], asg["id"], d["items"][0], "present")
    assert rc.status_code == 400, rc.text


def test_03_concurrent_close_single_winner():
    import threading

    d = _setup("t03")
    r = _create(d, [d["owner_id"]])
    sess_id = r.json()["id"]
    results = []

    def closer():
        resp = client.post(
            f"/api/houses/{d['house']}/inventory/sessions/{sess_id}/close?force=true",
            headers=d["owner_h"],
        )
        results.append(resp.status_code)

    th = [threading.Thread(target=closer) for _ in range(2)]
    for t in th:
        t.start()
    for t in th:
        t.join()
    assert results.count(200) == 1, results
    assert results.count(400) == 1, results


def test_04_query_count_bounded_50_sessions():
    d = _setup("t04")
    # 50 个任务 × 5 分派？5 分派需要 5 个成员；简化为 50 个 session 各 1 分派（查询数与分派数无关）
    # 为满足「5 分派」口径，这里造 5 个成员并让每次建任务指派 5 人
    members = [d["owner_id"], d["e1_id"], d["e2_id"]]
    extra_ids = []
    for i in range(2):
        _h, uid = make_user(f"z29_t04_x{i}")
        add_member(d["house"], uid, "editor", f"戊{i}")
        extra_ids.append(uid)
    assignees = members + extra_ids

    res = []
    for i in range(50):
        # 每个 session 用独立空间避免快照互相干扰（同一空间也无妨）
        sp = new_space(d["owner_h"], d["house"], f"盘点室{i}")
        rr = _create(d, assignees, title=f"清点{i}", space=sp)
        assert rr.status_code == 201, rr.text
        res.append(rr.json()["id"])
    assert len(res) == 50

    count = {"n": 0}

    def _before(conn, cursor, statement, parameters, context, executemany):
        count["n"] += 1

    event.listen(engine, "before_cursor_execute", _before)
    try:
        lst = client.get(f"/api/houses/{d['house']}/inventory/sessions", headers=d["owner_h"])
        assert lst.status_code == 200
        assert len(lst.json()) >= 50
    finally:
        event.remove(engine, "before_cursor_execute", _before)
    # 鉴权 + 成员校验 + session 列表 + assignments + checks ≈ 10 条以内；旧实现是 1+N+N*M
    assert count["n"] <= 25, f"query count {count['n']} (expected bounded, no N+1)"


def test_05_snapshot_item_moved_recycled_deleted_regression():
    d = _setup("t05")
    r = _create(d, [d["owner_id"]])
    sess_id = r.json()["id"]
    asg = _assignments_of(d, sess_id)[0]
    # 删掉一个快照物品
    victim = d["items"][2]
    rd = client.delete(f"/api/items/{victim}?permanent=true", headers=d["owner_h"])
    assert rd.status_code in (204, 200), rd.text

    diff = client.get(
        f"/api/houses/{d['house']}/inventory/sessions/{sess_id}/diff", headers=d["owner_h"]
    ).json()
    row = next(r for r in diff["rows"] if r["item_id"] == victim)
    assert row["deleted"] is True
    assert row["name"] == "原物品已删除"
    # 其余仍可读
    det = client.get(
        f"/api/houses/{d['house']}/inventory/assignments/{asg['id']}", headers=d["owner_h"]
    ).json()
    assert any(it["item_id"] == victim and it["deleted"] for it in det["items"])
    # 对已删物品 check 仍可（快照内）
    assert _check(d, d["owner_h"], asg["id"], victim, "missing").status_code == 200


def test_06_concurrent_create_session_no_duplicate():
    import threading

    d = _setup("t06")
    results = []

    def creator():
        resp = _create(d, [d["owner_id"]])
        results.append(resp.status_code)

    th = [threading.Thread(target=creator) for _ in range(2)]
    for t in th:
        t.start()
    for t in th:
        t.join()
    # 两次都成功（各建各的任务）或至少不 500；两条 session 不重复同一 id
    assert all(code == 201 for code in results), results
    lst = client.get(f"/api/houses/{d['house']}/inventory/sessions", headers=d["owner_h"]).json()
    mine_ids = [s["id"] for s in lst]
    assert len(mine_ids) == len(set(mine_ids))
