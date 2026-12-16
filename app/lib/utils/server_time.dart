/// 服务端时间解析统一入口（v1.8.4 建立，v1.10.0 C4 规范化）。
///
/// 口径（详见 docs/TIMEZONE_ASSESSMENT.md 第 5 节）：
/// - 时间点（created_at/updated_at/joined_at/expires_at/used_at）：
///   数据库存 naive UTC；v1.10.0 起 API/备份 v2 输出 ISO8601 UTC Z。
///   parseServerTime 双读：无后缀按 UTC 解析（兼容旧服务端），带 Z/±hh:mm
///   按真实时刻解析后 toLocal()。
/// - 日历日期（purchase_date/production_date/expire_date/opened_date）：
///   墙上时间 YYYY-MM-DD，不参与任何时区换算，用 parseServerDate。
///
/// 明确不用于 CAS 链路——models.dart `_parseDate` 不动，避免影响
/// `expectedUpdatedAt` 的 toIso8601String 带后缀行为（服务端 _parse_cas 兼容 Z）。
library;

/// 解析服务端时间点字段 → 本地时区的 DateTime。
/// - 无时区后缀（旧 v1 API/备份）：按 UTC 墙钟解析后转本地；
/// - 带 Z / ±hh:mm（v1.10.0+）：按真实时刻解析后转本地；
/// - 解析失败返回 null。
DateTime? parseServerTime(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  final t = raw.trim();
  if (t.isEmpty) return null;
  final hasZone =
      t.endsWith('Z') || t.endsWith('z') || _hasOffsetSuffix(t);
  final parsed = DateTime.tryParse(t);
  if (parsed == null) return null;
  if (hasZone) return parsed.toLocal();
  // naive → 服务端 UTC
  return DateTime.parse(t + 'Z').toLocal();
}

/// 解析服务端日历日期字段（purchase_date 等）→ 本地 DateTime（00:00）。
/// 日历日期是墙上时间，不做 UTC↔本地换算：YYYY-MM-DD 原样落到本地当日零点，
/// 避免购买日期/过期日期因设备时区±8 小时前后漂移一天。
DateTime? parseServerDate(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  final t = raw.trim();
  // 兼容 "2026-12-16" / "2026-12-16T00:00:00" / "2026-12-16 00:00:00"
  final day = t.length >= 10 ? t.substring(0, 10) : t;
  final parts = day.split(RegExp(r'[-/]'));
  if (parts.length != 3) return DateTime.tryParse(t);
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final d = int.tryParse(parts[2]);
  if (y == null || m == null || d == null) return DateTime.tryParse(t);
  return DateTime(y, m, d);
}

bool _hasOffsetSuffix(String t) {
  final idx = t.indexOf(RegExp(r'[+-]\d{2}:?\d{2}$'));
  return idx > 10; // 日期段（前 10 位）之后的 ±hh:mm 才是时区偏移
}
