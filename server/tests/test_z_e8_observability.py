# -*- coding: utf-8 -*-
"""v1.15.1 E-8：结构化日志 JSON 行、X-Request-ID 贯穿、安全事件留痕与敏感字段脱敏。"""
import json
import logging
import uuid

from app.observability import JsonLogFormatter, sanitize, valid_request_id
from tests.collab_helpers import PWD, client, make_user


def _record(msg="hello", **extra):
    r = logging.LogRecord("tidy.test", logging.INFO, __file__, 1, msg, (), None)
    for k, v in extra.items():
        setattr(r, k, v)
    return r


def test_01_json_formatter_fields_and_sanitize():
    line = JsonLogFormatter().format(_record(
        "request completed", event="request", method="GET", path="/api/health",
        status=200, duration_ms=1.23, password="secret-pass",
        nested={"api_key": "sk-abc", "user_id": "u1"},
    ))
    data = json.loads(line)
    assert {"ts", "level", "logger", "request_id", "user_id", "message"} <= set(data)
    assert data["level"] == "INFO" and data["logger"] == "tidy.test"
    assert data["message"] == "request completed"
    assert data["event"] == "request" and data["status"] == 200
    assert data["duration_ms"] == 1.23
    assert data["password"] == "***"
    assert data["nested"]["api_key"] == "***" and data["nested"]["user_id"] == "u1"
    assert "secret-pass" not in line and "sk-abc" not in line


def test_02_valid_request_id_and_sanitize():
    assert valid_request_id("abc-123_XYZ")
    assert not valid_request_id("")
    assert not valid_request_id("a" * 65)
    assert not valid_request_id("bad id/../../etc")
    assert sanitize({"authorization": "Bearer x", "token": "t"}) == {
        "authorization": "***", "token": "***"
    }
    long_val = "x" * 600
    assert sanitize(long_val).endswith("...[truncated]")


def test_03_request_id_header_echo_and_generated():
    r = client.get("/api/health", headers={"X-Request-ID": "trace-1151-abc"})
    assert r.status_code == 200
    assert r.headers["X-Request-ID"] == "trace-1151-abc"
    r2 = client.get("/api/health")
    assert r2.status_code == 200
    assert len(r2.headers.get("X-Request-ID", "")) == 16
    r3 = client.get("/api/health", headers={"X-Request-ID": "../../etc/passwd"})
    assert r3.status_code == 200
    assert r3.headers["X-Request-ID"] != "../../etc/passwd"


def test_04_audit_login_and_password_events(caplog):
    uname = "e8-" + uuid.uuid4().hex[:8]
    _, uid = make_user(uname)
    secret_wrong = "wrong-password-do-not-log"
    with caplog.at_level(logging.INFO, logger="tidy.audit"):
        r = client.post("/api/auth/login", data={"username": uname, "password": secret_wrong})
        assert r.status_code == 401
        r = client.post("/api/auth/login", data={"username": uname, "password": PWD})
        assert r.status_code == 200
    events = [rec.message for rec in caplog.records if rec.name == "tidy.audit"]
    assert "auth.login_failed" in events
    assert "auth.login_success" in events
    assert secret_wrong not in caplog.text
    assert PWD not in caplog.text
    headers, _ = make_user(uname)
    with caplog.at_level(logging.INFO, logger="tidy.audit"):
        r = client.put(
            "/api/auth/password",
            headers=headers,
            json={"old_password": "old-wrong-secret", "new_password": "new-pass-1151"},
        )
        assert r.status_code == 401
        r = client.put(
            "/api/auth/password",
            headers=headers,
            json={"old_password": PWD, "new_password": "new-pass-1151"},
        )
        assert r.status_code == 200
    events = [rec.message for rec in caplog.records if rec.name == "tidy.audit"]
    assert "auth.password_change_failed" in events
    assert "auth.password_changed" in events
    assert "old-wrong-secret" not in caplog.text
    assert "new-pass-1151" not in caplog.text
    assert uid
