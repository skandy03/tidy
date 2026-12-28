# -*- coding: utf-8 -*-
"""v1.13.8 第 4 项：422 剥 input、429 Retry-After、高版本库拒绝启动、迁移事务回滚、
安全响应头、锁库/只读 409/503 映射与 §7.2-9 / 9.6 附件下载 nosniff。
"""
import asyncio
import io
import json
import logging
import os
import sqlite3
import uuid

from fastapi import HTTPException
from starlette.requests import Request

from app import migrations as mig
from app.main import _unhandled_exception_handler
from app.routers import auth as auth_router
from tests.collab_helpers import client, make_user, new_house, new_item, new_space


def _tag(prefix: str) -> str:
    return f"z34-{prefix}-{uuid.uuid4().hex[:8]}"


def _req() -> Request:
    return Request({"type": "http", "method": "GET", "path": "/", "headers": []})


def test_01_422_strips_input_and_429_retry_after(monkeypatch):
    h, _ = make_user(_tag("owner"))
    house = new_house(h, _tag("h"))
    space = new_space(h, house, _tag("s"))

    # 422 不得回显 input（含哨兵密码/Key）
    sentinel = _tag("super-secret-sentinel")
    r = client.post("/api/items", json={
        "house_id": house, "space_id": space, "name": "ok",
        "price": "NaN", "password": sentinel, "api_key": sentinel,
    }, headers=h)
    assert r.status_code == 422, r.text
    assert sentinel not in r.text
    assert "input" not in r.text

    # 429 带 Retry-After
    monkeypatch.setattr(auth_router.login_limiter, "remaining_lock", lambda key: 300.0)
    r = client.post("/api/auth/login", data={"username": "x", "password": sentinel})
    assert r.status_code == 429, r.text
    assert r.headers.get("Retry-After") == "300"


def test_02_security_headers_and_exception_mapping(caplog):
    r = client.get("/api/health")
    assert r.status_code == 200
    assert r.headers.get("X-Content-Type-Options") == "nosniff"
    assert r.headers.get("X-Frame-Options") == "DENY"
    assert r.headers.get("Referrer-Policy") == "no-referrer"
    # v1.13.9 第 10 项：动态 API 响应维持 no-store（只有只读字节路由放开缓存）
    assert r.headers.get("Cache-Control") == "no-store"
    # /docs 默认关闭
    assert client.get("/docs").status_code == 404

    # v1.13.13 第 6 项：锁等待超时统一 503 + Retry-After: 2（原 409）
    resp = asyncio.run(_unhandled_exception_handler(_req(), sqlite3.OperationalError("database is locked")))
    assert resp.status_code == 503 and "服务繁忙" in resp.body.decode()
    assert resp.headers.get("Retry-After") == "2"
    resp = asyncio.run(_unhandled_exception_handler(_req(), OSError("read-only file system")))
    assert resp.status_code == 503 and "不可写" in resp.body.decode()

    # v1.13.9 第 4 项：SQLite 只读库（也是 OperationalError）必须先判只读分支，不得被繁忙分支截获
    resp = asyncio.run(
        _unhandled_exception_handler(
            _req(), sqlite3.OperationalError("attempt to write a readonly database")
        )
    )
    assert resp.status_code == 503 and "不可写" in resp.body.decode()
    # 繁忙/只读两分支均须打 warning 日志（此前只有 500 分支打日志）
    with caplog.at_level(logging.WARNING, logger="tidy.gc"):
        asyncio.run(
            _unhandled_exception_handler(_req(), sqlite3.OperationalError("database is locked"))
        )
        asyncio.run(
            _unhandled_exception_handler(
                _req(), sqlite3.OperationalError("attempt to write a readonly database")
            )
        )
    msgs = " ".join(r.getMessage() for r in caplog.records)
    assert "database busy" in msgs and "storage not writable" in msgs


def test_03_higher_db_version_refuses_and_failed_migration_rolls_back(monkeypatch, tmp_path):
    db_path = str(tmp_path / "tidy.db")
    conn = sqlite3.connect(db_path)
    conn.execute("CREATE TABLE items (id TEXT PRIMARY KEY)")
    conn.execute("PRAGMA user_version = 99")
    conn.commit()
    conn.close()

    from sqlalchemy import create_engine
    engine = create_engine(f"sqlite:///{db_path}")
    monkeypatch.setattr(mig, "DB_PATH", db_path)
    monkeypatch.setattr(mig, "engine", engine)
    try:
        mig.run_migrations()
        raise AssertionError("高版本库应拒绝启动")
    except RuntimeError as e:
        assert "高于服务端支持" in str(e)

    # 迁移失败整体回滚到原 user_version
    conn = sqlite3.connect(db_path)
    conn.execute("PRAGMA user_version = 10")
    conn.commit()
    conn.close()
    monkeypatch.setattr(mig, "_migrations", lambda: {11: [lambda c: (_ for _ in ()).throw(RuntimeError("boom"))]})
    try:
        mig.run_migrations()
        raise AssertionError("迁移失败应抛出")
    except RuntimeError as e:
        assert "boom" in str(e)
    conn = sqlite3.connect(db_path)
    assert conn.execute("PRAGMA user_version").fetchone()[0] == 10
    conn.close()


def test_04_attachment_gps_blocked_and_download_nosniff():
    """v1.13.8 第 9 项 9.6：附件通道 GPS EXIF 不得绕过照片通道；下载带 nosniff 与扩展名。"""
    from PIL import Image

    h, _ = make_user(_tag("docowner"))
    house = new_house(h, _tag("dh"))
    space = new_space(h, house, _tag("ds"))
    item = new_item(h, house, space, _tag("di"))

    buf = io.BytesIO()
    Image.new("RGB", (8, 8), "red").save(buf, format="JPEG")
    plain = buf.getvalue()
    r = client.post(f"/api/items/{item}/documents", files={"file": ("plain.jpg", plain, "image/jpeg")}, headers=h)
    assert r.status_code == 201, r.text
    doc_id = r.json()["id"]
    r = client.get(f"/api/documents/{doc_id}", headers=h)
    assert r.status_code == 200
    assert r.headers.get("X-Content-Type-Options") == "nosniff"
    assert "." in r.headers.get("content-disposition", "")
    # v1.13.9 第 10 项：文档下载字节响应可缓存（private + immutable），不再 no-store
    assert r.headers.get("Cache-Control") == "private, max-age=86400, immutable"

    # 图片三档字节响应可缓存（v1.13.13 第 10 项：收紧到 60 秒）；登录等动态响应仍 no-store
    buf3 = io.BytesIO()
    Image.new("RGB", (16, 16), "green").save(buf3, format="JPEG")
    r = client.post(
        "/api/images/upload",
        files={"file": ("cache.jpg", buf3.getvalue(), "image/jpeg")},
        headers=h,
    )
    assert r.status_code == 201, r.text
    names = r.json()
    r = client.get(f"/api/images/thumb/{names['thumb']}", headers=h)
    assert r.status_code == 200
    assert r.headers.get("Cache-Control") == "private, max-age=60"
    r = client.post("/api/auth/login", data={"username": "nobody", "password": "x"})
    assert r.headers.get("Cache-Control") == "no-store"

    # 带 GPS EXIF 的 JPEG 附件 → 400 拒绝
    im = Image.new("RGB", (8, 8), "blue")
    exif = im.getexif()
    gps = exif.get_ifd(0x8825)
    gps[1] = "N"
    buf2 = io.BytesIO()
    im.save(buf2, format="JPEG", exif=exif)
    r = client.post(
        f"/api/items/{item}/documents",
        files={"file": ("gps.jpg", buf2.getvalue(), "image/jpeg")},
        headers=h,
    )
    assert r.status_code == 400, r.text
    assert "GPS" in r.json()["detail"]
