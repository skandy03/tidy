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

from app import models
from app.database import SessionLocal
from app.routers import ai as ai_router
from app.timeutil import utc_now_naive
from test_v190_ai import _FakeClient, _config_payload, _house, _put_config, _register, client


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
    """旧客户端不传 offset：行为完全不变（UTC 日）；新客户端同刻落本地日桶。"""
    monkeypatch.setattr(ai_router, "utc_now_naive", lambda: datetime(2026, 12, 22, 16, 30))
    monkeypatch.setattr(ai_router.httpx, "Client", _FakeClient)
    owner_h, house_id = _setup(quota=1)

    r = _call_proxy(owner_h, house_id)
    assert r.status_code == 200, r.text
    assert [(x.day, x.used) for x in _usage_rows(house_id)] == [("2026-12-22", 1)]

    g = client.get(f"/api/houses/{house_id}/ai-config", headers=owner_h)
    assert g.status_code == 200 and g.json()["ai_daily_used"] == 1

    # 东八区此刻已是 12-23，应有独立配额桶，不被旧 UTC 桶阻断
    r2 = _call_proxy(owner_h, house_id, tz_offset_minutes=480)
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
