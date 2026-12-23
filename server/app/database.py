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

engine = create_engine(
    DB_URL,
    connect_args={"check_same_thread": False},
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
