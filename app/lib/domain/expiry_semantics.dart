import 'package:flutter/foundation.dart';

import '../models/models.dart';

/// 过期档位（冻结契约 §4.1，5 级，不得扩展为 6 级或双阈值）。
enum ExpiryLevel { expired, today, soon, later, unknown }

/// 过期语义的单一输出：`{ level, label, colorToken }` + 读屏标签。
///
/// 不输出 bgToken / fgToken / weight：消费方只用 `AppText.expiry` 取色取字重，
/// 字重由 level 派生，不作为第 4 个数据字段。
@immutable
class ExpiryInfo {
  const ExpiryInfo({
    required this.level,
    required this.label,
    required this.colorToken,
    required this.semanticsLabel,
  });

  final ExpiryLevel level;

  /// 视觉文案，自解释：已过期N天 / 今日过期 / N天后过期 / —。
  final String label;

  /// M3 role 名，只取 error / warning / onSurfaceVariant。
  final String colorToken;

  /// 读屏文案，覆盖视觉「—」。
  final String semanticsLabel;

  /// 从 Item 派生过期语义。
  ///
  /// - [threshold] 必须由 settingsProvider.expiringThresholdDays 注入（当前默认 7），
  ///   本文件绝不硬编码 7 / 30 作为判定。
  /// - [now] 可注入，便于纯单测覆盖边界；默认取当前时刻。
  /// - 按**本地日历日**比较，不用 24h 差、不用 UTC 直接相减。
  factory ExpiryInfo.ofItem(
    Item item, {
    required int threshold,
    DateTime? now,
  }) {
    final DateTime? expireDate = item.expireDate;
    if (expireDate == null) {
      return const ExpiryInfo(
        level: ExpiryLevel.unknown,
        label: '—',
        colorToken: 'onSurfaceVariant',
        semanticsLabel: '过期状态：无',
      );
    }

    final reference = now ?? DateTime.now();
    final today = DateTime(reference.year, reference.month, reference.day);
    final expireDay = DateTime(expireDate.year, expireDate.month, expireDate.day);
    final diff = expireDay.difference(today).inDays;

    // 过保日期沿用现有「过保」语义，不破坏 warranty 文案。
    final suffix = item.customAttributes == 'warranty' ? '过保' : '过期';
    final safeThreshold = threshold < 0 ? 0 : threshold;

    if (diff < 0) {
      final label = '已$suffix${-diff}天';
      return ExpiryInfo(
        level: ExpiryLevel.expired,
        label: label,
        colorToken: 'error',
        semanticsLabel: '过期状态：$label',
      );
    }
    if (diff == 0) {
      final label = '今日$suffix';
      return ExpiryInfo(
        level: ExpiryLevel.today,
        label: label,
        colorToken: 'warning',
        semanticsLabel: '过期状态：$label',
      );
    }

    final label = '$diff天后$suffix';
    if (diff <= safeThreshold) {
      return ExpiryInfo(
        level: ExpiryLevel.soon,
        label: label,
        colorToken: 'warning',
        semanticsLabel: '过期状态：$label',
      );
    }
    return ExpiryInfo(
      level: ExpiryLevel.later,
      label: label,
      colorToken: 'onSurfaceVariant',
      semanticsLabel: '过期状态：$label',
    );
  }

  @override
  String toString() => 'ExpiryInfo($level, $label, $colorToken)';
}

/// U6：过期判定统一走**本地日历日**口径（与 [ExpiryInfo.ofItem] 一致），
/// 不再用 24h 时间戳比较——否则「今天过期」的物品上午还不算过期，
/// 滑动档位与文案错配。
bool isExpiredByCalendarDay(Item item, {DateTime? now}) {
  final DateTime? d = item.expireDate;
  if (d == null) return false;
  final reference = now ?? DateTime.now();
  final today = DateTime(reference.year, reference.month, reference.day);
  final expireDay = DateTime(d.year, d.month, d.day);
  return expireDay.isBefore(today);
}
