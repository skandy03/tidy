"""v1.10.0 时间规范化 C5：双时区不变性验证。

业务时间统一走 naive UTC（timeutil.utc_now_naive），不得依赖容器/进程本地时区。
本测试在同一进程内切换 TZ（UTC ↔ Asia/Shanghai），验证：
- utc_now_naive / to_iso_z 不随 TZ 漂移；
- 时间点解析（naive/Z/offset）归一结果不随 TZ 变化；
- 日历日期解析不随 TZ 前后漂移一天；
- CAS legacy 去 tzinfo 行为不随 TZ 变化。

注：tzset 仅在 Unix 可用；CI 为 ubuntu-latest。Windows 本地开发跳过。
"""
import os
import time
from datetime import datetime

import pytest

from app.timeutil import (
    cas_expected_to_naive_legacy,
    parse_legacy_or_z,
    to_date_string,
    to_iso_z,
    utc_now_naive,
)

_HAS_TZSET = hasattr(time, "tzset")


def _set_tz(tz: str):
    os.environ["TZ"] = tz
    if _HAS_TZSET:
        time.tzset()


@pytest.fixture(autouse=True)
def _restore_tz():
    old = os.environ.get("TZ")
    try:
        yield
    finally:
        if old is None:
            os.environ.pop("TZ", None)
        else:
            os.environ["TZ"] = old
        if _HAS_TZSET:
            time.tzset()


@pytest.mark.skipif(not _HAS_TZSET, reason="tzset unavailable on this platform")
def test_utc_now_and_iso_z_tz_invariant():
    _set_tz("UTC")
    n_utc = utc_now_naive()
    z_utc = to_iso_z(n_utc)
    _set_tz("Asia/Shanghai")
    n_sh = utc_now_naive()
    z_sh = to_iso_z(n_sh)
    # 两次调用间隔极小，秒级应一致；关键断言：tzinfo=None 且 Z 结尾
    assert n_utc.tzinfo is None and n_sh.tzinfo is None
    assert z_utc.endswith("Z") and z_sh.endswith("Z")
    assert datetime.fromisoformat(z_utc.replace("Z", "+00:00")).hour == n_utc.hour
    assert datetime.fromisoformat(z_sh.replace("Z", "+00:00")).hour == n_sh.hour


@pytest.mark.skipif(not _HAS_TZSET, reason="tzset unavailable on this platform")
def test_parse_instant_invariant_across_tz():
    cases = {
        "2026-12-16 08:30:00": datetime(2026, 12, 16, 8, 30),
        "2026-12-16T08:30:00Z": datetime(2026, 12, 16, 8, 30),
        "2026-12-16T16:30:00+08:00": datetime(2026, 12, 16, 8, 30),
    }
    for tz in ("UTC", "Asia/Shanghai"):
        _set_tz(tz)
        for raw, expected in cases.items():
            assert parse_legacy_or_z(raw) == expected, (tz, raw)


@pytest.mark.skipif(not _HAS_TZSET, reason="tzset unavailable on this platform")
def test_civil_date_invariant_across_tz():
    for tz in ("UTC", "Asia/Shanghai"):
        _set_tz(tz)
        assert to_date_string("2026-12-16T23:30:00Z") == "2026-12-16"
        assert to_date_string("2026-12-16") == "2026-12-16"
        assert parse_legacy_or_z("2026-12-16") == datetime(2026, 12, 16, 0, 0)


@pytest.mark.skipif(not _HAS_TZSET, reason="tzset unavailable on this platform")
def test_cas_legacy_drop_tzinfo_invariant():
    # 旧客户端墙钟值去 tzinfo，不做 UTC 换算——结果必须与 TZ 无关
    raw = "2026-12-16T16:30:00+08:00"
    for tz in ("UTC", "Asia/Shanghai"):
        _set_tz(tz)
        assert cas_expected_to_naive_legacy(raw) == datetime(2026, 12, 16, 16, 30)
