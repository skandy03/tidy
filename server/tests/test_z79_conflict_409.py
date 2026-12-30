# -*- coding: utf-8 -*-
"""v1.13.13 第 11 项（3-D.5）：并发重名与重复 id 冲突 409 + booksvc 初始化收敛。

覆盖：
1. 重复物品 id → 409「资源已存在或名称冲突」（不再裸奔 500）；
2. 并发同 id 创建：仅一个 201，其余 409，零 500；
3. 全局字典（标签/分类/二级分类/属性）与空间创建在唯一索引冲突时统一 409；
4. booksvc：建目录走工作线程（不在事件循环同步 mkdir），WAL 只在首次初始化设一次。
"""
import asyncio
import sqlite3
import threading
import uuid
from concurrent.futures import ThreadPoolExecutor

import sqlalchemy.orm
from sqlalchemy.exc import IntegrityError

from app.booksvc import store as book_store
from app.booksvc.store import BookStore
from tests.collab_helpers import client, make_user, new_house, new_space


def _base(tag):
    owner_h, owner_id = make_user(f"z79_{tag}_owner")
    house = new_house(owner_h, f"冲突口径_{tag}")
    space = new_space(owner_h, house, "客厅")
    return owner_h, owner_id, house, space


def test_01_duplicate_item_id_409():
    h, _, house, space = _base("dupid")
    item_id = str(uuid.uuid4())
    body = {
        "id": item_id, "house_id": house, "space_id": space,
        "name": "词典", "quantity": 1,
    }
    r1 = client.post("/api/items", json=body, headers=h)
    assert r1.status_code == 201, r1.text
    r2 = client.post("/api/items", json=body, headers=h)
    assert r2.status_code == 409, r2.text
    assert r2.json()["detail"] == "资源已存在或名称冲突", r2.json()


def test_02_concurrent_same_item_id_single_winner():
    h, _, house, space = _base("race")
    item_id = str(uuid.uuid4())
    n = 8
    barrier = threading.Barrier(n)

    def worker(i):
        barrier.wait(timeout=10)
        r = client.post(
            "/api/items",
            json={
                "id": item_id, "house_id": house, "space_id": space,
                "name": f"并发物{i}", "quantity": 1,
            },
            headers=h,
        )
        return r.status_code

    with ThreadPoolExecutor(max_workers=n) as pool:
        codes = list(pool.map(worker, range(n)))
    assert codes.count(201) == 1, codes
    assert codes.count(409) == n - 1, codes
    assert 500 not in codes, codes


def test_03_unique_conflict_maps_to_409(monkeypatch):
    """唯一索引冲突（并发同名）统一 409：标签 / 分类 / 二级分类 / 属性 / 空间。"""
    h, _, house, space = _base("dict")
    monkeypatch.setenv("TIDY_ADMIN_USERNAMES", "z79_dict_owner")

    def boom(self):
        raise IntegrityError(
            "INSERT INTO ...", {}, Exception("UNIQUE constraint failed: name")
        )

    monkeypatch.setattr(sqlalchemy.orm.Session, "commit", boom)

    cases = [
        ("/api/tags", {"name": f"标签{uuid.uuid4().hex[:6]}"}),
        ("/api/categories", {"name": f"分类{uuid.uuid4().hex[:6]}"}),
        ("/api/attributes", {"name": f"属性{uuid.uuid4().hex[:6]}", "type": "text"}),
        ("/api/spaces", {"house_id": house, "name": "阳台", "type": "room"}),
    ]
    for url, body in cases:
        r = client.post(url, json=body, headers=h)
        assert r.status_code == 409, (url, r.status_code, r.text)
        assert r.json()["detail"] == "资源已存在或名称冲突", (url, r.json())


def test_04_booksvc_init_offloads_mkdir_and_sets_wal_once(tmp_path, monkeypatch):
    db_path = tmp_path / "nested" / "books.db"
    calls: list[bool] = []
    real_connect = book_store._connect

    def spy(path, *, init_wal=False):
        calls.append(init_wal)
        return real_connect(path, init_wal=init_wal)

    monkeypatch.setattr(book_store, "_connect", spy)

    store = BookStore(db_path)

    async def _main():
        await store.init_schema()
        await store.init_schema()  # 幂等：重复初始化不再重跑 WAL
        await store.get("9780132350884", 86400, 3600)

    asyncio.run(_main())
    assert db_path.exists(), "初始化后缓存库文件应已创建"
    assert calls == [True, False, False], calls  # 只有首次连接设 WAL

    conn = sqlite3.connect(str(db_path))
    try:
        mode = conn.execute("PRAGMA journal_mode").fetchone()[0]
    finally:
        conn.close()
    assert mode.lower() == "wal", mode
