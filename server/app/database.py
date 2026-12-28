"""数据库引擎与会话。

数据目录由 TIDY_DATA_DIR 环境变量决定（Docker 内为 /app/data，挂载 NAS 卷）。
本地开发默认 ./data（相对于 server/ 运行目录）。
"""
import os
from pathlib import Path

from sqlalchemy import create_engine, event
from sqlalchemy.orm import DeclarativeBase, sessionmaker

DATA_DIR = Path(os.environ.get("TIDY_DATA_DIR", str(Path(__file__).resolve().parent.parent / "data")))

IMAGES_DIR = DATA_DIR / "images"    # 原图 <uuid>.webp（兼容历史 .jpg）
MEDIUM_DIR = DATA_DIR / "medium"    # 1080px webp 详情
THUMBS_DIR = DATA_DIR / "thumbs"    # 200px webp 列表
DOCUMENTS_DIR = DATA_DIR / "documents"  # v10 物品文档附件（原样直存）
DB_PATH = DATA_DIR / "tidy.db"

DATA_DIR.mkdir(parents=True, exist_ok=True)
IMAGES_DIR.mkdir(parents=True, exist_ok=True)
MEDIUM_DIR.mkdir(parents=True, exist_ok=True)
THUMBS_DIR.mkdir(parents=True, exist_ok=True)
DOCUMENTS_DIR.mkdir(parents=True, exist_ok=True)

DB_URL = f"sqlite:///{DB_PATH}"

# v1.13.13 第 6 项：并发写压测（20 线程）实测每请求同时占用 3 条连接——
# 读引擎 2 条（get_current_user 的 get_db + activity.log_activity 的独立 Session）
# 与写引擎 1 条（get_db_write）。默认 QueuePool（pool_size=5 + max_overflow=10）
# 在 16 并发即被借空：15 个线程各持 2 条读连接再向写引擎要连接，池耗尽后全部卡在
# checkout 直到 pool_timeout（默认 30s），客户端先超时——表现为「全部 ReadTimeout」
# 而不是 503。故显式放大到读引擎 40 / 写引擎 20，并缩短 pool_timeout 使极端突发
# 快速失败为 503（deps/main 把池等待超时映射为「服务繁忙，请稍后重试」+ Retry-After）。
DB_POOL_SIZE = 20
DB_MAX_OVERFLOW = 20          # 每引擎上限 40（读引擎需 2×20，写引擎需 1×20）
DB_POOL_TIMEOUT = 10.0        # 池等待超时（秒），远小于客户端 30s 超时

engine = create_engine(
    DB_URL,
    connect_args={"check_same_thread": False},
    pool_size=DB_POOL_SIZE,
    max_overflow=DB_MAX_OVERFLOW,
    pool_timeout=DB_POOL_TIMEOUT,
)


@event.listens_for(engine, "connect")
def _set_sqlite_pragma(dbapi_connection, connection_record):
    cursor = dbapi_connection.cursor()
    cursor.execute("PRAGMA journal_mode=WAL")
    cursor.execute("PRAGMA foreign_keys=ON")
    cursor.execute("PRAGMA busy_timeout=5000")
    cursor.close()


SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)

# v1.11.7 D1=B：借出/归还/延期/取消的写事务专用引擎。
# SQLite（pysqlite）默认 DEFERRED 隔离级别在**首次写**才升级拿锁，两个并发
# 「读-判-写」各先读后写、写时锁等待超时仍可能基于旧快照超借/重复结算，无法
# 串行化读后写竞态。故此处用 autocommit（isolation_level=None）+ 读前显式
# `BEGIN IMMEDIATE`（见 deps.get_db_write），保证整段读-改-写同处一个写事务、
# 读前即持 RESERVED 锁。写引擎与读引擎同库、同 WAL/busy_timeout/foreign_keys。
write_engine = create_engine(
    DB_URL,
    connect_args={"check_same_thread": False, "isolation_level": None},
    pool_size=DB_POOL_SIZE,
    max_overflow=DB_MAX_OVERFLOW,
    pool_timeout=DB_POOL_TIMEOUT,
)


@event.listens_for(write_engine, "connect")
def _set_write_sqlite_pragma(dbapi_connection, connection_record):
    cursor = dbapi_connection.cursor()
    cursor.execute("PRAGMA journal_mode=WAL")
    cursor.execute("PRAGMA foreign_keys=ON")
    cursor.execute("PRAGMA busy_timeout=5000")
    cursor.close()


WriteSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=write_engine)


class Base(DeclarativeBase):
    pass
