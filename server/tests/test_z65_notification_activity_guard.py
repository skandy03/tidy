# -*- coding: utf-8 -*-
"""v1.13.12 第 4 项：通知创建限流与字段闸 + 家庭动态价格对 viewer 脱敏。

- NotificationIn：title 1~120、body ≤500、type 白名单（expire/low_stock/update/loan_due）
- POST /api/notifications：按用户 UTC 日配额 429、未读上限 429（成功才计次）
- GET /api/houses/{id}/activity：owner/editor 见 meta.price 与价格数字；
  viewer 的 meta 去掉 price、摘要里的「价格 旧 → 新」改为「价格已隐藏」；库里写入不变
"""
import json
import uuid

import pytest

from app import models
from app.database import SessionLocal
from app.routers import notifications as notifications_router
from tests.collab_helpers import add_member, client, make_user, new_house, new_item, new_space


@pytest.fixture(autouse=True)
def _reset_counters():
    notifications_router.reset_notification_counters()
    yield
    notifications_router.reset_notification_counters()


def _tag(prefix: str) -> str:
    return f"z65-{prefix}-{uuid.uuid4().hex[:8]}"


def _post_note(headers, **over):
    body = {"title": "提醒", "body": "内容", "type": "expire"}
    body.update(over)
    return client.post("/api/notifications", json=body, headers=headers)


def test_01_notification_in_schema_limits():
    h, _ = make_user(_tag("owner"))
    # 合法类型逐个通过
    for t in ("expire", "low_stock", "update", "loan_due"):
        r = _post_note(h, type=t)
        assert r.status_code == 201, (t, r.text)
    # 非法类型 → 422
    r = _post_note(h, type="evil")
    assert r.status_code == 422, r.text
    # 超长 title / body → 422
    r = _post_note(h, title="x" * 121)
    assert r.status_code == 422, r.text
    r = _post_note(h, body="y" * 501)
    assert r.status_code == 422, r.text
    # 空 title → 422
    r = _post_note(h, title="")
    assert r.status_code == 422, r.text
    # 边界值通过
    r = _post_note(h, title="x" * 120, body="y" * 500)
    assert r.status_code == 201, r.text


def test_02_daily_quota_429_and_counts_only_success(monkeypatch):
    monkeypatch.setattr(notifications_router, "NOTIFICATION_DAILY_LIMIT", 3)
    h, _ = make_user(_tag("owner"))
    for _ in range(3):
        assert _post_note(h).status_code == 201
    r = _post_note(h)
    assert r.status_code == 429, r.text
    assert "今日通知创建已达上限" in r.json()["detail"], r.json()
    # 校验失败（422）不占配额：换个用户仍可建满 3 条
    h2, _ = make_user(_tag("owner2"))
    assert _post_note(h2, type="bad").status_code == 422
    for _ in range(3):
        assert _post_note(h2).status_code == 201
    assert _post_note(h2).status_code == 429


def test_03_unread_cap_429_then_mark_read(monkeypatch):
    monkeypatch.setattr(notifications_router, "NOTIFICATION_UNREAD_LIMIT", 2)
    h, _ = make_user(_tag("owner"))
    ids = [_post_note(h).json()["id"] for _ in range(2)]
    r = _post_note(h)
    assert r.status_code == 429, r.text
    assert "未读通知过多" in r.json()["detail"], r.json()
    # 标记一条已读后可再建
    assert client.put(f"/api/notifications/{ids[0]}/read", json={}, headers=h).status_code == 200
    assert _post_note(h).status_code == 201


def _activity_price_setup():
    owner_h, _ = make_user(_tag("owner"))
    editor_h, editor_id = make_user(_tag("editor"))
    viewer_h, viewer_id = make_user(_tag("viewer"))
    house = new_house(owner_h, _tag("h"))
    add_member(house, editor_id, "editor")
    add_member(house, viewer_id, "viewer")
    room = new_space(owner_h, house, _tag("room"))
    item = new_item(owner_h, house, room, "洗衣液")  # 名称不含数字，便于断言数字不外泄
    for price in (10, 20):
        cur = client.get(f"/api/items/{item}", headers=owner_h).json()
        cur["price"] = price
        r = client.put(f"/api/items/{item}", json=cur, headers=owner_h)
        assert r.status_code == 200, r.text
    return house, owner_h, editor_h, viewer_h


def _price_log(house: str, headers) -> dict:
    rows = client.get(f"/api/houses/{house}/activity", headers=headers).json()
    logs = [x for x in rows if x["action"] == "item_update" and "价格" in x["summary"]]
    assert logs, rows
    return logs[0]


def test_04_activity_price_visible_to_owner_editor_hidden_from_viewer():
    house, owner_h, editor_h, viewer_h = _activity_price_setup()

    for h in (owner_h, editor_h):
        log = _price_log(house, h)
        meta = json.loads(log["meta"])
        assert meta["price"] == ["10.0", "20.0"], meta
        assert "价格 10.0 → 20.0" in log["summary"], log["summary"]

    vlog = _price_log(house, viewer_h)
    assert "价格 10.0 → 20.0" not in vlog["summary"], vlog["summary"]
    assert "价格已隐藏" in vlog["summary"], vlog["summary"]
    # 价格数字不再出现在 viewer 摘要里
    assert "10.0" not in vlog["summary"].replace("价格已隐藏", ""), vlog["summary"]
    assert "20.0" not in vlog["summary"].replace("价格已隐藏", ""), vlog["summary"]
    # meta 里不再有 price（其他字段若存在则保留）
    assert vlog["meta"] is None or "price" not in json.loads(vlog["meta"])

    # 写入侧不变：库里 meta 仍带 price（审计完整）
    with SessionLocal() as db:
        row = (
            db.query(models.HouseActivityLog)
            .filter(models.HouseActivityLog.house_id == house)
            .filter(models.HouseActivityLog.summary.contains("价格 10.0 → 20.0"))
            .first()
        )
        assert row is not None
        assert json.loads(row.meta)["price"] == ["10.0", "20.0"]
