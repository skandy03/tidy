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
DB_PATH = DATA_DIR / "tidy.db"

DATA_DIR.mkdir(parents=True, exist_ok=True)
IMAGES_DIR.mkdir(parents=True, exist_ok=True)
MEDIUM_DIR.mkdir(parents=True, exist_ok=True)
THUMBS_DIR.mkdir(parents=True, exist_ok=True)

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


class Base(DeclarativeBase):
    pass
