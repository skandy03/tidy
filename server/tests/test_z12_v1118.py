# -*- coding: utf-8 -*-
"""v1.11.8 批次一服务端回归：
B1 延期下限 tz 化 / B3 盘点写锁+幂等 / E1 删除联动写锁 / D2 家庭 AI 每日配额。

并发用例沿用 test_z9_loan_concurrency 的哲学：TestClient 单实例串行执行无法复现
竞态，故绕过 TestClient，用独立 WriteSessionLocal + BEGIN IMMEDIATE 在两个 OS 线程
真实并发执行「读-判-写」，验证写锁串行化（同一测试库 + WAL，锁跨连接真实生效）。
HTTP 层另留单线程回归，确认端点接入 get_db_write 后功能不回归。
"""
import json
import threading
import time
import uuid
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone

from sqlalchemy import text

from app import models
from app.database import SessionLocal, WriteSessionLocal
from app.routers import ai as ai_router
from app.routers.loans import _local_today
from app.services.loan_lifecycle import cancel_active_loans_for_item
from app.timeutil import utc_now_naive
from tests.collab_helpers import add_member, client as c_client, make_user, new_house, new_item, new_space
from tests.test_v190_ai import _FakeClient, _add_member, _config_payload, _house, _put_config, _register, _uid, client

# --------------------------------------------------------------------------- #
# 通用小工具
# --------------------------------------------------------------------------- #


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


def _new_loan(owner_h, house_id, item_id, qty, borrower_user_id, due_date="2027-01-31"):
    body = {
        "item_id": item_id, "quantity": qty,
        "borrower_user_id": borrower_user_id, "due_date": due_date,
    }
    r = client.post(f"/api/houses/{house_id}/loans", json=body, headers=owner_h)
    assert r.status_code == 201, r.text
    return r.json()["id"]


# --------------------------------------------------------------------------- #
# B1 延期日期下限 tz 化
# --------------------------------------------------------------------------- #


def test_extend_tz_offset_minutes_accepts_local_today():
    """东八区（tz=-480）用户把「本地今天」延到期：不再因 UTC 下限被 400。"""
    owner_h, owner_id = make_user("b1tz_owner")
    house_id = new_house(owner_h, "B1时区家庭")
    space_id = new_space(owner_h, house_id, "储物间")
    item_id = new_item(owner_h, house_id, space_id, "梯子", quantity=2)
    loan_id = _new_loan(owner_h, house_id, item_id, 1, owner_id)

    local_today = _local_today(-480)  # UTC+8 的「今天」
    r = client.post(
        f"/api/houses/{house_id}/loans/{loan_id}/extend",
        json={"due_date": local_today, "tz_offset_minutes": -480}, headers=owner_h,
    )
    assert r.status_code == 200, f"本地今天应可延期，实际 {r.status_code}: {r.text}"

    # 越界偏移 → 422（schema ge=-840 le=840）
    r = client.post(
        f"/api/houses/{house_id}/loans/{loan_id}/extend",
        json={"due_date": local_today, "tz_offset_minutes": -2000}, headers=owner_h,
    )
    assert r.status_code == 422, f"越界偏移应 422，实际 {r.status_code}"

    # 旧客户端缺省（不传 tz_offset_minutes）仍兼容：UTC 今天可延
    r = client.post(
        f"/api/houses/{house_id}/loans/{loan_id}/extend",
        json={"due_date": _local_today(0)}, headers=owner_h,
    )
    assert r.status_code == 200, f"缺省偏移应兼容（UTC 今天），实际 {r.status_code}: {r.text}"


# --------------------------------------------------------------------------- #
# B3 盘点并发：写锁串行化 + 唯一索引不炸
# --------------------------------------------------------------------------- #


def _inv_setup():
    owner_h, owner_id = make_user("b3inv_owner")
    house_id = new_house(owner_h, "B3盘点家庭")
    space_id = new_space(owner_h, house_id, "书房")
    item_id = new_item(owner_h, house_id, space_id, "鼠标", quantity=2)
    body = {"space_id": space_id, "title": "B3清点", "assignee_user_ids": [owner_id]}
    r = client.post(f"/api/houses/{house_id}/inventory/sessions", json=body, headers=owner_h)
    assert r.status_code == 201, r.text
    sess = r.json()
    mine = client.get(
        f"/api/houses/{house_id}/inventory/assignments/mine", headers=owner_h
    ).json()
    asg = next(a for a in mine if a["session_id"] == sess["id"])
    return owner_h, owner_id, house_id, asg, item_id


def _try_check(assignment, item_id, result, checked_by, delay=0.0, hold=0.0):
    """复现 check_item 的读-改-写（写锁内）。返回 True=成功（不抛 IntegrityError）。"""
    if delay:
        time.sleep(delay)
    db = WriteSessionLocal()
    try:
        db.execute(text("BEGIN IMMEDIATE"))
        chk = (
            db.query(models.InventoryCheck)
            .filter(
                models.InventoryCheck.assignment_id == assignment["id"],
                models.InventoryCheck.item_id == item_id,
            )
            .first()
        )
        if hold:
            time.sleep(hold)  # 持锁放大窗口
        now = utc_now_naive()
        if chk:
            chk.result = result
            chk.checked_by = checked_by
            chk.checked_at = now
        else:
            db.add(models.InventoryCheck(
                assignment_id=assignment["id"], session_id=assignment["session_id"],
                item_id=item_id, result=result, checked_by=checked_by, checked_at=now,
            ))
            db.flush()
        db.commit()
        return True
    finally:
        if db.in_transaction():
            db.rollback()
        db.close()


def test_concurrent_check_single_row_no_integrity_error():
    """两人并发确认同一 (assignment, item)：写锁串行化 → 双成功、单行、无 IntegrityError。"""
    owner_h, owner_id, house_id, asg, item_id = _inv_setup()
    a, b = _parallel(
        lambda: _try_check(asg, item_id, "present", owner_id, hold=0.3),
        lambda: _try_check(asg, item_id, "missing", owner_id, delay=0.1),
    )
    assert a is True and b is True, f"写锁下两笔都应成功（无唯一索引冲突），实际 a={a} b={b}"
    with SessionLocal() as db:
        rows = (
            db.query(models.InventoryCheck)
            .filter(
                models.InventoryCheck.assignment_id == asg["id"],
                models.InventoryCheck.item_id == item_id,
            )
            .all()
        )
        assert len(rows) == 1, f"应恰一行（幂等 upsert），实际 {len(rows)}"


def test_check_http_regression_still_works():
    """HTTP 层回归：check_item 接入 get_db_write 后功能不回归（重复确认以最后一次为准）。"""
    owner_h, owner_id, house_id, asg, item_id = _inv_setup()
    r1 = client.post(
        f"/api/houses/{house_id}/inventory/assignments/{asg['id']}/check",
        json={"item_id": item_id, "result": "present"}, headers=owner_h,
    )
    assert r1.status_code == 200, r1.text
    r2 = client.post(
        f"/api/houses/{house_id}/inventory/assignments/{asg['id']}/check",
        json={"item_id": item_id, "result": "missing"}, headers=owner_h,
    )
    assert r2.status_code == 200, r2.text
    assert r2.json()["result"] == "missing", "应以最后一次为准"


# --------------------------------------------------------------------------- #
# E1 删除联动写锁：删除 × 归还并发，returned 不被改回 cancelled
# --------------------------------------------------------------------------- #


def _try_delete(item_id, item_name, actor_id, reason, delay=0.0, hold=0.0):
    """复现 delete_item 物理删除分支的临界区（写锁内）：取消活跃借出 + 删物品。"""
    if delay:
        time.sleep(delay)
    db = WriteSessionLocal()
    try:
        db.execute(text("BEGIN IMMEDIATE"))
        item = db.get(models.Item, item_id)
        if hold:
            time.sleep(hold)  # 持锁放大窗口
        cancel_active_loans_for_item(db, item_id, item_name, actor_id, reason)
        db.delete(item)
        db.query(models.QuantityLog).filter(models.QuantityLog.item_id == item_id).delete()
        db.commit()
        return "deleted"
    finally:
        if db.in_transaction():
            db.rollback()
        db.close()


def _try_return(line_id, loan_id, delay=0.0, hold=0.0):
    """复现 return_loan_line 的读-判-写（写锁内）。"""
    if delay:
        time.sleep(delay)
    db = WriteSessionLocal()
    try:
        db.execute(text("BEGIN IMMEDIATE"))
        line = db.get(models.LoanLine, line_id)
        loan = db.get(models.ItemLoan, loan_id)
        if hold:
            time.sleep(hold)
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


def _e1_setup():
    owner_h, owner_id = make_user("e1del_owner")
    borrower_h, borrower_id = make_user("e1del_borrower")
    house_id = new_house(owner_h, "E1删除家庭")
    add_member(house_id, borrower_id, "editor", "借用人")
    space_id = new_space(owner_h, house_id, "工具间")
    item_id = new_item(owner_h, house_id, space_id, "角磨机", quantity=5)
    return owner_h, owner_id, borrower_id, house_id, item_id


def test_e1_return_then_delete_keeps_returned():
    """归还先提交、删除后到：写锁串行化 → 删除的联动取消读到已归还 → 不翻转，final=returned。"""
    owner_h, owner_id, borrower_id, house_id, item_id = _e1_setup()
    loan_id = _new_loan(owner_h, house_id, item_id, 3, borrower_id)
    det = client.get(f"/api/houses/{house_id}/loans/{loan_id}", headers=owner_h).json()
    line_id = det["lines"][0]["id"]

    # A=归还（持锁 0.3s 先提交），B=删除（延迟 0.1s，等在归还窗口后）
    a, b = _parallel(
        lambda: _try_return(line_id, loan_id, hold=0.3),
        lambda: _try_delete(item_id, "角磨机", owner_id, "物品已彻底删除", delay=0.1),
    )
    assert a == "ok", f"归还应先成功，实际 a={a}"
    assert b == "deleted", f"删除应成功，实际 b={b}"
    with SessionLocal() as db:
        loan = db.get(models.ItemLoan, loan_id)
        assert loan is not None, "删除不应销毁借单历史"
        assert loan.status == "returned", f"归还结果被删除联动翻转！实际 status={loan.status}"


def test_e1_delete_then_return_rejected_keeps_cancelled():
    """删除先提交（联动取消）、归还后到：写锁串行化 → 归还需被拒（inactive），final=cancelled。"""
    owner_h, owner_id, borrower_id, house_id, item_id = _e1_setup()
    loan_id = _new_loan(owner_h, house_id, item_id, 3, borrower_id)
    det = client.get(f"/api/houses/{house_id}/loans/{loan_id}", headers=owner_h).json()
    line_id = det["lines"][0]["id"]

    a, b = _parallel(
        lambda: _try_delete(item_id, "角磨机", owner_id, "物品已彻底删除", hold=0.3),
        lambda: _try_return(line_id, loan_id, delay=0.1),
    )
    assert a == "deleted", f"删除应先成功，实际 a={a}"
    assert b == "inactive", f"删除后归还应被拒（inactive），实际 b={b}"
    with SessionLocal() as db:
        loan = db.get(models.ItemLoan, loan_id)
        assert loan.status == "cancelled", f"删除联动应置 cancelled，实际 {loan.status}"


# --------------------------------------------------------------------------- #
# D2 家庭 AI 每日配额（表版）
# --------------------------------------------------------------------------- #


def _ai_setup(quota=None):
    owner_h, owner_tok = _register(f"d2q_{uuid.uuid4().hex[:8]}")
    house = _house(owner_h, f"D2配额家_{uuid.uuid4().hex[:6]}")
    payload = _config_payload()
    if quota is not None:
        payload["ai_daily_quota"] = quota
    r = _put_config(owner_h, house["id"], payload)
    assert r.status_code == 200, r.text
    return owner_h, owner_tok, house["id"]


def _proxy(house_id, owner_h, n=1):
    for _ in range(n):
        r = client.post("/api/ai/proxy", json={
            "house_id": house_id, "model": "deepseek-chat",
            "messages": [{"role": "user", "content": "hi"}],
        }, headers=owner_h)
        if r.status_code != 200:
            return r
    return r


def test_d2_quota_within_ok_and_used_counts(monkeypatch):
    monkeypatch.setattr(ai_router.httpx, "Client", _FakeClient)
    owner_h, owner_tok, house_id = _ai_setup(quota=3)
    r = _proxy(house_id, owner_h, 2)
    assert r.status_code == 200, r.text
    g = client.get(f"/api/houses/{house_id}/ai-config", headers=owner_h).json()
    assert g["ai_daily_quota"] == 3, "配额应回读"
    assert g["ai_daily_used"] == 2, f"成功 2 次应计 2，实际 {g['ai_daily_used']}"


def test_d2_quota_exceed_429(monkeypatch):
    monkeypatch.setattr(ai_router.httpx, "Client", _FakeClient)
    owner_h, owner_tok, house_id = _ai_setup(quota=1)
    r = _proxy(house_id, owner_h, 1)
    assert r.status_code == 200, r.text
    r = _proxy(house_id, owner_h, 1)
    assert r.status_code == 429, f"超限应 429，实际 {r.status_code}: {r.text}"
    assert "上限" in r.json()["detail"]


def test_d2_quota_cross_day_reset(monkeypatch):
    monkeypatch.setattr(ai_router.httpx, "Client", _FakeClient)
    owner_h, owner_tok, house_id = _ai_setup(quota=1)
    # 昨日已用满 → 今日不阻断（跨日自动清零）
    yesterday = (utc_now_naive() - timedelta(days=1)).date().isoformat()
    with SessionLocal() as db:
        db.add(models.AiDailyUsage(
            id=str(uuid.uuid4()), house_id=house_id, day=yesterday, used=1,
        ))
        db.commit()
    r = _proxy(house_id, owner_h, 1)
    assert r.status_code == 200, f"跨日应重置，实际 {r.status_code}: {r.text}"


def test_d2_quota_house_isolation(monkeypatch):
    monkeypatch.setattr(ai_router.httpx, "Client", _FakeClient)
    a_h, a_tok, a_house = _ai_setup(quota=1)
    b_h, b_tok, b_house = _ai_setup(quota=1)
    r = _proxy(a_house, a_h, 1)
    assert r.status_code == 200, r.text
    r = _proxy(a_house, a_h, 1)
    assert r.status_code == 429, "A 家超限应 429"
    # B 家不受 A 家用量影响
    r = _proxy(b_house, b_h, 1)
    assert r.status_code == 200, f"B 家应不受 A 家影响，实际 {r.status_code}: {r.text}"


def test_d2_quota_self_set_zero_unlimited(monkeypatch):
    monkeypatch.setattr(ai_router.httpx, "Client", _FakeClient)
    owner_h, owner_tok, house_id = _ai_setup(quota=1)
    r = _proxy(house_id, owner_h, 1)
    assert r.status_code == 200, r.text
    # 屋主把上限改 0（不限）→ 立即可用
    payload = _config_payload()
    payload["ai_daily_quota"] = 0
    r = _put_config(owner_h, house_id, payload)
    assert r.status_code == 200, r.text
    g = client.get(f"/api/houses/{house_id}/ai-config", headers=owner_h).json()
    assert g["ai_daily_quota"] == 0, "自填 0 应回读"
    r = _proxy(house_id, owner_h, 1)
    assert r.status_code == 200, f"配额 0=不限，应可用，实际 {r.status_code}: {r.text}"


def test_d2_quota_owner_write_viewer_read_only():
    """配额读写权限：屋主写；viewer 读（能见 ai_daily_quota/ai_daily_used），写 403。"""
    owner_h, owner_tok = _register(f"d2perm_{uuid.uuid4().hex[:8]}")
    viewer_h, viewer_tok = _register(f"d2permv_{uuid.uuid4().hex[:8]}")
    house = _house(owner_h, f"D2权限家_{uuid.uuid4().hex[:6]}")
    _add_member(house["id"], _uid(viewer_tok), "viewer")
    payload = _config_payload()
    payload["ai_daily_quota"] = 5
    r = _put_config(owner_h, house["id"], payload)
    assert r.status_code == 200, r.text
    # viewer 读
    g = client.get(f"/api/houses/{house['id']}/ai-config", headers=viewer_h).json()
    assert g["ai_daily_quota"] == 5
    assert "ai_daily_used" in g
    # viewer 写 403
    r = _put_config(viewer_h, house["id"], payload)
    assert r.status_code == 403, r.text
