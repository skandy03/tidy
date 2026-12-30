// v1.13.1 批次 2：首屏「今日待办」四格摘要（E-3）。
// 替换原「已过期 / 即将过期」两卡 + 购物清单卡；价格模式的两张价格卡
// 仍由 statistics_banner.dart 提供，排在四格摘要下方。
part of '../home_tab.dart';

mixin HomeTodaySummary on State<HomeTab> {
  // ==== 宿主 State 私有字段（同库字段满足抽象声明）====
  Future<int>? get _shoppingCountFuture;
  set _shoppingCountFuture(Future<int>? v);
  String? get _shoppingCountHouseId;
  set _shoppingCountHouseId(String? v);
  String get _displayMode;
  // ==== 跨分节 ====
  Widget _buildPriceStatCards(
    BuildContext context,
    List<dynamic> items, {
    String? houseId,
    Set<String>? excludedSpaceIds,
  });

  /// v1.13.12 第 7 项（F5）：待购角标 = 未勾选的低库存候选数。
  Future<int> _loadShoppingPendingCount(
    ItemProvider itemProvider,
    SpaceProvider spaceProvider,
    String houseId,
  ) async {
    final specialIds = spaceProvider.spaces
        .where((s) => ShoppingScope.specialSpaceTypes.contains(s.type))
        .map((s) => s.id)
        .toSet();
    final candidates = await itemProvider.getLowStockItems(
      houseId,
      excludedSpaceIds: specialIds,
    );
    final prefs = await NamespacedPrefs.getInstance();
    final user = prefs.getString('username') ?? '';
    final checked = (prefs.getStringList(ShoppingScope.key(
              username: user,
              houseId: houseId,
              name: ShoppingScope.kCheckedOnly,
            )) ??
            const <String>[])
        .toSet();
    return ShoppingScope.pendingCount(
      candidates: candidates,
      checkedIds: checked,
    );
  }

  Widget _buildTodaySummary(BuildContext context, String houseId) {
    return Consumer3<ItemProvider, SpaceProvider, SettingsProvider>(
      builder: (context, itemProvider, spaceProvider, settingsProvider, _) {
        final cs = Theme.of(context).colorScheme;
        final warning = AppColors.of(context).warning;
        final threshold = settingsProvider.expiringThresholdDays;
        // v1.15.0 A1：统一走 domain/expiry_filter 的口径 helper，
        // 与统计页 / 过期子页同源，避免三处各写一套过滤导致数字对不上。
        final excludedIds = excludedStatsSpaceIds(spaceProvider.spaces);
        final expiredCount = expiredItemsInScope(
          itemProvider.allItemsSnapshot,
          houseId: houseId,
          excludedSpaceIds: excludedIds,
        ).length;
        final expiringCount = expiringItemsInScope(
          itemProvider.allItemsSnapshot,
          houseId: houseId,
          days: threshold,
          excludedSpaceIds: excludedIds,
        ).length;
        final house = context.read<HouseProvider>().currentHouse;
        if (house != null && _shoppingCountHouseId != house.id) {
          _shoppingCountHouseId = house.id;
          _shoppingCountFuture = null;
        }
        final loanEnabled = settingsProvider.enableLoans;
        final loanCount = loanEnabled
            ? (Provider.of<LoanProvider?>(context)?.activeCount ?? 0)
            : 0;

        return FutureBuilder<int>(
          // 待购数为异步；加载完成前不渲染，避免「全 0 折叠 → 四格」闪烁。
          // v1.13.12 第 7 项（F5）：待购角标与购物清单同口径——
          // 全量集合 + 排除特殊空间 + 只算未勾选（清单页的「只记」勾选）。
          future: _shoppingCountFuture ??= house == null
              ? Future.value(0)
              : _loadShoppingPendingCount(itemProvider, spaceProvider, house.id),
          builder: (context, snapshot) {
            if (!snapshot.hasData) return const SizedBox.shrink();
            final pendingCount = snapshot.data ?? 0;
            final cells = <TodaySummaryCell>[
              TodaySummaryCell(
                label: '已过期',
                count: expiredCount,
                color: cs.error,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const ExpiredItemsPage(isExpiring: false),
                  ),
                ),
              ),
              TodaySummaryCell(
                label: '$threshold 天内过期',
                count: expiringCount,
                color: warning,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const ExpiredItemsPage(isExpiring: true),
                  ),
                ),
              ),
              TodaySummaryCell(
                // v1.15.0 V7：状态文案取自词表（单一来源）
                label: StatusVocabulary.toBuy.label,
                count: pendingCount,
                color: cs.onSurfaceVariant,
                onTap: house == null
                    ? null
                    : () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const ShoppingListPage(),
                          ),
                        );
                        // 返回后刷新待购数（可能有勾买入库）。
                        if (mounted) setState(() => _shoppingCountFuture = null);
                      },
              ),
              if (loanEnabled)
                TodaySummaryCell(
                  label: '借出未还',
                  count: loanCount,
                  color: cs.onSurfaceVariant,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const LoanListPage(),
                    ),
                  ),
                ),
            ];

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                buildTodaySummaryView(context, cells, _buildTodayCell),
                if (_displayMode == 'price')
                  // v1.13.14 第 1 项：今日价格卡按全量物品统计
                  // v1.13.15 M14：补 houseId + 排除回收站/垃圾桶（与统计页同口径）
                  _buildPriceStatCards(context, itemProvider.allItemsSnapshot,
                      houseId: houseId, excludedSpaceIds: excludedIds),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildTodayCell(BuildContext context, TodaySummaryCell cell) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: '${cell.label} ${cell.count} 件，点击查看列表',
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: InkWell(
          onTap: cell.onTap,
          customBorder: AppShape.card(BorderRadius.circular(AppRadius.lg)),
          child: Container(
            padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md, vertical: AppSpacing.sm),
            decoration: ShapeDecoration(
              color: AppColors.cardSurface(context),
              shape: AppShape.card(BorderRadius.circular(AppRadius.lg)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Text(
                    cell.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.bodySmall(context)
                        .copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Text(
                  '${cell.count}',
                  style: AppText.statNumber(
                    context,
                    base: AppText.titleLarge(context),
                  ).copyWith(color: cell.color, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 今日待办摘要呈现（全 0 折叠为单行，否则渲染四格 / 三格）。
/// 抽为顶层纯函数便于单测直接覆盖折叠分支，避免 else 缺失回归。
Widget buildTodaySummaryView(
  BuildContext context,
  List<TodaySummaryCell> cells,
  Widget Function(BuildContext, TodaySummaryCell) cellBuilder,
) {
  final cs = Theme.of(context).colorScheme;
  if (cells.every((c) => c.count == 0)) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg, AppSpacing.xs, AppSpacing.lg, AppSpacing.sm),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md, vertical: AppSpacing.sm),
        decoration: ShapeDecoration(
          color: AppColors.cardSurface(context),
          shape: AppShape.card(BorderRadius.circular(AppRadius.lg)),
        ),
        child: Row(
          children: [
            Icon(Icons.check_circle_outlined, size: AppIconSize.sm, color: cs.primary),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                '今天没有需要处理的物品',
                style: AppText.bodySmall(context)
                    .copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
  return Padding(
    padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg, AppSpacing.xs, AppSpacing.lg, AppSpacing.sm),
    child: Column(
      children: [
        Row(
          children: [
            Expanded(child: cellBuilder(context, cells[0])),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: cellBuilder(context, cells[1])),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            Expanded(child: cellBuilder(context, cells[2])),
            if (cells.length > 3) ...[
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: cellBuilder(context, cells[3])),
            ],
          ],
        ),
      ],
    ),
  );
}

class TodaySummaryCell {
  const TodaySummaryCell({
    required this.label,
    required this.count,
    required this.color,
    required this.onTap,
  });

  final String label;
  final int count;
  final Color color;
  final VoidCallback? onTap;
}
