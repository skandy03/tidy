# -*- coding: utf-8 -*-
"""v1.13.13 第 7 项（F3）：消耗统计契约（按日聚合 / 全源计入 / 跨家庭隔离）。

口径与 docs/API.md「stats（消耗统计）」对齐：
- 只统计 quantity_logs.delta < 0 的流水，**全源计入**（manual / scan / barcode /
  ai / import / loan 一视同仁），不做来源过滤；正 delta 不计。
- 按客户端时区偏移折算本地日历日；无消耗的日期补 0（长度恒为 days）。
- 跨家庭隔离：只统计本家庭物品的流水；非成员 404，viewer 可看。
"""
from datetime import datetime, time, timedelta

from fastapi.testclient import TestClient

from app import models
from app.database import SessionLocal
from app.main import app
from app.timeutil import utc_now_naive
from tests.collab_helpers import add_member, make_user, new_house, new_item, new_space

client = TestClient(app)
client.__enter__()

TZ = 480  # 东八区（分钟）


def _local_today():
    return (utc_now_naive() + timedelta(minutes=TZ)).date()


def _local_instant(offset_days: int, hour: int, minute: int = 0) -> datetime:
    """本地日历日（offset_days 天前）的 hour:minute → 存库用 UTC naive。"""
    local_day = _local_today() - timedelta(days=offset_days)
    local = datetime.combine(local_day, time(hour, minute))
    return local - timedelta(minutes=TZ)


def _add_log(item_id, house_id, delta, when_utc, source="manual"):
    with SessionLocal() as db:
        db.add(
            models.QuantityLog(
                item_id=item_id,
                house_id=house_id,
                delta=delta,
                before=10,
                after=10 + delta,
                source=source,
                created_at=when_utc,
            )
        )
        db.commit()


def _setup(tag: str):
    owner_h, owner_id = make_user(f"z75_{tag}_owner")
    house_id = new_house(owner_h, f"统计家庭_{tag}")
    space_id = new_space(owner_h, house_id, "厨房")
    item_id = new_item(owner_h, house_id, space_id, "统计物", quantity=10)
    return owner_h, owner_id, house_id, space_id, item_id


def _consumption(headers, house_id, days=7, tz=TZ):
    r = client.get(
        f"/api/stats/consumption?house_id={house_id}&days={days}&tz_offset_minutes={tz}",
        headers=headers,
    )
    assert r.status_code == 200, r.text
    return r.json()


def test_01_by_day_aggregation_all_sources_and_zero_fill():
    """按本地日历日聚合：全源负流水计入、正流水不计、无消耗日期补 0。"""
    h, _, house_id, _, item_id = _setup("agg")

    # 今天（本地）两条负流水（不同来源）+ 一条正流水（不计）
    _add_log(item_id, house_id, -4, _local_instant(0, 10), source="scan")
    _add_log(item_id, house_id, -7, _local_instant(0, 1), source="manual")   # 本地 01:00 = UTC 前一天 17:00
    _add_log(item_id, house_id, +5, _local_instant(0, 11), source="manual")
    # 昨天一条、2 天前一条（import 负 delta 也算消耗）、3 天前一条（loan 来源同样计入）
    _add_log(item_id, house_id, -1, _local_instant(1, 9), source="barcode")
    _add_log(item_id, house_id, -3, _local_instant(2, 23, 30), source="import")
    _add_log(item_id, house_id, -2, _local_instant(3, 12), source="loan")

    rows = _consumption(h, house_id, days=7, tz=TZ)
    assert len(rows) == 7, f"days=7 必须补零成 7 行，实际 {len(rows)}"
    by_day = {r["date"]: (r["consumed"], r["changes"]) for r in rows}

    today = _local_today()
    assert rows[-1]["date"] == today.isoformat()
    assert rows[0]["date"] == (today - timedelta(days=6)).isoformat()
    assert by_day[today.isoformat()] == (11, 2), by_day          # -4 与 -7，正流水不计
    assert by_day[(today - timedelta(days=1)).isoformat()] == (1, 1)
    assert by_day[(today - timedelta(days=2)).isoformat()] == (3, 1)  # import 负 delta 计入
    assert by_day[(today - timedelta(days=3)).isoformat()] == (2, 1)
    for off in (4, 5, 6):
        assert by_day[(today - timedelta(days=off)).isoformat()] == (0, 0)
    assert sum(r["consumed"] for r in rows) == 17
    assert sum(r["changes"] for r in rows) == 5


def test_02_tz_offset_moves_local_day_boundary():
    """同一时间戳在不同 tz_offset 下归属不同日历日（东八区 01:00 = UTC 前一天 17:00）。"""
    h, _, house_id, _, item_id = _setup("tz")
    when_utc = _local_instant(0, 1)
    _add_log(item_id, house_id, -6, when_utc, source="manual")

    rows_local = _consumption(h, house_id, days=3, tz=TZ)
    by_local = {r["date"]: r["consumed"] for r in rows_local}
    assert by_local[_local_today().isoformat()] == 6

    rows_utc = _consumption(h, house_id, days=3, tz=0)
    by_utc = {r["date"]: r["consumed"] for r in rows_utc}
    assert by_utc.get(when_utc.date().isoformat(), 0) == 6
    assert by_utc.get(_local_today().isoformat(), 0) == 0, "UTC 口径下不得再算进东八区当天"


def test_03_cross_house_isolation_and_membership_gate():
    """只统计本家庭物品的流水；非成员 404；viewer 可看；days 越界 422。"""
    h_a, _, house_a, _, item_a = _setup("a")
    h_b, _, house_b, _, item_b = _setup("b")
    _add_log(item_a, house_a, -5, _local_instant(0, 10), source="manual")
    _add_log(item_b, house_b, -8, _local_instant(0, 10), source="manual")

    rows_a = _consumption(h_a, house_a, days=2)
    assert sum(r["consumed"] for r in rows_a) == 5, "A 家庭不得看到 B 家庭的流水"
    rows_b = _consumption(h_b, house_b, days=2)
    assert sum(r["consumed"] for r in rows_b) == 8

    # 非成员：404（不透露家庭是否存在）
    outsider_h, _ = make_user("z75_outsider")
    r = client.get(
        f"/api/stats/consumption?house_id={house_a}&days=2&tz_offset_minutes={TZ}",
        headers=outsider_h,
    )
    assert r.status_code == 404, r.text

    # viewer 成员可看统计
    viewer_h, viewer_id = make_user("z75_viewer")
    add_member(house_a, viewer_id, "viewer", "只读成员")
    assert sum(r["consumed"] for r in _consumption(viewer_h, house_a, days=2)) == 5

    # days 越界（1~365）→ 422
    r = client.get(
        f"/api/stats/consumption?house_id={house_a}&days=0&tz_offset_minutes={TZ}", headers=h_a
    )
    assert r.status_code == 422
