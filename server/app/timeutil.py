"""统一时间工具（v1.10.0 时间规范化 C1）。

口径（详见 docs/TIMEZONE_ASSESSMENT.md 第 5 节）：
- 数据库 / 业务内部：naive UTC（datetime.now(UTC).replace(tzinfo=None)），不迁移历史数据。
- 对外 API / 备份 v2：ISO 8601 UTC Z（2026-12-16T08:30:00.123456Z）。
- 日历日期：YYYY-MM-DD 墙上时间，不参与任何时区换算。

兼容注意：
- CAS 历史约定（旧客户端）：expected_updated_at 带 +08:00 但语义是「库内 naive UTC 墙钟值」，
  旧服务端只去 tzinfo 不换算。cas_expected_to_naive_legacy() 保留该行为，供过渡期使用。
- 新约定：parse_legacy_or_z() 做真正的时区归一，用于 v2 备份与新客户端。
"""
from __future__ import annotations

from datetime import date, datetime, timezone
from typing import Any

UTC = timezone.utc


# ---------- 写入 / 生成 ----------

def utc_now_naive() -> datetime:
    """当前 UTC 时间，去掉 tzinfo。写库与业务比较统一走这里。"""
    return datetime.now(UTC).replace(tzinfo=None)


def utc_now_z() -> str:
    """当前 UTC 时间的 ISO 8601 Z 字符串（exported_at / API 元数据用）。"""
    return to_iso_z(utc_now_naive()) or ""


def to_iso_z(value: datetime | None) -> str | None:
    """datetime → ISO 8601 UTC Z。naive 输入按 UTC 处理；aware 输入先转 UTC。"""
    if value is None:
        return None
    aware = value.replace(tzinfo=UTC) if value.tzinfo is None else value.astimezone(UTC)
    return aware.isoformat(timespec="microseconds").replace("+00:00", "Z")


# ---------- 解析 / 归一 ----------

def parse_legacy_or_z(raw: Any) -> datetime | None:
    """解析 naive UTC / ISO Z / ISO 带偏移 → naive UTC。

    - naive 串（旧 v1 备份、旧 API）：按 UTC 墙钟原样返回
    - Z 或 ±hh:mm 串：按真实时刻换算到 UTC 后去 tzinfo
    - datetime：aware 转 UTC 去 tzinfo；naive 原样
    """
    if raw is None:
        return None
    if isinstance(raw, datetime):
        dt = raw
    elif isinstance(raw, str):
        s = raw.strip()
        if not s:
            return None
        dt = datetime.fromisoformat(s.replace("Z", "+00:00").replace("z", "+00:00"))
    else:
        return None
    if dt.tzinfo is not None:
        dt = dt.astimezone(UTC).replace(tzinfo=None)
    return dt


def cas_expected_to_naive_legacy(expected: str | None) -> datetime | None:
    """CAS 过渡兼容：带 tz 的字符串只去 tzinfo，不做 UTC 换算。

    与 parse_legacy_or_z 的区别是有意的：旧客户端 models.dart `_parseDate` 把
    naive UTC 串按本地解析后再 toIso8601String() 回传 +08:00，服务端去 tzinfo
    恰好还原库内墙钟值。新客户端改用原始串回传后，本函数可退役。
    """
    if not expected:
        return None
    return datetime.fromisoformat(
        expected.replace("Z", "+00:00").replace("z", "+00:00")
    ).replace(tzinfo=None)


# ---------- 日历日期 ----------

def to_date_string(value: datetime | date | str | None) -> str | None:
    """日历日期字段 → YYYY-MM-DD，不做时区换算。"""
    if value is None:
        return None
    if isinstance(value, datetime):
        return value.date().isoformat()
    if isinstance(value, date):
        return value.isoformat()
    s = str(value).strip()
    if not s:
        return None
    # 兼容 "2026-12-16T00:00:00" / "2026-12-16 00:00:00" / "2026-12-16"
    return s[:10]
