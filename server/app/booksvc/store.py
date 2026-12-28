"""SQLite cache. Every DB call runs in a worker thread via asyncio.to_thread."""

from __future__ import annotations

import asyncio
import json
import sqlite3
import time
from pathlib import Path
from typing import Any, Callable, TypeVar

T = TypeVar("T")

SCHEMA = """
CREATE TABLE IF NOT EXISTS meta(
  isbn TEXT PRIMARY KEY,
  payload TEXT NOT NULL,
  found INTEGER NOT NULL,
  fetched_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS quota(
  day TEXT PRIMARY KEY,
  n INTEGER NOT NULL
);
"""


def _connect(path: Path, *, init_wal: bool = False) -> sqlite3.Connection:
    """v1.13.13 第 11 项：WAL 是库级持久属性，只在首次初始化时设一次。

    旧实现每次短连接都重跑 `PRAGMA journal_mode=WAL`（每次都要拿库级写锁，
    并发查询时平白多一次争用）；后续连接只设 busy_timeout / synchronous。
    WAL can fail on SMB/NFS mounts; degrade silently instead of raising.
    """
    conn = sqlite3.connect(str(path), timeout=2)
    pragmas = ("busy_timeout=2000", "synchronous=NORMAL")
    if init_wal:
        pragmas = ("journal_mode=WAL",) + pragmas
    for pragma in pragmas:
        try:
            conn.execute(f"PRAGMA {pragma}")
        except sqlite3.Error:
            pass
    return conn


class BookStore:
    def __init__(self, db_path: Path):
        self.db_path = Path(db_path)
        self._wal_ready = False

    def _db(self, fn: Callable[[sqlite3.Connection], T], *, init_wal: bool = False) -> T:
        conn = _connect(self.db_path, init_wal=init_wal)
        try:
            return fn(conn)
        finally:
            conn.close()

    async def init_schema(self) -> None:
        # v1.13.13 第 11 项：建目录挪到工作线程（旧实现在事件循环里同步 mkdir），
        # WAL 只在首次初始化时设一次（_wal_ready 幂等：重复调用不重跑）
        await asyncio.to_thread(self.db_path.parent.mkdir, parents=True, exist_ok=True)

        def work(conn: sqlite3.Connection) -> None:
            conn.executescript(SCHEMA)
            conn.commit()

        await asyncio.to_thread(self._db, work, init_wal=not self._wal_ready)
        self._wal_ready = True

    async def get(self, key: str, ttl_found: int, ttl_miss: int) -> dict[str, Any] | None:
        """Return a fresh cached payload, or None when absent/expired."""

        def work(conn: sqlite3.Connection) -> dict[str, Any] | None:
            row = conn.execute(
                "SELECT payload, found, fetched_at FROM meta WHERE isbn=?", (key,)
            ).fetchone()
            if not row:
                return None
            payload, found, fetched_at = row
            ttl = ttl_found if found else ttl_miss
            if int(time.time()) - int(fetched_at) > ttl:
                return None
            try:
                return json.loads(payload)
            except (TypeError, ValueError):
                return None

        return await asyncio.to_thread(self._db, work)

    async def put(self, key: str, payload: dict[str, Any], found: bool) -> None:
        text = json.dumps(payload, ensure_ascii=False)

        def work(conn: sqlite3.Connection) -> None:
            conn.execute(
                "INSERT INTO meta(isbn,payload,found,fetched_at) VALUES(?,?,?,?) "
                "ON CONFLICT(isbn) DO UPDATE SET "
                "payload=excluded.payload, found=excluded.found, fetched_at=excluded.fetched_at",
                (key, text, int(bool(found)), int(time.time())),
            )
            conn.commit()

        await asyncio.to_thread(self._db, work)

    async def bump_quota(self, day: str) -> int:
        """Atomically increment and return today's request count."""

        def work(conn: sqlite3.Connection) -> int:
            row = conn.execute(
                "INSERT INTO quota(day,n) VALUES(?,1) "
                "ON CONFLICT(day) DO UPDATE SET n=n+1 RETURNING n",
                (day,),
            ).fetchone()
            conn.commit()
            return int(row[0]) if row else 1

        return await asyncio.to_thread(self._db, work)
