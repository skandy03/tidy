# -*- coding: utf-8 -*-
"""v8 导出/导入 v3（S2，v7 C5）：TABLES 10→16 张 + 往返可恢复 + v1/v2 兼容。

覆盖：
- GET /api/export：schema_version=3、16 张表全在包内；
- 新 6 表（inventory_sessions/assignments/checks、item_loans/loan_lines/loan_events）
  的行全部进导出，时间点字段走 INSTANT_FIELDS → ISO8601 Z；
- 导出包按 house 归属裁剪：无 house_id 的 checks/lines/events 靠父表 id 集过滤，
  别人的借用/勾选绝不混进我的导出包；
- 往返：导出 → 全量换 id → 导入 dry_run 预检不落库 → 真导入 created 数正确 →
  再导入一次全 reuse（幂等，不翻倍）；
- v1（naive 时间串，无 Z）与 v2 备份里的新表行仍能被 _coerce_dates 解析入库。

v7 C1 口径：借出/归还不写 quantity_logs、不改 items.quantity，故本文件只断言
loan_events 与 loan 汇总，不碰 quantity_logs。
"""
import json
import uuid

from tests.collab_helpers import client, make_user, new_house, new_item, new_space

NEW_TABLES = (
    "inventory_sessions",
    "inventory_assignments",
    "inventory_checks",
    "item_loans",
    "loan_lines",
    "loan_events",
)

# v8 S2：新 6 表出现的时间点字段（导出必须带 Z）
INSTANT_NEW = ("loaned_at", "returned_at", "closed_at", "started_at", "completed_at", "checked_at")

UNIQ = uuid.uuid4().hex[:8]


def _iso_z(v) -> bool:
    return isinstance(v, str) and v.endswith("Z") and "T" in v


def _rows(manifest: dict, table: str, id_key: str) -> list[dict]:
    return [r for r in manifest["tables"][table] if r.get(id_key)]


def _setup_all() -> dict:
    """owner 名下：一个家庭 → 一个空间 → 两个物品；盘点（关闭）+ 借出（归还 1 件）。"""
    owner_h, owner_id = make_user(f"ex3_owner_{UNIQ}")
    house_id = new_house(owner_h, f"导出v3家庭_{UNIQ}")
    space_id = new_space(owner_h, house_id, "工具间")
    i1 = new_item(owner_h, house_id, space_id, f"电钻_{UNIQ}", quantity=3)
    i2 = new_item(owner_h, house_id, space_id, f"扳手_{UNIQ}", quantity=4)

    # 盘点任务（分派给 owner）→ 勾两个 → 关闭
    r = client.post(
        f"/api/houses/{house_id}/inventory/sessions",
        json={"space_id": space_id, "title": f"清点_{UNIQ}", "assignee_user_ids": [owner_id]},
        headers=owner_h,
    )
    assert r.status_code == 201, r.text
    sess = r.json()
    asg = client.get(
        f"/api/houses/{house_id}/inventory/assignments/mine", headers=owner_h
    ).json()
    asg_id = next(a["id"] for a in asg if a["session_id"] == sess["id"])
    for it in (i1, i2):
        c = client.post(
            f"/api/houses/{house_id}/inventory/assignments/{asg_id}/check",
            json={"item_id": it, "result": "present"}, headers=owner_h,
        )
        assert c.status_code == 200, c.text
    cl = client.post(
        f"/api/houses/{house_id}/inventory/sessions/{sess['id']}/close", headers=owner_h
    )
    assert cl.status_code == 200, cl.text

    # 借出 2 件 → 还 1 件（部分归还）
    r = client.post(
        f"/api/houses/{house_id}/loans",
        json={"item_id": i1, "quantity": 2, "borrower_name": "邻居"},
        headers=owner_h,
    )
    assert r.status_code == 201, r.text
    loan_id = r.json()["id"]
    det = client.get(f"/api/houses/{house_id}/loans/{loan_id}", headers=owner_h).json()
    line_id = det["lines"][0]["id"]
    rr = client.post(
        f"/api/houses/{house_id}/loans/{loan_id}/return",
        json={"line_id": line_id, "quantity": 1, "result": "returned"}, headers=owner_h,
    )
    assert rr.status_code == 200, rr.text

    return {
        "owner_h": owner_h, "owner_id": owner_id, "house_id": house_id,
        "space_id": space_id, "items": [i1, i2],
        "session_id": sess["id"], "assignment_id": asg_id, "loan_id": loan_id,
    }


def test_export_manifest_is_v4_with_six_new_tables():
    """导出包 17 张（v10 增 item_documents）；新 6 表都有行；新表时间点字段全部 ISO Z。"""
    d = _setup_all()
    r = client.get("/api/export", headers=d["owner_h"])
    assert r.status_code == 200, r.text
    m = json.loads(r.content)

    assert m["schema_version"] == 5, m.get("schema_version")  # v1.13.8：+ quantity_logs
    assert m.get("time_convention") == "instant=utc_iso8601_z;civil_date=YYYY-MM-DD"
    assert _iso_z(m["exported_at"])
    # 18 张表全在包内（10 旧 + 6 新 + item_documents + quantity_logs）
    missing = [t for t in NEW_TABLES if t not in m["tables"]]
    assert not missing and len(m["tables"]) == 18, f"缺表 {missing}，共 {len(m['tables'])} 张"
    assert "quantity_logs" in m["tables"]

    # 新表行齐全
    sess = _rows(m, "inventory_sessions", "id")
    assert any(x["id"] == d["session_id"] for x in sess)
    asgs = [x for x in _rows(m, "inventory_assignments", "id")
            if x["session_id"] == d["session_id"]]
    assert asgs and asgs[0]["expected_item_ids"]  # 快照随分派一起导出
    checks = [x for x in _rows(m, "inventory_checks", "assignment_id")
              if x["assignment_id"] == d["assignment_id"]]
    assert len(checks) == 2  # 两个物品各一条三态
    loans = [x for x in _rows(m, "item_loans", "id") if x["id"] == d["loan_id"]]
    assert loans and loans[0]["returned_quantity"] == 1
    lines = [x for x in _rows(m, "loan_lines", "loan_id") if x["loan_id"] == d["loan_id"]]
    assert len(lines) == 2  # C8 拆行：结清行 + 剩余 active 行
    events = [x for x in _rows(m, "loan_events", "loan_id") if x["loan_id"] == d["loan_id"]]
    assert any(e["event_type"] == "created" for e in events)
    assert any(e["event_type"] == "returned" for e in events)

    # 新表时间点字段必须是 ISO Z（库内 naive UTC 的边界表达）
    bad = []
    for table in NEW_TABLES:
        for row in m["tables"][table]:
            for f in INSTANT_NEW:
                if row.get(f) is not None and not _iso_z(row[f]):
                    bad.append((table, row.get("id"), f, row.get(f)))
    assert not bad, bad
    # 日历日期字段不换算
    loan = loans[0]
    assert loan["due_date"] is None or len(loan["due_date"]) == 10


def test_export_scoped_to_owned_houses():
    """无 house_id 的 checks/lines/events 靠父表 id 集过滤：他人家庭的借用不混入。"""
    a_h, a_id = make_user(f"ex3_a_{UNIQ}")
    b_h, b_id = make_user(f"ex3_b_{UNIQ}")
    ha = new_house(a_h, f"A家_{UNIQ}")
    hb = new_house(b_h, f"B家_{UNIQ}")
    sa = new_space(a_h, ha, "库房")
    sb = new_space(b_h, hb, "库房")
    ia = new_item(a_h, ha, sa, f"A物_{UNIQ}", quantity=3)
    ib = new_item(b_h, hb, sb, f"B物_{UNIQ}", quantity=3)

    for house_id, item_id, h in ((ha, ia, a_h), (hb, ib, b_h)):
        r = client.post(
            f"/api/houses/{house_id}/loans",
            json={"item_id": item_id, "quantity": 1, "borrower_name": "外人"}, headers=h,
        )
        assert r.status_code == 201, r.text
    loan_a = next(x for x in client.get(f"/api/houses/{ha}/loans", headers=a_h).json()
                 if x["item_id"] == ia)
    loan_b = next(x for x in client.get(f"/api/houses/{hb}/loans", headers=b_h).json()
                 if x["item_id"] == ib)

    m = json.loads(client.get("/api/export", headers=a_h).content)
    assert [x["id"] for x in m["tables"]["item_loans"]] == [loan_a["id"]]
    line_ids = {x["loan_id"] for x in m["tables"]["loan_lines"]}
    event_ids = {x["loan_id"] for x in m["tables"]["loan_events"]}
    assert line_ids == {loan_a["id"]}, f"借出明细越界：{line_ids}"
    assert event_ids == {loan_a["id"]}, f"借出事件越界：{event_ids}"
    # 盘点侧同样按父表裁（A 家没有盘点任务）
    assert m["tables"]["inventory_checks"] == []
    assert m["tables"]["inventory_assignments"] == []
    assert loan_b["id"] not in json.dumps(m["tables"])


def _remap(manifest: dict) -> dict:
    """把导出包里的每个 id 换成新 UUID：模拟「备份恢复到一台没有这些 id 的机器」。"""
    import copy

    src = json.dumps(manifest, ensure_ascii=False)
    id_map = {}
    for table in manifest["tables"]:
        for row in manifest["tables"][table]:
            if row.get("id"):
                id_map[row["id"]] = uuid.uuid4().hex
    for old, new in id_map.items():
        src = src.replace(old, new)
    out = json.loads(src)
    # 通知是全局 dump（含他人账号），导入会污染其他用例 → 往返只验 16 张业务表
    out["tables"].pop("app_notifications", None)
    return out


def test_roundtrip_import_v3():
    """导出 → 换 id → dry_run 预检不落库 → 真导入 created 正确 → 再导全 reuse。"""
    d = _setup_all()
    m = _remap(json.loads(client.get("/api/export", headers=d["owner_h"]).content))
    body = ("v3.json", json.dumps(m, ensure_ascii=False).encode(), "application/json")

    # dry_run：报告要写多少，但一行都不落
    r = client.post("/api/import?dry_run=true", files={"file": body}, headers=d["owner_h"])
    assert r.status_code == 200, r.text
    rep = r.json()
    assert rep["dry_run"] is True
    for t in NEW_TABLES:
        assert rep["created"][t] == len(m["tables"][t]), (t, rep["created"][t])
    # 预检后 DB 里没有这些东西（按导出包里的 id 集反查）
    from app.database import SessionLocal
    from app import models
    with SessionLocal() as db:
        assert db.query(models.ItemLoan.id).filter(
            models.ItemLoan.id.in_([x["id"] for x in m["tables"]["item_loans"]])
        ).count() == 0, "dry_run 落了库"

    # 真导入：6 张新表全按父先子后建出来
    r = client.post("/api/import?dry_run=false", files={"file": body}, headers=d["owner_h"])
    assert r.status_code == 200, r.text
    rep = r.json()
    assert rep["created"]["houses"] == len(m["tables"]["houses"])
    for t in NEW_TABLES:
        assert rep["created"][t] == len(m["tables"][t]), (t, rep["created"][t], rep)
    assert rep["created"]["loan_lines"] > 0 and rep["created"]["loan_events"] > 0

    # 落库值核对：借出汇总 + 盘点快照 + 三态
    with SessionLocal() as db:
        wanted = [x["id"] for x in m["tables"]["item_loans"]
                  if x["returned_quantity"] == 1]
        loan = db.query(models.ItemLoan).filter(models.ItemLoan.id.in_(wanted)).first()
        assert loan is not None and loan.returned_quantity == 1
        asgs = db.query(models.InventoryAssignment).filter(
            models.InventoryAssignment.id.in_(
                [x["id"] for x in m["tables"]["inventory_assignments"]]
            )
        ).all()
        assert asgs and json.loads(asgs[0].expected_item_ids)
        chk = db.query(models.InventoryCheck).filter(
            models.InventoryCheck.assignment_id.in_(
                [x["assignment_id"] for x in m["tables"]["inventory_checks"]]
            )
        ).count()
        assert chk == len(m["tables"]["inventory_checks"])

    # 幂等：同包再导入一次 → 全 reuse，不再新增
    r = client.post("/api/import?dry_run=false", files={"file": body}, headers=d["owner_h"])
    assert r.status_code == 200, r.text
    rep = r.json()
    for t in NEW_TABLES:
        assert rep["reused"][t] == len(m["tables"][t]), (t, rep["reused"][t])
    assert all(rep["created"][t] == 0 for t in NEW_TABLES), rep["created"]


def test_v1_v2_naive_timestamps_still_import():
    """v1（naive 串，无 Z）/v2 备份里的新表行：_coerce_dates 照常吃下，墙钟值不漂。"""
    owner_h, owner_id = make_user(f"ex3_legacy_{UNIQ}")
    # 导入是 owner-only：先让该用户名下有一个家庭（user_owned_house_ids 非空），
    # 被导入的旧备份家庭是另一套 id。
    new_house(owner_h, f"旧备份锚点_{UNIQ}")
    naive = "2026-12-16 08:30:00"

    def mksver(sv: int, stamped: bool) -> dict:
        """stamped=True 用 ISO Z（v2+ 口径）；False 用 naive 串（v1 口径）。"""
        t = f"2026-12-16T08:30:00.000000Z" if stamped else naive
        return {
            "schema_version": sv,
            "exported_at": t,
            "tables": {
                "houses": [{"id": h_id, "name": f"旧备份_{sv}_{UNIQ}",
                            "created_at": t, "updated_at": t}],
                "spaces": [{"id": sp_id, "house_id": h_id, "name": "车库", "type": "room",
                           "created_at": t, "updated_at": t}],
                "items": [{"id": it_id, "house_id": h_id, "space_id": sp_id,
                           "name": "旧备份物品", "quantity": 2, "tracking_mode": "qty",
                           "created_at": t, "updated_at": t}],
                "inventory_sessions": [
                    {"id": s_id, "house_id": h_id, "space_id": sp_id, "title": "旧盘点",
                     "status": "closed", "created_by": owner_id, "created_at": t,
                     "closed_at": t}],
                "inventory_assignments": [
                    {"id": a_id, "session_id": s_id, "house_id": h_id,
                     "assignee_user_id": owner_id, "space_id": sp_id,
                     "expected_item_ids": json.dumps([it_id]), "total_count": 1,
                     "status": "done", "started_at": t, "completed_at": t}],
                "inventory_checks": [
                    {"id": f"c_{a_id}", "assignment_id": a_id, "session_id": s_id,
                     "item_id": it_id, "result": "missing",
                     "checked_by": owner_id, "checked_at": t}],
                "item_loans": [{"id": l_id, "house_id": h_id, "item_id": it_id,
                                "borrower_name_snapshot": "邻居", "quantity": 2,
                                "returned_quantity": 1, "loaned_at": t,
                                "loaned_by": owner_id, "status": "returned"}],
                "loan_lines": [{"id": ln_id, "loan_id": l_id, "item_id": it_id,
                               "quantity": 2, "returned_quantity": 1, "status": "returned",
                               "returned_at": t, "returned_by": owner_id}],
                "loan_events": [{"id": ev_id, "loan_id": l_id, "line_id": ln_id,
                                 "event_type": "returned", "actor_user_id": owner_id,
                                 "quantity": 1, "created_at": t}],
            },
        }

    from app.database import SessionLocal
    from app import models

    for sv, stamped in ((1, False), (2, True)):
        # 每轮换全新 id：两次导入互不干扰（第二次不得因 id 复用被 count 成 0）
        h_id, sp_id, it_id = uuid.uuid4().hex, uuid.uuid4().hex, uuid.uuid4().hex
        s_id, a_id, l_id, ln_id, ev_id = (uuid.uuid4().hex for _ in range(5))
        m = mksver(sv, stamped)
        r = client.post(
            "/api/import?dry_run=false",
            files={"file": (f"v{sv}.json", json.dumps(m, ensure_ascii=False).encode(),
                             "application/json")},
            headers=owner_h,
        )
        assert r.status_code == 200, (sv, r.text)
        rep = r.json()
        for t in NEW_TABLES:
            assert rep["created"][t] == 1, (sv, t, rep["created"])

        with SessionLocal() as db:
            s = db.get(models.InventorySession, s_id)
            assert s.closed_at.strftime("%Y-%m-%d %H:%M:%S") == naive, (sv, s.closed_at)
            a = db.get(models.InventoryAssignment, a_id)
            assert a.completed_at.strftime("%Y-%m-%d %H:%M:%S") == naive
            c = db.query(models.InventoryCheck).filter(
                models.InventoryCheck.assignment_id == a_id).first()
            assert c and c.checked_at.strftime("%Y-%m-%d %H:%M:%S") == naive
            ln = db.get(models.ItemLoan, l_id)
            assert ln.loaned_at.strftime("%Y-%m-%d %H:%M:%S") == naive
            assert ln.returned_quantity == 1 and ln.status == "returned"
            line = db.get(models.LoanLine, ln_id)
            assert line.returned_at.strftime("%Y-%m-%d %H:%M:%S") == naive
            ev = db.get(models.LoanEvent, ev_id)
            assert ev.created_at.strftime("%Y-%m-%d %H:%M:%S") == naive