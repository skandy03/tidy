# -*- coding: utf-8 -*-
"""v1.13.13 第 6 项（F1/A3）：20 线程并发写竞争与 503 映射。

背景：多人同时借出 / 改量 / 挪物品时，SQLite 写锁等待超 busy_timeout 后
`OperationalError: database is locked` 曾被映射成 409（偶发 500）。本版统一为
`503 服务繁忙，请稍后重试` + `Retry-After: 2`（deps.get_db_write 与
main._unhandled_exception_handler 同口径），客户端不自动重试（B4）。

为什么不用 TestClient：单实例多线程共用同一 portal event loop，同步 SQLAlchemy
调用阻塞 loop，实际是串行执行（见 test_z9 说明），测不出并发写竞争。故这里起一个
真实 uvicorn 线程，20 个线程用 httpx 真并发打三类写端点（借出 / 改量 / 移动）。
"""
import socket
import sqlite3
import threading
import time
from concurrent.futures import ThreadPoolExecutor

import httpx
import pytest
import uvicorn
from fastapi import HTTPException
from sqlalchemy.exc import OperationalError

from app import deps
from app.database import DB_PATH
from app.main import app
from tests.collab_helpers import add_member, make_user, new_house, new_item, new_space

ALLOWED = (200, 201, 409, 503)


def test_00_pool_sizing_fits_documented_concurrency():
    """20 并发写请求每请求占 3 条连接（读 2 + 写 1），池上限必须容得下。

    读引擎需 2×20=40，写引擎需 1×20=20；否则请求会在 checkout 处排队到
    pool_timeout，客户端先超时（实测默认 15 连池在 16 并发即死锁式挂起）。
    """
    from app.database import DB_MAX_OVERFLOW, DB_POOL_SIZE, engine, write_engine

    cap = DB_POOL_SIZE + DB_MAX_OVERFLOW
    assert cap >= 40, f"读引擎池上限 {cap} 不足以承载 20 并发（需 40）"
    assert cap >= 20, f"写引擎池上限 {cap} 不足以承载 20 并发（需 20）"
    assert engine.pool.size() == DB_POOL_SIZE
    assert write_engine.pool.size() == DB_POOL_SIZE
    assert engine.pool._max_overflow == DB_MAX_OVERFLOW
    assert write_engine.pool._max_overflow == DB_MAX_OVERFLOW


# ---------------------------------------------------------------- 503 映射（单元级）

class _FakeSession:
    def __init__(self, exc):
        self._exc = exc
        self.closed = False

    def execute(self, stmt):
        raise self._exc

    def in_transaction(self):
        return False

    def rollback(self):
        pass

    def close(self):
        self.closed = True


def test_01_get_db_write_maps_locked_to_503_with_retry_after(monkeypatch):
    sess = _FakeSession(
        OperationalError("BEGIN IMMEDIATE", {}, sqlite3.OperationalError("database is locked"))
    )
    monkeypatch.setattr(deps, "WriteSessionLocal", lambda: sess)
    gen = deps.get_db_write()
    with pytest.raises(HTTPException) as ei:
        next(gen)
    assert ei.value.status_code == 503
    assert ei.value.detail == "服务繁忙，请稍后重试"
    assert ei.value.headers.get("Retry-After") == "2"
    assert sess.closed, "依赖 finally 必须关闭会话"


def test_01c_get_db_write_pool_timeout_maps_to_503(monkeypatch):
    """连接池等待超时（并发突发借空池）同样 503 + Retry-After，不得裸奔 500。"""
    from sqlalchemy.exc import TimeoutError as PoolTimeoutError

    sess = _FakeSession(
        PoolTimeoutError(
            "QueuePool limit of size 20 overflow 20 reached, connection timed out, timeout 10.00",
            code="3o7r",
        )
    )
    monkeypatch.setattr(deps, "WriteSessionLocal", lambda: sess)
    with pytest.raises(HTTPException) as ei:
        next(deps.get_db_write())
    assert ei.value.status_code == 503
    assert ei.value.detail == "服务繁忙，请稍后重试"
    assert ei.value.headers.get("Retry-After") == "2"
    assert sess.closed


def test_01b_get_db_write_readonly_is_not_masked_as_busy(monkeypatch):
    """只读库的 OperationalError 不得被繁忙分支吞掉（交由全局处理器判 503 不可写）。"""
    sess = _FakeSession(
        OperationalError(
            "BEGIN IMMEDIATE", {}, sqlite3.OperationalError("attempt to write a readonly database")
        )
    )
    monkeypatch.setattr(deps, "WriteSessionLocal", lambda: sess)
    with pytest.raises(OperationalError):
        next(deps.get_db_write())


# ---------------------------------------------------------------- 真实并发服务

def _free_port() -> int:
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


class _ServerThread(threading.Thread):
    def __init__(self, port: int):
        super().__init__(daemon=True)
        self.server = uvicorn.Server(
            uvicorn.Config(app, host="127.0.0.1", port=port, lifespan="off", log_level="warning")
        )

    def run(self):
        self.server.run()

    def wait_ready(self, timeout: float = 10.0):
        deadline = time.time() + timeout
        while time.time() < deadline:
            if self.server.started:
                return
            time.sleep(0.05)
        raise RuntimeError("uvicorn 未在限定时间内就绪")

    def stop(self):
        self.server.should_exit = True
        self.join(timeout=5)


@pytest.fixture(scope="module")
def live_base():
    t = _ServerThread(_free_port())
    t.start()
    t.wait_ready()
    yield f"http://127.0.0.1:{t.server.config.port}"
    t.stop()


def _setup():
    owner_h, _ = make_user("z74_owner")
    _, borrower_id = make_user("z74_borrower")
    house_id = new_house(owner_h, "并发写家庭")
    add_member(house_id, borrower_id, "editor", "并发借用人")
    space_a = new_space(owner_h, house_id, "并发A区")
    space_b = new_space(owner_h, house_id, "并发B区")
    return {
        "owner_h": owner_h,
        "borrower_id": borrower_id,
        "house_id": house_id,
        "space_a": space_a,
        "space_b": space_b,
        "borrow_item": new_item(owner_h, house_id, space_a, "并发借出物", quantity=50),
        "qty_item": new_item(owner_h, house_id, space_a, "并发改量物", quantity=10),
        "move_item": new_item(owner_h, house_id, space_a, "并发移动物", quantity=1),
    }


def _make_worker(base: str, d: dict):
    """20 个 worker：i%3==0 借出(7)、i%3==1 改量(7)、i%3==2 移动(6)。"""
    def work(i: int):
        if i % 3 == 0:
            return httpx.post(
                f"{base}/api/houses/{d['house_id']}/loans",
                json={"item_id": d["borrow_item"], "quantity": 1,
                      "borrower_user_id": d["borrower_id"]},
                headers=d["owner_h"], timeout=30.0,
            )
        if i % 3 == 1:
            return httpx.post(
                f"{base}/api/items/{d['qty_item']}/quantity",
                json={"delta": 1, "source": "manual"},
                headers=d["owner_h"], timeout=30.0,
            )
        target = d["space_b"] if (i // 3) % 2 == 0 else d["space_a"]
        return httpx.post(
            f"{base}/api/items/{d['move_item']}/move",
            json={"space_id": target},
            headers=d["owner_h"], timeout=30.0,
        )
    return work


def test_02_20_threads_three_write_endpoints_no_500(live_base):
    """20 线程同时打借出 / 改量 / 移动：零 500，状态只允许 2xx / 409 / 503。"""
    d = _setup()
    work = _make_worker(live_base, d)
    barrier = threading.Barrier(20)

    def run(i: int):
        barrier.wait(timeout=15)
        return work(i)

    with ThreadPoolExecutor(max_workers=20) as ex:
        res = list(ex.map(run, range(20)))

    codes = [r.status_code for r in res]
    assert all(c in ALLOWED for c in codes), f"出现非预期状态: {codes}"
    for r in res:
        if r.status_code == 503:
            assert r.headers.get("Retry-After") == "2", r.text

    # 并发后账实不变量：借出总量 ≤ 在库数量；改量每次 +1 都落库
    from app.database import SessionLocal
    from app import models
    with SessionLocal() as db:
        active = db.query(models.ItemLoan).filter(
            models.ItemLoan.item_id == d["borrow_item"],
            models.ItemLoan.status == "active",
        ).all()
        assert sum(l.quantity for l in active) <= 50
        qty_item = db.get(models.Item, d["qty_item"])
        assert qty_item.quantity == 10 + sum(
            1 for r in res
            if r.request.url.path.endswith(f"/items/{d['qty_item']}/quantity")
            and r.status_code == 200
        )


def test_03_locked_db_503_then_retry_converges(live_base):
    """外部连接持排他写锁 > busy_timeout：20 并发全部 503 + Retry-After；释放后重试全收敛。"""
    d = _setup()
    work = _make_worker(live_base, d)

    hold = threading.Event()
    release = threading.Event()

    def locker():
        c = sqlite3.connect(str(DB_PATH), timeout=30, isolation_level=None)
        try:
            c.execute("BEGIN EXCLUSIVE")
            hold.set()
            release.wait(30)
            c.execute("ROLLBACK")
        finally:
            c.close()

    t = threading.Thread(target=locker, daemon=True)
    t.start()
    assert hold.wait(10), "未能取得排他写锁"
    try:
        t0 = time.time()
        with ThreadPoolExecutor(max_workers=20) as ex:
            res = list(ex.map(work, range(20)))
        elapsed = time.time() - t0
    finally:
        release.set()
        t.join(timeout=10)

    codes = [r.status_code for r in res]
    assert codes == [503] * 20, f"锁等待超时应全部 503，实际 {codes}"
    assert all(r.headers.get("Retry-After") == "2" for r in res)
    assert all("服务繁忙" in r.text for r in res)
    assert elapsed >= 4.0, f"未走到 busy_timeout（5s）等待，elapsed={elapsed:.2f}s"

    # 释放锁后同批请求重试：全部收敛为成功（2xx）
    with ThreadPoolExecutor(max_workers=20) as ex:
        res2 = list(ex.map(work, range(20)))
    codes2 = [r.status_code for r in res2]
    assert all(c in (200, 201, 409) for c in codes2), f"重试未收敛: {codes2}"
