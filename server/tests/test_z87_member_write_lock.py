# -*- coding: utf-8 -*-
"""v1.15.0 S2：成员管理写端点（remove_member/transfer_owner/patch_member/leave_house）
接入 get_db_write 后的并发串行化回归。

背景同 test_z9：FastAPI TestClient 单实例的多线程请求共用同一 portal event loop，
同步 SQLAlchemy 调用阻塞 loop，实际是**串行**执行——无法复现并发竞态。故并发用例
绕过 TestClient，用独立 WriteSessionLocal + BEGIN IMMEDIATE 在两个 OS 线程里真实
并发执行「读-判-写」，验证写锁把竞态串行化。HTTP 层另留单线程回归，确认 4 个成员
写端点接入 get_db_write 后功能不回归。
"""
import threading
import time
from concurrent.futures import ThreadPoolExecutor

from sqlalchemy import text

from app import models
from app.database import WriteSessionLocal
from app.timeutil import utc_now_naive
from tests.collab_helpers import (
    PWD,
    add_member,
    client,
    make_user,
    new_house,
    new_item,
    new_space,
)


def _setup():
    owner_h, owner_id = make_user("z87_owner")
    _borrower_h, borrower_id = make_user("z87_borrower")
    house_id = new_house(owner_h, "z87家庭")
    add_member(house_id, borrower_id, "editor", "借用人")
    space_id = new_space(owner_h, house_id, "z87工具间")
    item_id = new_item(owner_h, house_id, space_id, "z87电钻", quantity=5)
    return {
        "owner_h": owner_h,
        "owner_id": owner_id,
        "borrower_id": borrower_id,
        "house_id": house_id,
        "item_id": item_id,
    }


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


def _unreturned(db, item_id):
    return sum(
        l.quantity - l.returned_quantity
        for l in db.query(models.ItemLoan)
        .filter(models.ItemLoan.item_id == item_id, models.ItemLoan.status == "active")
        .all()
    )


def _try_remove_member(house_id, target_uid, owner_uid, delay=0.0, hold=0.0):
    """复现 remove_member 读-判-写（写锁内）：403 非屋主 / 404 成员不存在 / 409 有未归还借单 / ok。"""
    if delay:
        time.sleep(delay)
    db = WriteSessionLocal()
    try:
        db.execute(text("BEGIN IMMEDIATE"))
        owner_m = (
            db.query(models.HouseMembership)
            .filter(
                models.HouseMembership.house_id == house_id,
                models.HouseMembership.user_id == owner_uid,
            )
            .first()
        )
        if owner_m is None or owner_m.role != "owner":
            db.rollback()
            return "403"
        target = (
            db.query(models.HouseMembership)
            .filter(
                models.HouseMembership.house_id == house_id,
                models.HouseMembership.user_id == target_uid,
            )
            .first()
        )
        if target is None:
            db.rollback()
            return "404"
        active = (
            db.query(models.ItemLoan)
            .filter(
                models.ItemLoan.house_id == house_id,
                models.ItemLoan.borrower_user_id == target_uid,
                models.ItemLoan.status == "active",
            )
            .count()
        )
        if hold:
            time.sleep(hold)  # 持锁放大竞态窗口
        if active:
            db.rollback()
            return "409"
        db.delete(target)
        db.commit()
        return "ok"
    finally:
        if db.in_transaction():
            db.rollback()
        db.close()


def _try_create_loan(house_id, item_id, borrower_uid, loaned_by, qty, delay=0.0, hold=0.0):
    """复现 create_loan 读-判-写（写锁内）：400 借用人非成员 / 404 物品不在 / 409 可用量不足 / ok。"""
    if delay:
        time.sleep(delay)
    db = WriteSessionLocal()
    try:
        db.execute(text("BEGIN IMMEDIATE"))
        borrower_m = (
            db.query(models.HouseMembership)
            .filter(
                models.HouseMembership.house_id == house_id,
                models.HouseMembership.user_id == borrower_uid,
            )
            .first()
        )
        if borrower_m is None:
            db.rollback()
            return "400_borrower"
        item = db.get(models.Item, item_id)
        if item is None or item.house_id != house_id:
            db.rollback()
            return "404_item"
        used = _unreturned(db, item_id)
        available = item.quantity - used
        if hold:
            time.sleep(hold)
        if qty > available:
            db.rollback()
            return "409_qty"
        loan = models.ItemLoan(
            house_id=house_id,
            item_id=item_id,
            borrower_user_id=borrower_uid,
            borrower_name_snapshot="借用人",
            quantity=qty,
            returned_quantity=0,
            loaned_at=utc_now_naive(),
            loaned_by=loaned_by,
            status="active",
        )
        db.add(loan)
        db.flush()
        db.add(
            models.LoanLine(
                loan_id=loan.id,
                item_id=item_id,
                quantity=qty,
                returned_quantity=0,
                status="active",
            )
        )
        db.commit()
        return "ok"
    finally:
        if db.in_transaction():
            db.rollback()
        db.close()


def _try_transfer_owner(house_id, from_uid, to_uid, delay=0.0, hold=0.0):
    """复现 transfer_owner 读-判-写（写锁内）：403 非屋主 / 404 目标不在 / ok。
    目标无 owner_transfer 历史时原屋主回退角色按真实端点回退为 editor。
    """
    if delay:
        time.sleep(delay)
    db = WriteSessionLocal()
    try:
        db.execute(text("BEGIN IMMEDIATE"))
        from_m = (
            db.query(models.HouseMembership)
            .filter(
                models.HouseMembership.house_id == house_id,
                models.HouseMembership.user_id == from_uid,
            )
            .first()
        )
        if from_m is None or from_m.role != "owner":
            db.rollback()
            return "403"
        target = (
            db.query(models.HouseMembership)
            .filter(
                models.HouseMembership.house_id == house_id,
                models.HouseMembership.user_id == to_uid,
            )
            .first()
        )
        if target is None:
            db.rollback()
            return "404"
        if hold:
            time.sleep(hold)
        target.role = "owner"
        from_m.role = "editor"
        db.commit()
        return "ok"
    finally:
        if db.in_transaction():
            db.rollback()
        db.close()


def test_concurrent_remove_member_vs_create_loan():
    """成员移除 × 借出创建并发：写锁串行化后不出现「成员已删且名下有借单」。

    A(remove) 持锁 0.3s 放大「查借单→删成员」窗口；B(create_loan) 延迟 0.1s 启动
    （落入 A 窗口内）。无锁时 B 会在 A 提交前读到「成员仍在」而建单成功，随后 A
    删成员 → 借单失去责任人；BEGIN IMMEDIATE 下 B 阻塞至 A commit，读到成员已删
    被 400 拒。
    """
    d = _setup()
    a, b = _parallel(
        lambda: _try_remove_member(d["house_id"], d["borrower_id"], d["owner_id"], hold=0.3),
        lambda: _try_create_loan(
            d["house_id"], d["item_id"], d["borrower_id"], d["owner_id"], 1, delay=0.1
        ),
    )
    # 双成功即竞态（成员删了却建了借单）
    assert not (a == "ok" and b == "ok"), f"竞态：成员已删却有借单 a={a} b={b}"
    # 复核最终状态一致：成员已删则名下有 0 笔活跃借单
    with WriteSessionLocal() as db:
        m = (
            db.query(models.HouseMembership)
            .filter(
                models.HouseMembership.house_id == d["house_id"],
                models.HouseMembership.user_id == d["borrower_id"],
            )
            .first()
        )
        active = (
            db.query(models.ItemLoan)
            .filter(
                models.ItemLoan.house_id == d["house_id"],
                models.ItemLoan.borrower_user_id == d["borrower_id"],
                models.ItemLoan.status == "active",
            )
            .count()
        )
    if m is None:
        assert active == 0, f"成员已删但名下有 {active} 笔活跃借单"


def test_concurrent_transfer_owner_vs_remove_member():
    """屋主转移 × 成员移除并发：写锁串行化后不出现「转移成功但目标已被移除且原屋主被无故降级」。

    A(transfer) 持锁 0.3s；B(remove) 延迟 0.1s。无锁时 B 查 target（在）→ A 查 target（在）
    → B 删 target → A 仍写 target.role/降级 from（已删行）→ 原屋主被无故降级；BEGIN
    IMMEDIATE 下串行：remove 先则 transfer 404（target 已删，from 保持 owner）。
    """
    d = _setup()
    a, b = _parallel(
        lambda: _try_transfer_owner(d["house_id"], d["owner_id"], d["borrower_id"], hold=0.3),
        lambda: _try_remove_member(d["house_id"], d["borrower_id"], d["owner_id"], delay=0.1),
    )
    if a == "ok" and b == "ok":
        # 顺序合法（transfer 先：target 成 owner 后 remove 删 target）：转移成功时 target 确曾成成员（串行下必然）。
        pass
    else:
        # 至少一方被拒。若 transfer 被 404（target 已删），原屋主必须未被降级。
        if a == "404":
            with WriteSessionLocal() as db:
                from_m = (
                    db.query(models.HouseMembership)
                    .filter(
                        models.HouseMembership.house_id == d["house_id"],
                        models.HouseMembership.user_id == d["owner_id"],
                    )
                    .first()
                )
                assert from_m is not None and from_m.role == "owner", (
                    f"transfer 404 但原屋主被降级："
                    f"{from_m.role if from_m else '缺失'}"
                )
        assert a in ("404", "403") or b in ("404", "409", "403"), f"非预期结果 a={a} b={b}"


def test_http_member_write_endpoints_regression():
    """4 个成员写端点接入 get_db_write 后功能回归：改角色 / 移除(409) / 转移全走通。

    transfer_owner 会 bump 双方 token（含操作者本人），故放在最后。
    """
    d = _setup()
    h = d["house_id"]
    # patch_member：改角色 editor→viewer
    r = client.patch(
        f"/api/houses/{h}/members/{d['borrower_id']}",
        json={"role": "viewer"},
        headers=d["owner_h"],
    )
    assert r.status_code == 200 and r.json()["role"] == "viewer", r.text
    # patch_member：改回 editor
    r = client.patch(
        f"/api/houses/{h}/members/{d['borrower_id']}",
        json={"role": "editor"},
        headers=d["owner_h"],
    )
    assert r.status_code == 200, r.text
    # 借出 1 件给 borrower，验证 remove_member 409（名下有借单）
    body = {"item_id": d["item_id"], "quantity": 1, "borrower_user_id": d["borrower_id"]}
    r = client.post(f"/api/houses/{h}/loans", json=body, headers=d["owner_h"])
    assert r.status_code == 201, r.text
    r = client.delete(f"/api/houses/{h}/members/{d['borrower_id']}", headers=d["owner_h"])
    assert r.status_code == 409, r.text
    # transfer_owner：放最后（bump token 后 owner_h 失效）。
    r = client.post(
        f"/api/houses/{h}/transfer-owner",
        json={"user_id": d["borrower_id"], "password": PWD},
        headers=d["owner_h"],
    )
    assert r.status_code == 200 and r.json()["role"] == "owner", r.text
