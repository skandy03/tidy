# -*- coding: utf-8 -*-
"""v1.13.13 第 12 项（3-C.7）：导入异常日志脱敏。

旧实现 `logging.exception("import failed, rolled back")` 会把堆栈连同
SQLAlchemy 的绑定参数（即用户导入的原始行值）一起写进服务端日志；
现改为只记异常类型链 + SQL 首个关键字，客户端文案不变。
"""
import json
import logging

from sqlalchemy.exc import IntegrityError

from tests.collab_helpers import client, make_user, new_house


def _owner(tag: str):
    h, _ = make_user(f"z80-{tag}")
    house = new_house(h, f"z80-h-{tag}")
    return h, house


def _post_import(h, payload: bytes):
    return client.post(
        "/api/import?dry_run=false",
        files={"file": ("e.json", payload, "application/json")},
        headers=h,
    )


def test_01_custom_error_message_and_params_not_logged(monkeypatch, caplog):
    h, _ = _owner("custom")
    from app.routers import export as export_router

    class _FakeImportError(Exception):
        def __init__(self):
            self.statement = "INSERT INTO items (name) VALUES (?)"
            self.params = ("Z80-SECRET-ROW-NAME",)
            super().__init__(
                "INSERT INTO items (name) VALUES (?) parameters: ('Z80-SECRET-ROW-NAME',)"
            )

    def boom(db, manifest, image_files, dry_run=False, user=None):
        raise _FakeImportError()

    monkeypatch.setattr(export_router, "_apply_import", boom)
    with caplog.at_level(logging.INFO):
        r = _post_import(h, json.dumps({"tables": {}}).encode())
    assert r.status_code == 400, r.text
    assert r.json()["detail"] == "导入失败已回滚，详情见服务端日志"

    text = caplog.text
    assert "import failed, rolled back" in text
    assert "_FakeImportError" in text
    assert "[sql=INSERT]" in text
    # 关键断言：异常消息原文 / 绑定参数 / 原始行值一律不进日志
    assert "Z80-SECRET-ROW-NAME" not in text
    assert "parameters" not in text


def test_02_sqlalchemy_integrity_error_params_not_logged(monkeypatch, caplog):
    h, _ = _owner("sa")
    from app.routers import export as export_router

    def boom(db, manifest, image_files, dry_run=False, user=None):
        raise IntegrityError(
            "INSERT INTO items (name) VALUES (?)",
            ("Z80-SECRET-PARAM",),
            Exception("UNIQUE constraint failed: items.id"),
        )

    monkeypatch.setattr(export_router, "_apply_import", boom)
    with caplog.at_level(logging.INFO):
        r = _post_import(h, json.dumps({"tables": {}}).encode())
    assert r.status_code == 400, r.text
    assert r.json()["detail"] == "导入失败已回滚，详情见服务端日志"

    text = caplog.text
    assert "IntegrityError" in text
    assert "[sql=INSERT]" in text
    # str(IntegrityError) 形如 "[SQL: ...] [parameters: ('Z80-SECRET-PARAM',)] (UNIQUE constraint failed: ...)"，
    # 这些都在脱敏范围外——日志里一个都不能出现。
    assert "Z80-SECRET-PARAM" not in text
    assert "parameters:" not in text
    assert "UNIQUE constraint failed" not in text


def test_03_error_chain_keeps_types_only():
    from app.routers.export import _safe_import_error_summary

    try:
        try:
            raise ValueError("Z80-RAW-VALUE")
        except ValueError as inner:
            raise RuntimeError("outer Z80-RAW-VALUE") from inner
    except RuntimeError as outer:
        summary = _safe_import_error_summary(outer)
    assert summary == "RuntimeError <- ValueError", summary
    assert "Z80-RAW-VALUE" not in summary


def test_04_client_side_message_unchanged():
    """契约：客户端统一 400 文案不变（脱敏只影响服务端日志）。"""
    import inspect

    from app.routers import export as export_router

    src = inspect.getsource(export_router.import_data)
    assert 'detail="导入失败已回滚，详情见服务端日志"' in src
    # 只断言「调用」被移除（注释里仍会提到旧写法，不能按字面串判）
    assert "logging.exception(" not in src
