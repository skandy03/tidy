import '../../models/models.dart';

/// v1.13.12 第 7 项（F5）：购物清单本机态的「账号 + 家庭」作用域与低库存口径。
///
/// 背景：
/// - 三个本机 key 无家庭/账号维度 → 切家庭整套串号（A 家的手动条目出现在 B 家）；
/// - 低库存来源取的是首页过滤后的 items（含特殊空间、缺低库存物品）→
///   清单与低库存页角标不一致。
///
/// 本模块把「键名规则」「候选口径」「角标口径」收成纯函数，
/// 购物清单页 / 首页待购角标 / 低库存页三处共用，也便于纯 Dart 单测。
class ShoppingScope {
  ShoppingScope._();

  /// 键名后缀（沿用旧键语义，前缀加账号与家庭维度）。
  static const String kManual = 'manual_items';
  static const String kRestockMode = 'restock_mode';
  static const String kCheckedOnly = 'checked_only_ids';
  static const String kCheckedAt = 'checked_at';

  static const String _prefix = 'shopping';

  /// 特殊空间类型：待整理 / 垃圾桶 / 回收站 —— 其中的物品不入购物清单。
  /// v1.14.2 G3：购物清单、今日待办、打印中心共用；
  /// 与 `statsExcludedSpaceTypes` 的有意差异是「统计含 pending，打印排除 pending」。
  static const Set<String> specialSpaceTypes = {'pending', 'trash', 'recycle'};

  /// 键名：`shopping:<username>:<houseId>:<name>`。
  /// username 为空（未登录 / 测试）时用 `anon` 兜底，保证键仍可写。
  static String key({
    required String username,
    required String houseId,
    required String name,
  }) {
    final u = username.trim().isEmpty ? 'anon' : username.trim();
    return '$_prefix:$u:$houseId:$name';
  }

  /// 低库存候选：全量集合 → 按家庭 → 排除特殊空间 → 有阈值且 quantity <= 阈值。
  static List<Item> lowStockCandidates({
    required List<Item> allItems,
    required String houseId,
    required Set<String> specialSpaceIds,
    required Map<String, int> thresholds,
  }) {
    final out = <Item>[];
    for (final item in allItems) {
      if (item.houseId != houseId) continue;
      if (specialSpaceIds.contains(item.spaceId)) continue;
      final threshold = thresholds[item.id];
      if (threshold == null) continue;
      if (item.quantity <= threshold) out.add(item);
    }
    return out;
  }

  /// 角标口径：清单待购数 = 未勾选的候选数（已勾选「只记」的不再计入）。
  static int pendingCount({
    required List<Item> candidates,
    required Set<String> checkedIds,
  }) =>
      candidates.where((it) => !checkedIds.contains(it.id)).length;
}
