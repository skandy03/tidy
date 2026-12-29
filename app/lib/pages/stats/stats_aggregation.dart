// v1.13.13 第 7 项（F3）：统计聚合纯函数（不依赖 Provider，便于单测）。
//
// 口径（与统计页提示一致）：
// - 饼图按「数量合计」（quantity 之和），不是件数；混合单位仅供参考。
// - 分类/标签为空归入「未分类」「无标签」，且**保留在图例里**（旧实现把它们
//   剔掉、只在全空时兜底，饼图因此少算一截）。
// - 标签维度：一件多标签物品**每个标签各计一次**（合计可大于物品总数）。
// - 空间维度：找不到所属空间时归入「未知位置」，不再抛异常白屏。

const String unknownSpaceName = '未知位置';
const String uncategorizedName = '未分类';
const String untaggedName = '无标签';

/// 物品参与统计的权重（数量合计口径；缺失或非数值按 0）。
int quantityWeight(dynamic item) {
  final q = item.quantity;
  return q is num ? q.toInt() : 0;
}

/// 逗号分隔的标签串 → 去空白、去重、丢空项。
List<String> splitTags(String? raw) {
  if (raw == null) return const <String>[];
  final out = <String>[];
  for (final part in raw.split(',')) {
    final t = part.trim();
    if (t.isNotEmpty && !out.contains(t)) out.add(t);
  }
  return out;
}

/// 通用聚合：每件物品按 [keysOf] 产出的每个 key 各计一次 quantity（≤0 跳过）。
Map<String, int> aggregateByKeys(
  Iterable<dynamic> items,
  Iterable<String> Function(dynamic item) keysOf,
) {
  final result = <String, int>{};
  for (final item in items) {
    final weight = quantityWeight(item);
    if (weight <= 0) continue;
    for (final key in keysOf(item)) {
      result[key] = (result[key] ?? 0) + weight;
    }
  }
  return result;
}

Map<String, int> aggregateByCategory(Iterable<dynamic> items) =>
    aggregateByKeys(items, (item) {
      final raw = (item.category as String?)?.trim() ?? '';
      return [raw.isEmpty ? uncategorizedName : raw];
    });

Map<String, int> aggregateByTag(Iterable<dynamic> items) =>
    aggregateByKeys(items, (item) {
      final tags = splitTags(item.tags as String?);
      return tags.isEmpty ? [untaggedName] : tags;
    });

/// 沿 parent 链上溯到顶层空间名；空间不存在 / 缺 parent 时返回「未知位置」；
/// 数据成环时停在首次重复的节点（不死循环、不抛异常）。
String topLevelSpaceName(
  String? spaceId,
  Map<String, String> namesById,
  Map<String, String?> parentById,
) {
  if (spaceId == null || !namesById.containsKey(spaceId)) return unknownSpaceName;
  var current = spaceId;
  final seen = <String>{};
  while (seen.add(current)) {
    final parent = parentById[current];
    if (parent == null || parent.isEmpty || !namesById.containsKey(parent)) break;
    current = parent;
  }
  return namesById[current] ?? unknownSpaceName;
}

Map<String, int> aggregateBySpace(
  Iterable<dynamic> items,
  Map<String, String> namesById,
  Map<String, String?> parentById,
) =>
    aggregateByKeys(items, (item) {
      final id = item.spaceId as String?;
      return [topLevelSpaceName(id, namesById, parentById)];
    });

/// 二级分类分布：只取一级维度命中的物品，按二级分类名归并（缺二级归「未分类」）。
Map<String, int> aggregateSubcategory(
  Iterable<dynamic> items,
  String categoryName,
  Map<String, String> subNamesById,
) {
  final result = <String, int>{};
  for (final item in items) {
    final raw = (item.category as String?)?.trim() ?? '';
    final key = raw.isEmpty ? uncategorizedName : raw;
    if (key != categoryName) continue;
    final weight = quantityWeight(item);
    if (weight <= 0) continue;
    final subId = item.subcategoryId as String?;
    final subName =
        subId == null ? uncategorizedName : (subNamesById[subId] ?? uncategorizedName);
    result[subName] = (result[subName] ?? 0) + weight;
  }
  return result;
}

/// 二级空间分布：顶层空间直属物品 + 其下**全部子空间**（含多层孙空间）物品，
/// 统一归并到「顶层空间的第一层子空间」，保证各扇区合计 = 该顶层子树全部数量。
Map<String, int> aggregateSubSpace(
  Iterable<dynamic> items,
  String topSpaceId,
  Map<String, String> namesById,
  Map<String, String?> parentById,
) {
  final topName = namesById[topSpaceId];
  if (topName == null) return {};

  String? bucketOf(String? spaceId) {
    if (spaceId == null || !namesById.containsKey(spaceId)) return null;
    var current = spaceId;
    final seen = <String>{};
    while (seen.add(current)) {
      final parent = parentById[current];
      if (parent == null || parent.isEmpty) return null;
      if (parent == topSpaceId) return current;
      if (!namesById.containsKey(parent)) return null;
      current = parent;
    }
    return null;
  }

  final result = <String, int>{};
  for (final item in items) {
    final weight = quantityWeight(item);
    if (weight <= 0) continue;
    final spaceId = item.spaceId as String?;
    if (spaceId == topSpaceId) {
      result[topName] = (result[topName] ?? 0) + weight;
      continue;
    }
    final bucket = bucketOf(spaceId);
    if (bucket == null) continue;
    final name = namesById[bucket] ?? unknownSpaceName;
    result[name] = (result[name] ?? 0) + weight;
  }
  return result;
}

/// 二级标签分布：命中 [tagName] 的物品，按它们的**其他标签**各计一次 quantity；
/// 没有其他标签时返回「无其他标签」。
Map<String, int> aggregateRelatedTags(Iterable<dynamic> items, String tagName) {
  final result = <String, int>{};
  var matched = 0;
  for (final item in items) {
    final weight = quantityWeight(item);
    if (weight <= 0) continue;
    final tags = splitTags(item.tags as String?);
    if (!tags.contains(tagName)) continue;
    matched += weight;
    for (final tag in tags) {
      if (tag == tagName) continue;
      result[tag] = (result[tag] ?? 0) + weight;
    }
  }
  if (result.isEmpty && matched > 0) return {'无其他标签': matched};
  return result;
}

// ==================== v1.13.15 M1：统计口径统一排除特殊空间 ====================

/// 统计口径排除的空间类型：回收站 / 垃圾桶。
///
/// v1.14.2 G3 固定产品差异：统计含 `pending`，打印/购物清单排除 `pending`；
/// 与 `ShoppingScope.specialSpaceTypes`（`pending`/`trash`/`recycle` 三类全排除）不同，
/// 统计口径只排这两类——`pending`（待整理）里的物品仍算家当，计入统计。
const Set<String> statsExcludedSpaceTypes = {'recycle', 'trash'};

/// 由空间列表解析统计需要排除的空间 id 集合。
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
