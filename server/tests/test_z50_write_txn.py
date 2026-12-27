# -*- coding: utf-8 -*-
"""v1.13.10 第 8 项（T419）：写事务入口统一后的跨端点并发串行化。

`change_quantity` / `move_item` / `move_space_house` 改走 `get_db_write`
（BEGIN IMMEDIATE 读前持写锁）。SQLite 单写者下并发双方不可能同时成功，
断言口径：**最终一致，或一方被 409/404 拒绝**——不断言双成功。

并发用例与 test_z9_loan_concurrency 同法：绕过 TestClient，用独立
WriteSessionLocal + BEGIN IMMEDIATE 在两个 OS 线程里真实并发执行读-判-写。
"""
import threading
import time
from concurrent.futures import ThreadPoolExecutor

from sqlalchemy import text

from app import models
from app.database import WriteSessionLocal
from app.timeutil import utc_now_naive
from tests.collab_helpers import client, make_user, new_house, new_item, new_space


def _tag(prefix: str) -> str:
    import uuid

    return f"z50-{prefix}-{uuid.uuid4().hex[:8]}"


def _unreturned(db, item_id):
    return sum(
        l.quantity - l.returned_quantity
        for l in db.query(models.ItemLoan)
        .filter(models.ItemLoan.item_id == item_id, models.ItemLoan.status == "active")
        .all()
    )


def _parallel(fn_a, fn_b):
    barrier = threading.Barrier(2)
    out = {}

    def wrap(key, fn):
        barrier.wait()
        out[key] = fn()

    with ThreadPoolExecutor(max_workers=2) as ex:
        f1 = ex.submit(wrap, "a", fn_a)
        f2 = ex.submit(wrap, "b", fn_b)
        f1.result()
        f2.result()
    return out["a"], out["b"]


def _try_borrow(item_id, house_id, qty, user_id, hold=0.0):
    """复现 create_loan 的读-判-写（写锁内）：404 物品不在该家庭 / 409 可用量不足 / ok。"""
    db = WriteSessionLocal()
    try:
        db.execute(text("BEGIN IMMEDIATE"))
        item = db.get(models.Item, item_id)
        if item is None or item.house_id != house_id:
            db.rollback()
            return "404"
        used = _unreturned(db, item_id)
        available = item.quantity - used
        if hold:
            time.sleep(hold)
        if qty > available:
            db.rollback()
            return "409"
        loan = models.ItemLoan(
            house_id=house_id, item_id=item_id, borrower_name_snapshot="借用人",
            quantity=qty, returned_quantity=0, loaned_at=utc_now_naive(),
            loaned_by=user_id, status="active",
        )
        db.add(loan)
        db.flush()
        db.add(models.LoanLine(
            loan_id=loan.id, item_id=item_id, quantity=qty,
            returned_quantity=0, status="active",
        ))
        db.commit()
        return "ok"
    finally:
        if db.in_transaction():
            db.rollback()
        db.close()


def _try_dec(item_id, delta, hold=0.0):
    """复现 change_quantity 的减库存（写锁内）：409 低于未归还借出量 / ok。"""
    db = WriteSessionLocal()
    try:
        db.execute(text("BEGIN IMMEDIATE"))
        item = db.get(models.Item, item_id)
        used = _unreturned(db, item_id)
        current = item.quantity
        if hold:
            time.sleep(hold)
        if 0 < current + delta < used:
            db.rollback()
            return "409"
        item.quantity = current + delta
        db.commit()
        return "ok"
    finally:
        if db.in_transaction():
            db.rollback()
        db.close()


def _try_move(item_id, target_house_id, hold=0.0):
    """复现 move_item 的跨家庭移动闸（写锁内）：409 有活跃借单 / ok。"""
    db = WriteSessionLocal()
    try:
        db.execute(text("BEGIN IMMEDIATE"))
        item = db.get(models.Item, item_id)
        if hold:
            time.sleep(hold)
        if item.house_id != target_house_id:
            active = (
                db.query(models.ItemLoan.id)
                .filter(
                    models.ItemLoan.status == "active",
                    models.ItemLoan.item_id == item_id,
                )
                .first()
            )
            if active:
                db.rollback()
                return "409"
        item.house_id = target_house_id
        db.commit()
        return "ok"
    finally:
        if db.in_transaction():
            db.rollback()
        db.close()


def _setup(tag: str, quantity: int = 5):
    owner_h, owner_id = make_user(_tag(tag))
    house_a = new_house(owner_h, _tag("A"))
    house_b = new_house(owner_h, _tag("B"))
    room_a = new_space(owner_h, house_a, _tag("ra"))
    room_b = new_space(owner_h, house_b, _tag("rb"))
    item = new_item(owner_h, house_a, room_a, _tag("i"), quantity=quantity)
    return owner_h, owner_id, house_a, house_b, room_a, room_b, item


def _state(item_id):
    with WriteSessionLocal() as db:
        item = db.get(models.Item, item_id)
        return item.quantity, item.house_id, _unreturned(db, item_id)


def test_01_borrow_vs_decrement():
    """借出 4 与减库存 3 并发：不会同时成功，且库存永不低于未归还借出量。"""
    owner_h, owner_id, house_a, house_b, room_a, room_b, item = _setup("dec")
    a, b = _parallel(
        lambda: _try_borrow(item, house_a, 4, owner_id, hold=0.2),
        lambda: _try_dec(item, -3),
    )
    qty, _, used = _state(item)
    assert "ok" in (a, b), (a, b)  # 至少一方成功（不是双失败）
    assert not (a == "ok" and b == "ok"), (a, b)  # 不得双成功
    assert qty >= used, (qty, used)  # 不变量：库存 ≥ 未归还借出
    assert qty - used >= 0


def test_02_borrow_vs_cross_house_move():
    """借出 1 与跨家庭移动并发：不会同时成功，借单不会悬在源家庭。"""
    owner_h, owner_id, house_a, house_b, room_a, room_b, item = _setup("move")
    a, b = _parallel(
        lambda: _try_borrow(item, house_a, 1, owner_id, hold=0.2),
        lambda: _try_move(item, house_b),
    )
    qty, house_id, used = _state(item)
    assert not (a == "ok" and b == "ok"), (a, b)
    assert "ok" in (a, b), (a, b)
    if b == "ok":  # 移动成功 → 不得有活跃借单
        assert used == 0, used
    if a == "ok":  # 借出成功 → 物品必须仍在源家庭
        assert house_id == house_a, house_id
    assert qty >= used


def test_03_http_regression_after_write_dep_switch():
    """HTTP 层回归：三个端点改 get_db_write 后功能不变。"""
    owner_h, owner_id, house_a, house_b, room_a, room_b, item = _setup("http")
    r = client.post(f"/api/items/{item}/quantity", json={"delta": -2}, headers=owner_h)
    assert r.status_code == 200 and r.json()["quantity"] == 3, r.text
    r = client.post(f"/api/items/{item}/move", json={"space_id": room_a}, headers=owner_h)
    assert r.status_code == 200, r.text
    r = client.post(
        f"/api/spaces/{room_a}/move-house", json={"house_id": house_b}, headers=owner_h
    )
    assert r.status_code == 200, r.text
    r = client.get(f"/api/items/{item}", headers=owner_h)
    assert r.json()["house_id"] == house_b, r.text
