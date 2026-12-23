import '../models/models.dart';

/// v1.12.0 D2：周期维护 / 电池提醒（纯客户端，动态属性 `_maintenance_*`）。
///
/// 存储走 item_attributes，不写 Item.customAttributes（那是 warranty 标记）。
/// 伪键避开 `_low_stock_threshold` / `_low_stock_reminder`。
const String maintenanceIntervalKey = '_maintenance_interval';
const String maintenanceLastDoneKey = '_maintenance_last_done';
const String maintenanceLabelKey = '_maintenance_label';

const Set<String> maintenanceKeys = {
  maintenanceIntervalKey,
  maintenanceLastDoneKey,
  maintenanceLabelKey,
};

/// 固定四档周期（完成即重置：写 `_maintenance_last_done` 为今天）。
const List<String> maintenanceIntervals = ['week', 'month', 'quarter', 'year'];

String maintenanceIntervalLabel(String? interval) {
  switch (interval) {
    case 'week':
      return '每周';
    case 'month':
      return '每月';
    case 'quarter':
      return '每季';
    case 'year':
      return '每年';
    default:
      return '不设置';
  }
}

String _ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime? _parseYmd(String? s) {
  if (s == null || s.trim().isEmpty) return null;
  final parts = s.trim().split('-');
  if (parts.length != 3) return null;
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final d = int.tryParse(parts[2]);
  if (y == null || m == null || d == null) return null;
  if (m < 1 || m > 12 || d < 1 || d > 31) return null;
  return DateTime(y, m, d);
}

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// 同 `_warrantyExpiry` 口径：日 >28 截到 28，避免大小月溢出。
DateTime _addMonths(DateTime base, int months) {
  final idx = base.month - 1 + months;
  final year = base.year + idx ~/ 12;
  final month = idx % 12 + 1;
  final day = base.day > 28 ? 28 : base.day;
  return DateTime(year, month, day);
}

/// 下次维护到期日：优先 `_maintenance_last_done`，否则 purchaseDate，再否则 createdAt。
DateTime? nextMaintenanceDate(Item item, Map<String, String> attrs) {
  final interval = attrs[maintenanceIntervalKey];
  if (interval == null || interval.isEmpty || !maintenanceIntervals.contains(interval)) {
    return null;
  }
  final last = _parseYmd(attrs[maintenanceLastDoneKey]);
  final base = last ?? _dateOnly(item.purchaseDate ?? item.createdAt);
  switch (interval) {
    case 'week':
      return base.add(const Duration(days: 7));
    case 'month':
      return _addMonths(base, 1);
    case 'quarter':
      return _addMonths(base, 3);
    case 'year':
      return _addMonths(base, 12);
    default:
      return null;
  }
}

/// 与过期/保修同口径：next 落在 [今天, 今天 + thresholdDays] 内算将至；逾期不算。
bool isMaintenanceDue(
  Item item,
  Map<String, String> attrs, {
  DateTime? now,
  int thresholdDays = 7,
}) {
  final next = nextMaintenanceDate(item, attrs);
  if (next == null) return false;
  final today = _dateOnly(now ?? DateTime.now());
  final end = today.add(Duration(days: thresholdDays));
  return !next.isBefore(today) && !next.isAfter(end);
}

/// 详情页保存保全：把 existing 中的维护键原样带回 next，避免整表替换抹掉维护计划。
Map<String, String> mergeMaintenanceKeys(
  Map<String, String> existing,
  Map<String, String> next,
) {
  final result = Map<String, String>.from(next);
  for (final key in maintenanceKeys) {
    if (!result.containsKey(key) && existing.containsKey(key)) {
      result[key] = existing[key]!;
    }
  }
  return result;
}

/// 每日巡检汇总计数：excludeItemIds 内的物品已在保修段计入，不重复计维护。
int countMaintenanceDue({
  required List<Item> items,
  required Map<String, Map<String, String>> attrsByItem,
  DateTime? now,
  int thresholdDays = 7,
  Set<String> excludeItemIds = const {},
}) {
  var count = 0;
  for (final item in items) {
    if (excludeItemIds.contains(item.id)) continue;
    final attrs = attrsByItem[item.id];
    if (attrs == null) continue;
    if (isMaintenanceDue(item, attrs, now: now, thresholdDays: thresholdDays)) {
      count++;
    }
  }
  return count;
}

/// 今天（本地日历日）YYYY-MM-DD，供「已完成」按钮写入。
String todayYmd([DateTime? now]) => _ymd(_dateOnly(now ?? DateTime.now()));
