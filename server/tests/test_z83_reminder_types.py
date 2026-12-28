# -*- coding: utf-8 -*-
"""v1.13.14 第 9 项：保修到期 / 周期维护到期进同一套通知（P2，§3-F F3 / E-9 最小切片）。

口径：排程在客户端做，服务端只负责把两类新 type 放进白名单，
既不因 422 丢掉客户端上报，也不放任任意 type 写入。
"""
import uuid

import pytest

from app.routers import notifications as notifications_router
from app.schemas import NotificationType
from tests.collab_helpers import client, make_user

NEW_TYPES = ("warranty_due", "maintenance_due")
OLD_TYPES = ("expire", "low_stock", "update", "loan_due")


@pytest.fixture(autouse=True)
def _reset_counters():
    notifications_router.reset_notification_counters()
    yield
    notifications_router.reset_notification_counters()


def _tag(prefix: str) -> str:
    return f"z83-{prefix}-{uuid.uuid4().hex[:8]}"


def _post(headers, **over):
    body = {"title": "净水器", "body": "今天保修到期，请及时处理", "type": "expire"}
    body.update(over)
    return client.post("/api/notifications", json=body, headers=headers)


def test_01_whitelist_contains_new_types():
    """字面量白名单收录两类，且保留原有四类（不回归）。"""
    args = NotificationType.__args__
    for t in NEW_TYPES:
        assert t in args, t
    for t in OLD_TYPES:
        assert t in args, t
    # 不该混进别的
    assert "evil" not in args


def test_02_new_types_accepted_and_persisted():
    h, _ = make_user(_tag("owner"))
    for t in NEW_TYPES:
        r = _post(h, type=t, body=f"{t} 提醒内容")
        assert r.status_code == 201, (t, r.text)
        data = r.json()
        assert data["type"] == t, data

    listed = client.get("/api/notifications", headers=h)
    assert listed.status_code == 200, listed.text
    types = {n["type"] for n in listed.json()}
    assert set(NEW_TYPES).issubset(types), types


def test_03_new_types_keep_length_and_field_gates():
    """新 type 不该绕过 v1.13.12 的字段闸：超长 / 空标题 / 非法 type 仍 422。"""
    h, _ = make_user(_tag("gates"))
    assert _post(h, type="warranty_due", title="x" * 121).status_code == 422
    assert _post(h, type="maintenance_due", body="y" * 501).status_code == 422
    assert _post(h, type="maintenance_due", title="").status_code == 422
    assert _post(h, type="evil").status_code == 422
    # 边界值仍放行
    r = _post(h, type="warranty_due", title="x" * 120, body="y" * 500)
    assert r.status_code == 201, r.text


def test_04_loan_due_cleanup_does_not_touch_new_types():
    """归还清理只针对 loan_due，不该误伤 warranty_due / maintenance_due。"""
    src = open("app/routers/loans.py", encoding="utf-8").read()
    assert 'models.AppNotification.type == "loan_due"' in src
    # 清理条件里不得出现新类型
    assert 'type == "warranty_due"' not in src
    assert 'type == "maintenance_due"' not in src


def test_05_client_schedules_new_types_with_own_namespace():
    """客户端排程键带 warranty: / maintenance: 前缀，且通知页有对应图标分支。"""
    svc = open("../app/lib/services/notification_service.dart", encoding="utf-8").read()
    assert "keyPrefix: 'warranty'" in svc
    assert "keyPrefix: 'maintenance'" in svc
    page = open("../app/lib/pages/notification/notification_page.dart", encoding="utf-8").read()
    assert "case 'warranty_due':" in page
    assert "case 'maintenance_due':" in page
