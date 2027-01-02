// v1.13.1 批次 2：首屏「今日待办」四格摘要（E-3）。
// 替换原「已过期 / 即将过期」两卡 + 购物清单卡；价格模式的两张价格卡
// 仍由 statistics_banner.dart 提供，排在四格摘要下方。
// v1.16 V1-2：四格摘要 → 条件胶囊（0 隐藏、全 0 折叠单行，语义靠圆点 + 字色）。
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
                buildTodaySummaryView(context, cells, _buildTodayPill),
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

  Widget _buildTodayPill(BuildContext context, TodaySummaryCell cell) {
    final text = '${cell.label} ${cell.count}';
    return Semantics(
      button: cell.onTap != null,
      label: cell.onTap != null ? '$text 件，点击查看列表' : '$text 件',
      child: ConstrainedBox(
        // 视觉高约 34（padding v8×2 + 行高约 18）；Container 加 minHeight 48
        // 撑起命中区，Row 默认垂直居中。不加 alignment：Wrap 下 Container
        // 带 alignment 会撑满整行，胶囊变全宽。
        constraints: const BoxConstraints(minHeight: 48),
        child: InkWell(
          onTap: cell.onTap,
          customBorder: AppShape.pill,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md, vertical: AppSpacing.sm),
            decoration: ShapeDecoration(
              color: AppColors.cardSurface(context),
              shape: AppShape.pill,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // 6dp 状态圆点与整段文字同取 cell.color（契约：warning 只做
                // 点 / 字色，不用淡底）。
                Container(
                  width: 6,
                  height: 6,
                  decoration:
                      BoxDecoration(color: cell.color, shape: BoxShape.circle),
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  text,
                  maxLines: 1,
                  style: AppText.bodySmall(context).copyWith(
                    color: cell.color,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 今日待办呈现（v1.16 V1-2 首页条件胶囊）：
/// 全 0 折叠单行；否则只渲染 count>0 的条件胶囊（归零降噪：
/// 单项 0 不占位、不显红）。抽为顶层纯函数便于单测覆盖分支。
Widget buildTodaySummaryView(
  BuildContext context,
  List<TodaySummaryCell> cells,
  Widget Function(BuildContext, TodaySummaryCell) cellBuilder,
) {
  final cs = Theme.of(context).colorScheme;
  final visible = cells.where((c) => c.count > 0).toList();
  if (visible.isEmpty) {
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
            Icon(Icons.check_circle_outlined,
                size: AppIconSize.sm, color: cs.primary),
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
    child: Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm, // 窄屏 / 1.3× 自动换行，不裁切
      children: [for (final c in visible) cellBuilder(context, c)],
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
