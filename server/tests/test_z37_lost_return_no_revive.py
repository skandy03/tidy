# -*- coding: utf-8 -*-
"""v1.13.8 第 8 项（muse 第三轮 H-6 / T403 前置）：lost 归还库存复活止血。

lost 归还在同事务扣减 items.quantity（不低于 0）并补写一条
quantity_logs(source='lost_writeoff')，避免已丢失物品库存复活可再次借出；
v1.13.9 第 3 项起 damaged 同口径核销（source='damaged_writeoff'），returned 不变。
"""
import uuid

from app import models
from app.database import SessionLocal
from tests.collab_helpers import client, make_user, new_house, new_item, new_space


def _tag(prefix: str) -> str:
    return f"z37-{prefix}-{uuid.uuid4().hex[:8]}"


def _logs(item_id: str):
    with SessionLocal() as db:
        return [
            (x.delta, x.before, x.after, x.source)
            for x in db.query(models.QuantityLog)
            .filter(models.QuantityLog.item_id == item_id)
            .order_by(models.QuantityLog.created_at.asc(), models.QuantityLog.id.asc())
            .all()
        ]


def _qty(item_id: str) -> int:
    with SessionLocal() as db:
        return db.get(models.Item, item_id).quantity


def _create_loan(h: dict, house: str, item: str, quantity: int = 1) -> dict:
    r = client.post(
        f"/api/houses/{house}/loans",
        json={"item_id": item, "borrower_name": "外部借用人", "quantity": quantity},
        headers=h,
    )
    assert r.status_code in (200, 201), r.text
    return r.json()


def _return(h: dict, house: str, loan_id: str, line_id: str, quantity: int, result: str):
    return client.post(
        f"/api/houses/{house}/loans/{loan_id}/return",
        json={"line_id": line_id, "quantity": quantity, "result": result},
        headers=h,
    )


def test_01_lost_return_writes_off_stock_and_blocks_reborrow():
    """lost 归还扣减库存、写 lost_writeoff 流水，且不能立即再借。"""
    h, _ = make_user(_tag("owner"))
    house = new_house(h, _tag("house"))
    space = new_space(h, house, _tag("space"))
    item = new_item(h, house, space, _tag("item"), quantity=2)

    loan = _create_loan(h, house, item, quantity=2)
    det = client.get(f"/api/houses/{house}/loans/{loan['id']}", headers=h).json()
    line_id = det["lines"][0]["id"]
    assert _qty(item) == 2
    assert _logs(item) == []

    # 部分 lost 归还 1 件：拆行，库存 2→1，写 -1 流水
    r = _return(h, house, loan["id"], line_id, 1, "lost")
    assert r.status_code == 200, r.text
    assert _qty(item) == 1, "lost 未扣减库存，库存复活"
    assert _logs(item) == [(-1, 2, 1, "lost_writeoff")]

    # 剩余 1 件仍在借出中，可用量 = 1 - 1 = 0，不能再借
    r = client.post(
        f"/api/houses/{house}/loans",
        json={"item_id": item, "borrower_name": "第二位借用人", "quantity": 1},
        headers=h,
    )
    assert r.status_code == 400, r.text

    # 结清剩余 1 件为 lost：库存 1→0，再写一条 -1 流水，此后彻底不可借
    det = client.get(f"/api/houses/{house}/loans/{loan['id']}", headers=h).json()
    active = [x for x in det["lines"] if x["status"] == "active"]
    assert len(active) == 1
    r = _return(h, house, loan["id"], active[0]["id"], 1, "lost")
    assert r.status_code == 200, r.text
    assert _qty(item) == 0
    assert _logs(item) == [(-1, 2, 1, "lost_writeoff"), (-1, 1, 0, "lost_writeoff")]
    r = client.post(
        f"/api/houses/{house}/loans",
        json={"item_id": item, "borrower_name": "第三位借用人", "quantity": 1},
        headers=h,
    )
    assert r.status_code == 400, r.text


def test_02_returned_unchanged_and_damaged_writes_off():
    """v1.13.9 第 3 项：damaged 与 lost 同口径核销（damaged_writeoff），
    returned 仍不改库存不写流水；损坏件库存扣减后不可再全量借出。"""
    h, _ = make_user(_tag("owner2"))
    house = new_house(h, _tag("house2"))
    space = new_space(h, house, _tag("space2"))
    item = new_item(h, house, space, _tag("item2"), quantity=3)

    # returned：保持原行为——库存不变、无流水
    loan = _create_loan(h, house, item, quantity=1)
    det = client.get(f"/api/houses/{house}/loans/{loan['id']}", headers=h).json()
    line_id = det["lines"][0]["id"]
    r = _return(h, house, loan["id"], line_id, 1, "returned")
    assert r.status_code == 200, r.text
    assert _qty(item) == 3
    assert _logs(item) == []

    # damaged：同事务扣减库存 3→2，写一条 damaged_writeoff 流水
    loan2 = _create_loan(h, house, item, quantity=1)
    det2 = client.get(f"/api/houses/{house}/loans/{loan2['id']}", headers=h).json()
    r = _return(h, house, loan2["id"], det2["lines"][0]["id"], 1, "damaged")
    assert r.status_code == 200, r.text
    assert _qty(item) == 2, "damaged 未扣减库存，损坏件可全量再借"
    assert _logs(item) == [(-1, 3, 2, "damaged_writeoff")]

    # 扣减后可用量 = 2：借 3 被拒、借 2 成功
    r = client.post(
        f"/api/houses/{house}/loans",
        json={"item_id": item, "borrower_name": "超量借用人", "quantity": 3},
        headers=h,
    )
    assert r.status_code == 400, r.text
    r = client.post(
        f"/api/houses/{house}/loans",
        json={"item_id": item, "borrower_name": "足量借用人", "quantity": 2},
        headers=h,
    )
    assert r.status_code in (200, 201), r.text
