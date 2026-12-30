# -*- coding: utf-8 -*-
"""v1.11.7 D1=B 并发串行化回归（写事务 BEGIN IMMEDIATE）。

背景：FastAPI TestClient 单实例的多线程请求共用同一 portal event loop，且同步
SQLAlchemy 调用阻塞 loop，实际是**串行**执行——无法复现并发竞态。故并发用例
绕过 TestClient，用独立 WriteSessionLocal + BEGIN IMMEDIATE 在两个 OS 线程里
真实并发执行「读-判-写」，验证写锁把竞态串行化（同一测试库 SQLite 文件 + WAL，
写锁跨连接真实生效）。HTTP 层另留单线程回归，确认 4 个写端点接入 get_db_write
后功能不回归。
"""
import threading
import time
from concurrent.futures import ThreadPoolExecutor

from sqlalchemy import text

from app import models
from app.database import WriteSessionLocal
from app.timeutil import utc_now_naive
from tests.collab_helpers import add_member, client, make_user, new_house, new_item, new_space


def _setup(quantity=5):
    owner_h, owner_id = make_user("conc_owner")
    borrower_h, borrower_id = make_user("conc_borrower")
    house_id = new_house(owner_h, "并发家庭")
    add_member(house_id, borrower_id, "editor", "借用人")
    space_id = new_space(owner_h, house_id, "工具间")
    item_id = new_item(owner_h, house_id, space_id, "电钻", quantity=quantity)
    return {
        "owner_h": owner_h, "borrower_h": borrower_h, "borrower_id": borrower_id,
        "house_id": house_id, "item_id": item_id,
    }


def _parallel(fn_a, fn_b):
    """barrier 同步两个线程同时开跑，返回 (a_result, b_result)。"""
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


def _unreturned(db, item_id):
    return sum(
        l.quantity - l.returned_quantity
        for l in db.query(models.ItemLoan)
        .filter(models.ItemLoan.item_id == item_id, models.ItemLoan.status == "active")
        .all()
    )


def _try_borrow(item_id, house_id, borrower_id, loaned_by, qty, delay=0.0, hold=0.0):
    """复现 create_loan 的读-判-写（写锁内）；返回 (ok, available)。

    delay/hold 用于放大「读-判-写」窗口以真测竞态：B 延迟 delay 后启动，A 持锁
    hold 秒——无锁（DEFERRED）时 B 会在 A 提交前读到旧可用量而超借（对照脚本
    _probe_neg.py 已证明），有锁（BEGIN IMMEDIATE）时 B 的 BEGIN IMMEDIATE 阻塞
    至 A commit，B 读到最新值被正确拒绝。这才是测锁而非测时序。
    """
    if delay:
        time.sleep(delay)
    db = WriteSessionLocal()
    try:
        db.execute(text("BEGIN IMMEDIATE"))
        used = _unreturned(db, item_id)
        item = db.get(models.Item, item_id)
        available = item.quantity - used
        if hold:
            time.sleep(hold)  # 持锁放大窗口
        if qty > available:
            db.rollback()
            return False, available
        loan = models.ItemLoan(
            house_id=house_id, item_id=item_id, borrower_user_id=borrower_id,
            borrower_name_snapshot="借用人", quantity=qty, returned_quantity=0,
            loaned_at=utc_now_naive(), loaned_by=loaned_by, status="active",
        )
        db.add(loan)
        db.flush()
        db.add(models.LoanLine(
            loan_id=loan.id, item_id=item_id, quantity=qty,
            returned_quantity=0, status="active",
        ))
        db.commit()
        return True, available
    finally:
        if db.in_transaction():
            db.rollback()
        db.close()


def _try_return(line_id, loan_id, delay=0.0, hold=0.0):
    """复现 return_loan_line 的读-判-写（写锁内）；返回 ok/settled/inactive。delay/hold 含义同 _try_borrow。"""
    if delay:
        time.sleep(delay)
    db = WriteSessionLocal()
    try:
        db.execute(text("BEGIN IMMEDIATE"))
        line = db.get(models.LoanLine, line_id)
        loan = db.get(models.ItemLoan, loan_id)
        if hold:
            time.sleep(hold)  # 持锁放大窗口
        if loan.status != "active":
            db.rollback()
            return "inactive"
        remaining = line.quantity - line.returned_quantity
        if remaining < 1:
            db.rollback()
            return "settled"
        line.status = "returned"
        line.returned_quantity = line.quantity
        line.returned_at = utc_now_naive()
        lines = db.query(models.LoanLine).filter(models.LoanLine.loan_id == loan_id).all()
        loan.returned_quantity = sum(l.returned_quantity for l in lines)
        if all(l.quantity - l.returned_quantity < 1 for l in lines):
            loan.status = "returned"
            loan.returned_at = utc_now_naive()
        db.commit()
        return "ok"
    finally:
        if db.in_transaction():
            db.rollback()
        db.close()


def test_concurrent_borrow_no_overborrow():
    """quantity=5，两人并发各借 4（总需求 8>5）：写锁串行化后恰一单成功且不超借。"""
    d = _setup(quantity=5)
    # A 持锁放大窗口 0.3s；B 延迟 0.1s 启动（在 A 窗口内）。无锁会双借超借（_probe_neg 已证），
    # BEGIN IMMEDIATE 下 B 阻塞至 A commit 再读最新 → 恰一单成功。
    a, b = _parallel(
        lambda: _try_borrow(d["item_id"], d["house_id"], d["borrower_id"], d["borrower_id"], 4, hold=0.3),
        lambda: _try_borrow(d["item_id"], d["house_id"], d["borrower_id"], d["borrower_id"], 4, delay=0.1),
    )
    ok_count = (1 if a[0] else 0) + (1 if b[0] else 0)
    assert ok_count == 1, f"应恰一单成功（串行化），实际 a={a} b={b}"
    # 复核未归还总量 ≤ 在库
    db = WriteSessionLocal()
    try:
        db.execute(text("BEGIN IMMEDIATE"))
        used = _unreturned(db, d["item_id"])
        db.rollback()
    finally:
        db.close()
    assert used <= 5, f"超借！未归还={used}"


def test_concurrent_return_no_double_settle():
    """借 3 件，两人并发各还 3：写锁串行化后一次结清、另一次命中已结清。"""
    d = _setup(quantity=5)
    body = {"item_id": d["item_id"], "quantity": 3, "borrower_user_id": d["borrower_id"]}
    r = client.post(f"/api/houses/{d['house_id']}/loans", json=body, headers=d["owner_h"])
    assert r.status_code == 201, r.text
    loan_id = r.json()["id"]
    det = client.get(f"/api/houses/{d['house_id']}/loans/{loan_id}", headers=d["owner_h"]).json()
    line_id = det["lines"][0]["id"]

    a, b = _parallel(
        lambda: _try_return(line_id, loan_id, hold=0.3),
        lambda: _try_return(line_id, loan_id, delay=0.1),
    )
    # 恰一次结清（防重复结算）；另一次被防御性拒绝——inactive（主单已 returned，
    # 对应真实路由 _get_loan_or_404 的 400）或 settled（行已结清，对应行校验 400）。
    assert sum(1 for x in (a, b) if x == "ok") == 1, f"应恰一次结清，实际 {a}/{b}"
    rejected = b if a == "ok" else a
    assert rejected in ("inactive", "settled"), f"被拒结果异常：{rejected}"

    db = WriteSessionLocal()
    try:
        db.execute(text("BEGIN IMMEDIATE"))
        line = db.get(models.LoanLine, line_id)
        loan = db.get(models.ItemLoan, loan_id)
        assert line.returned_quantity == line.quantity, "归还量超行量（重复结算）！"
        assert loan.returned_quantity == 3, "主单汇总超总量！"
        assert loan.status == "returned", "主单未正确结清！"
        db.rollback()
    finally:
        db.close()


def test_http_write_endpoints_regression():
    """4 个写端点接入 get_db_write 后功能回归：借 / 延 / 取消 / 还全走通。"""
    d = _setup(quantity=5)
    body = {"item_id": d["item_id"], "quantity": 3, "borrower_user_id": d["borrower_id"]}
    r = client.post(f"/api/houses/{d['house_id']}/loans", json=body, headers=d["owner_h"])
    assert r.status_code == 201, r.text
    loan_id = r.json()["id"]
    det = client.get(f"/api/houses/{d['house_id']}/loans/{loan_id}", headers=d["owner_h"]).json()
    line_id = det["lines"][0]["id"]

    # 延期
    r = client.post(
        f"/api/houses/{d['house_id']}/loans/{loan_id}/extend",
        json={"due_date": "2027-01-31"}, headers=d["owner_h"],
    )
    assert r.status_code == 200, r.text

    # 取消（新建第二笔专测）
    body2 = {"item_id": d["item_id"], "quantity": 2, "borrower_user_id": d["borrower_id"]}
    r2 = client.post(f"/api/houses/{d['house_id']}/loans", json=body2, headers=d["owner_h"])
    assert r2.status_code == 201, r2.text
    r = client.post(
        f"/api/houses/{d['house_id']}/loans/{r2.json()['id']}/cancel",
        json={}, headers=d["owner_h"],
    )
    assert r.status_code == 200, r.text

    # 整行归还
    r = client.post(
        f"/api/houses/{d['house_id']}/loans/{loan_id}/return",
        json={"line_id": line_id, "quantity": 3, "result": "returned"},
        headers=d["owner_h"],
    )
    assert r.status_code == 200, r.text
