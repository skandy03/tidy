/// v1.8.4 B 组：服务端时间解析统一入口。
///
/// 背景：服务端全库时间戳为 naive UTC（`_now()` 去掉 tzinfo），pydantic 序列化成
/// `2026-12-11T15:00:00` 无时区后缀；Dart `DateTime.tryParse` 对无后缀串按**本地时区**
/// 解析 → 显示差 8 小时（北京时间 23:00 的操作显示 15:00）。
///
/// 口径：无后缀按 UTC 解析后转本地；带 Z/±hh:mm 后缀的原样解析（已是 aware 时间，
/// tryParse 自动转本地）。明确不用于 CAS 链路——models.dart `_parseDate` 不动，
/// 避免影响 `expectedUpdatedAt` 的 toIso8601String 带后缀行为。
library;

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

bool _hasOffsetSuffix(String t) {
  final idx = t.indexOf(RegExp(r'[+-]\d{2}:?\d{2}$'));
  return idx > 10; // 日期段（前 10 位）之后的 ±hh:mm 才是时区偏移
}
