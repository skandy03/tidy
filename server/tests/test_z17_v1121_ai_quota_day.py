# -*- coding: utf-8 -*-
"""v1.12.1 小修：家庭 AI 日配额按客户端本地自然日归零。

沿用 v1.11.8 B1 loans._local_today 与 stats 的 tz_offset_minutes 口径：
- 客户端传 tz_offset_minutes（东八区=480），缺省 0 = UTC 自然日（旧客户端兼容）
- 服务端转发上游前显式剔除 house_id / tz_offset_minutes，不污染 OpenAI body
- 不迁移 schema、不改历史 ai_daily_usage 行
"""
import threading
import uuid
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta

import pytest
from fastapi import HTTPException

from app import models
from app.database import SessionLocal
from app.routers import ai as ai_router
from app.timeutil import utc_now_naive
from tests.test_v190_ai import _FakeClient, _config_payload, _house, _put_config, _register, client


def _setup(quota=1):
    owner_h, _ = _register(f"v1121q_{uuid.uuid4().hex[:8]}")
    house = _house(owner_h, f"v1121配额家_{uuid.uuid4().hex[:6]}")
    payload = _config_payload()
    payload["ai_daily_quota"] = quota
    r = _put_config(owner_h, house["id"], payload)
    assert r.status_code == 200, r.text
    return owner_h, house["id"]


def _call_proxy(owner_h, house_id, **extra):
    return client.post("/api/ai/proxy", json={
        "house_id": house_id,
        "model": "deepseek-chat",
        "messages": [{"role": "user", "content": "hi"}],
        **extra,
    }, headers=owner_h)


def _usage_rows(house_id):
    with SessionLocal() as db:
        return db.query(models.AiDailyUsage).filter(
            models.AiDailyUsage.house_id == house_id
        ).all()


def test_usage_day_offset_crosses_midnight(monkeypatch):
    """UTC 16:30 = 东八区次日 00:30；负偏移跨前一日同样正确。"""
    monkeypatch.setattr(ai_router, "utc_now_naive", lambda: datetime(2026, 12, 22, 16, 30))
    assert ai_router._usage_day(0) == "2026-12-22"
    assert ai_router._usage_day(480) == "2026-12-23"
    assert ai_router._usage_day(-480) == "2026-12-22"
    monkeypatch.setattr(ai_router, "utc_now_naive", lambda: datetime(2026, 12, 23, 2, 0))
    assert ai_router._usage_day(-480) == "2026-12-22"


def test_proxy_local_day_quota_and_no_upstream_leak(monkeypatch):
    """本地日界计数、429 文案、GET ai_daily_used 一致；上游 body 不含服务端字段。"""
    monkeypatch.setattr(ai_router.httpx, "Client", _FakeClient)
    owner_h, house_id = _setup(quota=1)
    local_day = (utc_now_naive() + timedelta(minutes=480)).date().isoformat()

    _FakeClient.captured = {}
    r = _call_proxy(owner_h, house_id, tz_offset_minutes=480)
    assert r.status_code == 200, r.text
    sent = _FakeClient.captured["json"]
    assert "house_id" not in sent and "tz_offset_minutes" not in sent, (
        f"服务端专用字段不得透传上游：{sent}"
    )
    assert sent["model"] == "deepseek-chat"

    rows = _usage_rows(house_id)
    assert len(rows) == 1 and rows[0].day == local_day, (
        f"应按东八区本地日计一次，实际 {[(x.day, x.used) for x in rows]}"
    )
    assert rows[0].used == 1

    g = client.get(
        f"/api/houses/{house_id}/ai-config",
        params={"tz_offset_minutes": "480"}, headers=owner_h,
    )
    assert g.status_code == 200 and g.json()["ai_daily_used"] == 1, g.text

    r2 = _call_proxy(owner_h, house_id, tz_offset_minutes=480)
    assert r2.status_code == 429, r2.text
    detail = r2.json()["detail"]
    assert "上限" in detail and "请明日 0 点后重试" in detail and "UTC" not in detail, detail


def test_legacy_client_defaults_to_utc_day(monkeypatch):
    """旧客户端不传 offset（缺省 0）：服务端时区为 UTC 时行为不变（UTC 日桶）；
    服务端时区为东八区时，0 被钳到服务端时区（不再被客户端拉到 UTC 日、把同一天算成两桶）。

    v1.13.11 第 9 项（M-12）：客户端偏移不再无条件采信，服务端时区与请求偏移相差
    > 1 小时会被钳到服务端时区；所以两段分别把服务端时区替身钉成 UTC / 东八区。
    """
    monkeypatch.setattr(ai_router, "utc_now_naive", lambda: datetime(2026, 12, 22, 16, 30))
    monkeypatch.setattr(ai_router.httpx, "Client", _FakeClient)
    owner_h, house_id = _setup(quota=1)

    # 服务端时区 = UTC：缺省偏移 0 被采信，落 UTC 日 12-22
    monkeypatch.setattr(ai_router, "_server_tz_offset", lambda: 0)
    r = _call_proxy(owner_h, house_id)
    assert r.status_code == 200, r.text
    assert [(x.day, x.used) for x in _usage_rows(house_id)] == [("2026-12-22", 1)]

    g = client.get(f"/api/houses/{house_id}/ai-config", headers=owner_h)
    assert g.status_code == 200 and g.json()["ai_daily_used"] == 1

    # 服务端时区 = 东八区：此刻已是 12-23，缺省偏移 0 被钳到 480，落 12-23 独立桶
    # （不被旧 UTC 桶阻断；若仍按 0 落 12-22 桶则配额已满会 429）
    monkeypatch.setattr(ai_router, "_server_tz_offset", lambda: 480)
    r2 = _call_proxy(owner_h, house_id)
    assert r2.status_code == 200, r2.text
    assert sorted((x.day, x.used) for x in _usage_rows(house_id)) == [
        ("2026-12-22", 1), ("2026-12-23", 1),
    ]


def test_tz_offset_bounds(monkeypatch):
    """偏移越界（>840 / <-840）返回 422。"""
    monkeypatch.setattr(ai_router.httpx, "Client", _FakeClient)
    owner_h, house_id = _setup(quota=1)
    assert _call_proxy(owner_h, house_id, tz_offset_minutes=900).status_code == 422
    assert _call_proxy(owner_h, house_id, tz_offset_minutes=-900).status_code == 422
    g = client.get(
        f"/api/houses/{house_id}/ai-config",
        params={"tz_offset_minutes": "-900"}, headers=owner_h,
    )
    assert g.status_code == 422


def test_concurrent_proxy_never_exceeds_quota(monkeypatch):
    """P2-7（v1.13.0 B 批）：8 并发转发，配额 5 → 恰 5 次 200、3 次 429，used 恰为 5。

    预占是单条条件 UPSERT（`used < :limit` 才 +1）+ BEGIN IMMEDIATE 写事务串行化，
    并发下不可能「读到同一 used 后各自 +1」而超发；未预占成功的请求不发上游。
    """
    monkeypatch.setattr(ai_router.httpx, "Client", _FakeClient)
    owner_h, house_id = _setup(quota=5)
    barrier = threading.Barrier(8)
    codes = [None] * 8

    def worker(i):
        barrier.wait()
        codes[i] = _call_proxy(owner_h, house_id, tz_offset_minutes=480).status_code

    with ThreadPoolExecutor(max_workers=8) as ex:
        futs = [ex.submit(worker, i) for i in range(8)]
        for f in futs:
            f.result()

    assert codes.count(200) == 5, codes
    assert codes.count(429) == 3, codes

    rows = _usage_rows(house_id)
    assert len(rows) == 1 and rows[0].used == 5, (
        f"配额超发：{[(x.day, x.used) for x in rows]}"
    )

    g = client.get(
        f"/api/houses/{house_id}/ai-config",
        params={"tz_offset_minutes": "480"}, headers=owner_h,
    )
    assert g.status_code == 200 and g.json()["ai_daily_used"] == 5, g.text


def test_family_tz_blocks_forged_offset(monkeypatch):
    """P2-5（v1.13.0 C 批）：屋主设家庭可信时区 480 后，成员伪造 tz_offset_minutes=0 不能改用 UTC 日桶。

    此刻 UTC 16:30 = 东八区次日 00:30。若家庭时区生效，计数必落 2026-12-23 桶；
    伪造 0（UTC）本会落 2026-12-22 桶，被家庭时区拦下 → 证明可信日界不可绕过（B9 旧客户端不受影响）。
    """
    monkeypatch.setattr(ai_router.httpx, "Client", _FakeClient)
    monkeypatch.setattr(ai_router, "utc_now_naive", lambda: datetime(2026, 12, 22, 16, 30))
    owner_h, house_id = _setup(quota=10)

    # 屋主设置家庭可信时区 = 东八区（+480），并回显
    payload = _config_payload()
    payload["ai_daily_quota"] = 10
    payload["family_tz_offset_minutes"] = 480
    r = _put_config(owner_h, house_id, payload)
    assert r.status_code == 200, r.text
    g = client.get(f"/api/houses/{house_id}/ai-config", headers=owner_h)
    assert g.status_code == 200 and g.json()["family_tz_offset_minutes"] == 480, g.text

    # 伪造偏移 0（UTC 日）调用——应仍计入家庭时区的东八区日 12-23
    r1 = _call_proxy(owner_h, house_id, tz_offset_minutes=0)
    assert r1.status_code == 200, r1.text
    rows = _usage_rows(house_id)
    assert [(x.day, x.used) for x in rows] == [("2026-12-23", 1)], (
        f"家庭时区应锁定东八区日 12-23，实际 {[(x.day, x.used) for x in rows]}"
    )

    # GET ai_daily_used 亦用家庭时区（成员视图一致，§四.3）
    g = client.get(
        f"/api/houses/{house_id}/ai-config",
        params={"tz_offset_minutes": "0"}, headers=owner_h,
    )
    assert g.status_code == 200 and g.json()["ai_daily_used"] == 1, g.text


def test_family_tz_reset_flag_clears_to_follow_device(monkeypatch):
    """P2-5（v1.13.0 C 批）：`family_tz_offset_minutes=None` 语义是「不改」，显式清空须走
    `reset_family_tz_offset` 旗标。清回 NULL 后回退为按客户端请求偏移（B9）。
    """
    monkeypatch.setattr(ai_router.httpx, "Client", _FakeClient)
    monkeypatch.setattr(ai_router, "utc_now_naive", lambda: datetime(2026, 12, 22, 16, 30))
    # 断言的是「清回后按请求偏移 0 落 UTC 日」，故把服务端时区钉成 0（v1.13.11 第 9 项钳制）
    monkeypatch.setattr(ai_router, "_server_tz_offset", lambda: 0)
    owner_h, house_id = _setup(quota=10)

    # 先设家庭时区 480
    payload = _config_payload()
    payload["ai_daily_quota"] = 10
    payload["family_tz_offset_minutes"] = 480
    assert _put_config(owner_h, house_id, payload).status_code == 200, payload

    # 重置旗标清回 NULL：GET 回显 None，请求偏移 0 重新生效（落 UTC 日 12-22 桶）
    reset = _config_payload()
    reset["ai_daily_quota"] = 10
    reset["family_tz_offset_minutes"] = None
    reset["reset_family_tz_offset"] = True
    assert _put_config(owner_h, house_id, reset).status_code == 200
    g = client.get(f"/api/houses/{house_id}/ai-config", headers=owner_h)
    assert g.status_code == 200 and g.json()["family_tz_offset_minutes"] is None, g.text

    r = _call_proxy(owner_h, house_id, tz_offset_minutes=0)
    assert r.status_code == 200, r.text
    assert [(x.day, x.used) for x in _usage_rows(house_id)] == [("2026-12-22", 1)], (
        f"清回后应按请求偏移 0（UTC 日）落 12-22，实际 {[(x.day, x.used) for x in _usage_rows(house_id)]}"
    )

    # 对照：仅传 family_tz_offset_minutes=None（不带旗标）= 不改，现值 480 保留
    p = _config_payload()
    p["family_tz_offset_minutes"] = 480
    _put_config(owner_h, house_id, p)
    keep = _config_payload()
    keep["family_tz_offset_minutes"] = None
    _put_config(owner_h, house_id, keep)
    g = client.get(f"/api/houses/{house_id}/ai-config", headers=owner_h)
    assert g.json()["family_tz_offset_minutes"] == 480, g.text


def test_release_quota_uses_reservation_day(monkeypatch):
    """S3：扣回按**预占日**而非当前日——预占 23:59、扣回 00:01 跨 0 点不泄漏计数。

    预占在 2026-12-22 23:59（UTC）落 12-22 桶并 +1；随后时钟跨到 12-23 00:01 再扣回。
    修复前 _release_quota 按当前日（12-23）扣，UPDATE 命中 12-23 行（无该行 → 0 行）而
    12-22 的 +1 泄漏；修复后按 _reserve_quota 返回的预占日 12-22 扣回 → used 归 0。
    """
    monkeypatch.setattr(ai_router, "utc_now_naive", lambda: datetime(2026, 12, 22, 23, 59))
    owner_h, house_id = _setup(quota=10)
    allowed, reserved, day = ai_router._reserve_quota(house_id, 0, 10)
    assert allowed and reserved, (allowed, reserved)
    assert day == "2026-12-22", day
    # 跨 0 点后扣回，仍按预占日 12-22
    monkeypatch.setattr(ai_router, "utc_now_naive", lambda: datetime(2026, 12, 23, 0, 1))
    ai_router._release_quota(house_id, 0, day)
    with SessionLocal() as db:
        row = (
            db.query(models.AiDailyUsage)
            .filter(
                models.AiDailyUsage.house_id == house_id,
                models.AiDailyUsage.day == "2026-12-22",
            )
            .first()
        )
        assert row is not None and row.used == 0, (
            f"预占日计数未扣回：{row.used if row else '缺失'}"
        )


def test_reserve_quota_lock_busy_fails_closed(monkeypatch):
    """S3：取写锁失败（OperationalError busy）→ fail-closed 抛 429 服务繁忙，不放行不计数。"""
    from sqlalchemy.exc import OperationalError

    class _FakeWDB:
        def __enter__(self):
            return self

        def __exit__(self, *a):
            return False

        def execute(self, *a, **k):
            raise OperationalError("BEGIN IMMEDIATE", {}, Exception("database is locked"))

    monkeypatch.setattr(ai_router, "WriteSessionLocal", lambda: _FakeWDB())
    with pytest.raises(HTTPException) as ei:
        ai_router._reserve_quota("s3busy-xx", 0, 10)
    assert ei.value.status_code == 429
    assert "服务繁忙" in ei.value.detail

