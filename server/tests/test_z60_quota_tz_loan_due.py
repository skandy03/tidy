# -*- coding: utf-8 -*-
"""v1.13.11 第 9 项（M-12 剩余）：AI 配额时区钳制 + 借出当下不发到期提醒（z60）。

覆盖：
- 家庭未配可信时区时，客户端 offset 仅在 |offset| ≤ 14h 且与服务端本地时区相差
  ≤ 1 小时内采信，否则钳到服务端本地偏移（offset=840 被钳制）；
- 配额日界不翻倍：换 offset 不再把同一天算成两个自然日；
- 正常 offset（与服务端一致 / 差 1 小时内）不受影响；
- 家庭已配可信时区时直接采信，不走钳制；
- 借出当下不再无条件写 loan_due：借 30 天无即时提醒、借 1 天立即有、无到期日不写；
- 延期到远处同样不提醒，延到 3 天内才写。
"""
import uuid
from datetime import timedelta

from tests.collab_helpers import add_member, client, make_user, new_house, new_item, new_space

from app import models
from app.database import SessionLocal
from app.routers import ai as ai_router
from app.timeutil import utc_now_naive


def _local_today(offset_minutes: int) -> str:
    return (utc_now_naive() + timedelta(minutes=offset_minutes)).date().isoformat()


def _day(offset_days: int, tz_offset_minutes: int = 0) -> str:
    return (
        utc_now_naive() + timedelta(minutes=tz_offset_minutes) + timedelta(days=offset_days)
    ).date().isoformat()


def _setup_house():
    s = uuid.uuid4().hex[:8]
    h, uid = make_user(f"z60_owner_{s}")
    house_id = new_house(h, f"时区家_{s}")
    space_id = new_space(h, house_id, "工具间")
    item_id = new_item(h, house_id, space_id, f"电钻_{s}", quantity=10)
    return {"h": h, "uid": uid, "house_id": house_id, "space_id": space_id,
            "item_id": item_id, "s": s}


def test_01_resolve_tz_clamps_out_of_tolerance(monkeypatch):
    """服务端本地时区 +480：offset=±840 钳制，与服务端一致/差 1 小时内采信。"""
    monkeypatch.setattr(ai_router, "_server_tz_offset", lambda: 480)
    d = _setup_house()
    with SessionLocal() as db:
        assert ai_router._resolve_tz(db, d["house_id"], 840) == 480, "+14h 应被钳制"
        assert ai_router._resolve_tz(db, d["house_id"], -840) == 480, "-14h 应被钳制"
        assert ai_router._resolve_tz(db, d["house_id"], 480) == 480, "与服务端一致应原样"
        assert ai_router._resolve_tz(db, d["house_id"], 540) == 540, "差 1 小时内应采信"
        assert ai_router._resolve_tz(db, d["house_id"], 600) == 480, "差 2 小时应钳制"


def test_02_quota_day_not_doubled(monkeypatch):
    """换 offset 不再把同一天算成两个自然日：接口读到的用量恒为服务端时区那一天。"""
    monkeypatch.setattr(ai_router, "_server_tz_offset", lambda: 480)
    d = _setup_house()
    day_ok = _local_today(480)
    day_evil = _local_today(-840)
    if day_evil == day_ok:  # 两个日界撞同一天时挪开，保证两条用量确实落在不同自然日
        day_evil = _day(1, -840)
    with SessionLocal() as db:
        db.add(models.AiDailyUsage(house_id=d["house_id"], day=day_ok, used=3))
        db.add(models.AiDailyUsage(house_id=d["house_id"], day=day_evil, used=7))
        db.commit()

    # 540 落在容差内（原样采信），日界可能跨小时 → 不放进本断言
    for off in (480, 840, -840, 0):
        r = client.get(
            f"/api/houses/{d['house_id']}/ai-config?tz_offset_minutes={off}", headers=d["h"]
        )
        assert r.status_code == 200, r.text
        assert r.json()["ai_daily_used"] == 3, (off, r.json())


def test_03_trusted_family_tz_takes_precedence(monkeypatch):
    """家庭已配可信时区：直接采信，不走钳制（也不被客户端 offset 影响）。"""
    monkeypatch.setattr(ai_router, "_server_tz_offset", lambda: 480)
    d = _setup_house()
    with SessionLocal() as db:
        db.add(models.HouseAiConfig(house_id=d["house_id"], tz_offset_minutes=540))
        db.commit()
        assert ai_router._resolve_tz(db, d["house_id"], 840) == 540
        assert ai_router._resolve_tz(db, d["house_id"], -840) == 540


def _loan_notifications(item_id: str, borrower_id: str) -> list:
    with SessionLocal() as db:
        return (
            db.query(models.AppNotification)
            .filter(
                models.AppNotification.owner_id == borrower_id,
                models.AppNotification.item_id == item_id,
                models.AppNotification.type == "loan_due",
            )
            .all()
        )


def _create_loan(d: dict, borrower_id: str, due_date: str | None, quantity: int = 1):
    body = {"item_id": d["item_id"], "quantity": quantity, "borrower_user_id": borrower_id}
    if due_date:
        body["due_date"] = due_date
    r = client.post(f"/api/houses/{d['house_id']}/loans", json=body, headers=d["h"])
    assert r.status_code == 201, r.text
    return r.json()


def test_04_loan_due_notification_only_within_lead_window():
    """借 30 天无即时 loan_due；借 1 天立即有；无到期日不写。"""
    d = _setup_house()
    member_h, member_id = make_user(f"z60_member_{d['s']}")
    add_member(d["house_id"], member_id, "editor")

    # 借 30 天：当下不提醒
    _create_loan(d, member_id, _day(30))
    assert _loan_notifications(d["item_id"], member_id) == []

    # 借 1 天：落在 3 天窗口内 → 立即提醒
    _create_loan(d, member_id, _day(1))
    assert len(_loan_notifications(d["item_id"], member_id)) == 1

    # 无到期日：不写提醒
    _create_loan(d, member_id, None)
    assert len(_loan_notifications(d["item_id"], member_id)) == 1


def test_05_extend_reminder_window():
    """延期到远处不提醒；延到 3 天内才写一条。"""
    d = _setup_house()
    member_h, member_id = make_user(f"z60_member2_{d['s']}")
    add_member(d["house_id"], member_id, "editor")

    loan = _create_loan(d, member_id, _day(30))
    assert _loan_notifications(d["item_id"], member_id) == []

    # 延到 30 天后：仍不提醒
    r = client.post(
        f"/api/houses/{d['house_id']}/loans/{loan['id']}/extend",
        json={"due_date": _day(30)},
        headers=d["h"],
    )
    assert r.status_code == 200, r.text
    assert _loan_notifications(d["item_id"], member_id) == []

    # 延到 2 天后：进入 3 天窗口 → 写一条
    r = client.post(
        f"/api/houses/{d['house_id']}/loans/{loan['id']}/extend",
        json={"due_date": _day(2)},
        headers=d["h"],
    )
    assert r.status_code == 200, r.text
    assert len(_loan_notifications(d["item_id"], member_id)) == 1
