# -*- coding: utf-8 -*-
"""v1.13.9 第 1 项（+ §2.11）：导入跨引用归属闸、T450/T438/T439 收口 PoC。

覆盖：
- 无 house_id 子表（loan_lines / loan_events / inventory_checks）按父行归属校验；
- 引用列（space_id / item_id / loan_id / assignment_id）逐列验父行归属；
- T450：owned_item_ids 只认 DB 真实归属 + reuse 前比较现存行 house_id；
- T438：导入通知与 POST /api/notifications 的 item_id 归属校验；
- T439：导出通知只含本人（同家庭其他成员的私有通知不交给屋主）；
- 自家 export → import 幂等往返不受影响。
"""
import json
import uuid

from app import models
from app.database import SessionLocal
from tests.collab_helpers import (
    add_member,
    client,
    make_user,
    new_house,
    new_item,
    new_space,
)


def _tag(prefix: str) -> str:
    return f"z41-{prefix}-{uuid.uuid4().hex[:8]}"


def _imp(manifest: dict, headers: dict, dry_run: bool = False):
    return client.post(
        f"/api/import?dry_run={'true' if dry_run else 'false'}",
        files={"file": ("m.json", json.dumps(manifest).encode(), "application/json")},
        headers=headers,
    )


def _victim_setup():
    """受害者家庭：1 空间 + 1 物品 + 1 借出单/明细/事件 + 1 盘点任务/分派/记录。"""
    vh, vid = make_user(_tag("victim"))
    house = new_house(vh, _tag("vh"))
    space = new_space(vh, house, _tag("vs"))
    item = new_item(vh, house, space, _tag("vitem"), quantity=3)
    ids = {"house": house, "space": space, "item": item, "user": vid}
    with SessionLocal() as db:
        loan = models.ItemLoan(
            id=_tag("loan"),
            house_id=house,
            item_id=item,
            borrower_name_snapshot="victim-borrower",
            quantity=1,
            loaned_by=vid,
            status="active",
        )
        db.add(loan)
        db.flush()
        line = models.LoanLine(
            id=_tag("line"), loan_id=loan.id, item_id=item, quantity=1, status="active"
        )
        db.add(line)
        event = models.LoanEvent(
            id=_tag("evt"), loan_id=loan.id, line_id=line.id,
            event_type="created", actor_user_id=vid, quantity=1,
        )
        db.add(event)
        sess = models.InventorySession(
            id=_tag("sess"), house_id=house, space_id=space,
            title="victim-inv", created_by=vid,
        )
        db.add(sess)
        db.flush()
        asg = models.InventoryAssignment(
            id=_tag("asg"), session_id=sess.id, house_id=house,
            assignee_user_id=vid, space_id=space, expected_item_ids="[]",
        )
        db.add(asg)
        db.flush()
        chk = models.InventoryCheck(
            id=_tag("chk"), assignment_id=asg.id, session_id=sess.id,
            item_id=item, result="present", checked_by=vid,
        )
        db.add(chk)
        db.commit()
        ids.update({
            "loan": loan.id, "line": line.id, "event": event.id,
            "sess": sess.id, "asg": asg.id, "chk": chk.id,
        })
    return vh, ids


def _attacker_setup():
    ah, aid = make_user(_tag("attacker"))
    house = new_house(ah, _tag("ah"))
    space = new_space(ah, house, _tag("as"))
    item = new_item(ah, house, space, _tag("aitem"), quantity=1)
    return ah, {"user": aid, "house": house, "space": space, "item": item}


def test_01_subtable_and_ref_columns_blocked():
    """子表父行归属与引用列：全部 403 且受害家庭数据零新增。"""
    vh, v = _victim_setup()
    ah, a = _attacker_setup()

    attacks = [
        # 无 house_id 子表：借出明细/事件指向受害者借出单
        ("loan_lines", {"id": _tag("x"), "loan_id": v["loan"], "item_id": v["item"], "quantity": 1}),
        ("loan_events", {"id": _tag("x"), "loan_id": v["loan"], "line_id": v["line"],
                         "event_type": "created", "actor_user_id": a["user"], "quantity": 1}),
        # 盘点记录指向受害者分派
        ("inventory_checks", {"id": _tag("x"), "assignment_id": v["asg"], "session_id": v["sess"],
                              "item_id": v["item"], "result": "present", "checked_by": a["user"]}),
        # 盘点分派指向受害者盘点任务
        ("inventory_assignments", {"id": _tag("x"), "session_id": v["sess"], "house_id": a["house"],
                                   "assignee_user_id": a["user"], "space_id": a["space"],
                                   "expected_item_ids": "[]"}),
        # 物品引用受害者空间
        ("items", {"id": _tag("x"), "house_id": a["house"], "space_id": v["space"],
                   "name": "forged", "quantity": 1}),
        # 借出单引用受害者物品
        ("item_loans", {"id": _tag("x"), "house_id": a["house"], "item_id": v["item"],
                        "borrower_name_snapshot": "x", "quantity": 1, "loaned_by": a["user"]}),
        # 附件引用受害者物品
        ("item_documents", {"id": _tag("x"), "house_id": a["house"], "item_id": v["item"],
                            "filename": "x.pdf"}),
        # 数量流水引用受害者物品
        ("quantity_logs", {"id": _tag("x"), "house_id": a["house"], "item_id": v["item"],
                           "delta": 1, "before": 0, "after": 1}),
    ]
    with SessionLocal() as db:
        before = {
            "lines": db.query(models.LoanLine).filter(models.LoanLine.loan_id == v["loan"]).count(),
            "events": db.query(models.LoanEvent).filter(models.LoanEvent.loan_id == v["loan"]).count(),
            "checks": db.query(models.InventoryCheck).filter(models.InventoryCheck.assignment_id == v["asg"]).count(),
            "docs": db.query(models.ItemDocument).filter(models.ItemDocument.item_id == v["item"]).count(),
            "logs": db.query(models.QuantityLog).filter(models.QuantityLog.item_id == v["item"]).count(),
        }
    for table, row in attacks:
        r = _imp({"schema_version": 5, "tables": {table: [row]}}, ah)
        assert r.status_code == 403, (table, r.status_code, r.text)
    with SessionLocal() as db:
        after = {
            "lines": db.query(models.LoanLine).filter(models.LoanLine.loan_id == v["loan"]).count(),
            "events": db.query(models.LoanEvent).filter(models.LoanEvent.loan_id == v["loan"]).count(),
            "checks": db.query(models.InventoryCheck).filter(models.InventoryCheck.assignment_id == v["asg"]).count(),
            "docs": db.query(models.ItemDocument).filter(models.ItemDocument.item_id == v["item"]).count(),
            "logs": db.query(models.QuantityLog).filter(models.QuantityLog.item_id == v["item"]).count(),
        }
    assert before == after, "越权导入污染了受害家庭数据"


def test_02_t450_forged_items_row_and_attribute_gate():
    """T450：伪造自家 house_id 的 items 行不能把他家物品注入白名单，reuse 必比对归属。"""
    vh, v = _victim_setup()
    ah, a = _attacker_setup()
    with SessionLocal() as db:
        attr = models.Attribute(id=_tag("attr"), name=_tag("an"), type="text")
        db.add(attr)
        db.commit()
        attr_id = attr.id
        victim_attrs_before = (
            db.query(models.ItemAttribute).filter(models.ItemAttribute.item_id == v["item"]).count()
        )

    # 伪造 items 行（id=受害者物品、house_id=攻击者自家）→ reuse 归属冲突 403
    manifest = {"schema_version": 5, "tables": {
        "items": [{"id": v["item"], "house_id": a["house"], "space_id": a["space"],
                   "name": "forged-item", "quantity": 1}],
        "item_attributes": [{"item_id": v["item"], "attribute_id": attr_id, "value": "pwn"}],
    }}
    r = _imp(manifest, ah)
    assert r.status_code == 403, r.text

    # 不带伪造 items 行、直接挂属性 → 同样 403（可信集合只认 DB 真实归属）
    r = _imp({"schema_version": 5, "tables": {
        "item_attributes": [{"item_id": v["item"], "attribute_id": attr_id, "value": "pwn"}],
    }}, ah)
    assert r.status_code == 403, r.text

    with SessionLocal() as db:
        assert (
            db.query(models.ItemAttribute).filter(models.ItemAttribute.item_id == v["item"]).count()
            == victim_attrs_before
        )
        row = db.get(models.Item, v["item"])
        assert row is not None and row.house_id == v["house"] and row.name != "forged-item"


def test_03_t438_notification_item_id_and_t439_export_scope():
    """T438：通知 item_id 必须存在且属于允许家庭；T439：导出通知只含本人。"""
    vh, v = _victim_setup()
    ah, a = _attacker_setup()

    # 攻击者用受害者物品 id 创建通知 → 403
    r = client.post("/api/notifications", json={
        "title": "x", "body": "y", "type": "expire", "item_id": v["item"],
    }, headers=ah)
    assert r.status_code == 403, r.text
    # 自己家庭的物品 → 201
    r = client.post("/api/notifications", json={
        "title": "own", "body": "y", "type": "expire", "item_id": a["item"],
    }, headers=ah)
    assert r.status_code == 201, r.text

    # 导入通知挂受害者物品 → 403
    r = _imp({"schema_version": 5, "tables": {
        "app_notifications": [{"id": _tag("n"), "title": "x", "body": "y", "type": "expire",
                               "item_id": v["item"], "owner_id": a["user"], "is_read": False}],
    }}, ah)
    assert r.status_code == 403, r.text

    # 悬空 item_id（物品已不存在）→ 清空引用而不是拒绝
    r = _imp({"schema_version": 5, "tables": {
        "app_notifications": [{"id": _tag("n"), "title": "dangling", "body": "y",
                               "type": "expire", "item_id": "z41-missing-" + uuid.uuid4().hex[:8],
                               "owner_id": a["user"], "is_read": False}],
    }}, ah)
    assert r.status_code == 200, r.text

    # T439：屋主导出不含同家庭成员的私有通知
    member_h, member_id = make_user(_tag("member"))
    add_member(v["house"], member_id, "editor")
    nid = _tag("mn")
    with SessionLocal() as db:
        db.add(models.AppNotification(
            id=nid, title="member-private", body="secret", type="expire",
            owner_id=member_id, item_id=v["item"],
        ))
        db.commit()
    r = client.get("/api/export", headers=vh)
    assert r.status_code == 200, r.text
    exported = {n["id"] for n in r.json()["tables"]["app_notifications"]}
    assert nid not in exported, "T439：成员私有通知被导出给屋主"


def test_04_own_roundtrip_still_works():
    """自家 export → import 幂等往返不受新闸误伤。"""
    ah, a = _attacker_setup()
    r = client.get("/api/export", headers=ah)
    assert r.status_code == 200, r.text
    manifest = r.json()
    r = _imp(manifest, ah)
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["ok"] is True
    assert body["reused"]["items"] >= 1
    assert body["created"]["items"] == 0
