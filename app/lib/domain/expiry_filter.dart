// v1.15.0 A1（G2 + G14）：过期判定与统计口径特殊空间排除的统一出口。
//
// 首页今日待办、统计页、过期子页、待整理页共用本文件，保证
// 「外面显示的数字」与「点进去看到的列表」永远同口径。
import '../models/models.dart';
import 'expiry_semantics.dart';

export 'expiry_semantics.dart';

/// 统计/过期口径排除的空间类型：回收站 / 垃圾桶。
///
/// v1.14.2 G3 固定产品差异：统计含 `pending`，打印/购物清单排除 `pending`；
/// 与 `ShoppingScope.specialSpaceTypes`（`pending`/`trash`/`recycle` 三类全排除）不同，
/// 统计口径只排这两类——`pending`（待整理）里的物品仍算家当，计入统计。
const Set<String> statsExcludedSpaceTypes = {'recycle', 'trash'};

/// 由空间列表解析需要排除的空间 id 集合。
Set<String> excludedStatsSpaceIds(Iterable<dynamic> spaces) => spaces
    .where((s) => statsExcludedSpaceTypes.contains(s.type))
    .map((s) => s.id as String)
    .toSet();

/// 统计口径取数：同家庭 + 排除回收站/垃圾桶（`pending` 待整理仍计入）。
List<T> filterStatsItems<T>(
  Iterable<T> items, {
  required String houseId,
  Set<String> excludedSpaceIds = const <String>{},
}) {
  final out = <T>[];
  for (final item in items) {
    final dynamic it = item;
    if (it.houseId != houseId) continue;
    if (excludedSpaceIds.contains(it.spaceId)) continue;
    out.add(item);
  }
  return out;
}

/// 已过期物品（统一口径）：同家庭 + 本地日历日已过期 + 非保修 + 不在排除空间。
///
/// [now] 可注入便于单测覆盖日界；默认取当前时刻。
List<Item> expiredItemsInScope(
  Iterable<Item> items, {
  required String houseId,
  Set<String> excludedSpaceIds = const <String>{},
  DateTime? now,
}) {
  final out = <Item>[];
  for (final item in items) {
    if (item.houseId != houseId) continue;
    if (excludedSpaceIds.contains(item.spaceId)) continue;
    if (item.customAttributes == 'warranty') continue;
    if (!isExpiredByCalendarDay(item, now: now)) continue;
    out.add(item);
  }
  return out;
}

/// 即将过期（统一口径）：同家庭 + 非保修 + 日历日差 ∈ [0, days] + 不在排除空间。
List<Item> expiringItemsInScope(
  Iterable<Item> items, {
  required String houseId,
  required int days,
  Set<String> excludedSpaceIds = const <String>{},
  DateTime? now,
}) {
  final reference = now ?? DateTime.now();
  final today = DateTime(reference.year, reference.month, reference.day);
  final out = <Item>[];
  for (final item in items) {
    if (item.houseId != houseId) continue;
    if (excludedSpaceIds.contains(item.spaceId)) continue;
    if (item.customAttributes == 'warranty') continue;
    final d = item.expireDate;
    if (d == null) continue;
    final expireDay = DateTime(d.year, d.month, d.day);
    final diff = expireDay.difference(today).inDays;
    if (diff < 0 || diff > days) continue;
    out.add(item);
  }
  return out;
}
