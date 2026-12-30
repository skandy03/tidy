import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../widgets/filter_chip.dart';
import '../../theme/app_spacing.dart';
import '../../theme/data_palette.dart';
import 'package:provider/provider.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:collection/collection.dart';
import '../../providers/house_provider.dart';
import '../../providers/item_provider.dart';
import '../../providers/category_provider.dart';
import '../../providers/space_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/tag_provider.dart';
import '../../providers/server_settings_provider.dart';
import '../../api/stats_api.dart';
import '../../utils/money_format.dart';
import 'stats_aggregation.dart';
import '../../domain/expiry_filter.dart';
import '../home/expired_items_page.dart';
import './pending_value_items_page.dart';
import './low_stock_items_page.dart';
import './total_value_items_page.dart';
import './declutter_page.dart';
import '../../widgets/error_state_view.dart';
import '../../theme/app_text.dart';
import '../../theme/app_icon_size.dart';

class StatsTab extends StatefulWidget {
  const StatsTab({super.key});

  @override
  State<StatsTab> createState() => _StatsTabState();
}

class _StatsTabState extends State<StatsTab> {
  String _selectedDimension = 'category';
  String? _selectedPrimaryValue;

  // 缓存 Future：写在 build 里会每次重建都重发请求，且错误永远显示不出来
  Future<int>? _lowStockCountFuture;
  String? _lowStockCountHouseId;

  Future<List<ConsumptionDay>>? _consumptionFuture;
  String? _consumptionHouseId;

  @override
  Widget build(BuildContext context) {
    return Consumer5<HouseProvider, ItemProvider, CategoryProvider, SpaceProvider, SettingsProvider>(
      builder: (context, houseProvider, itemProvider, categoryProvider, spaceProvider, settingsProvider, _) {
        final currentHouse = houseProvider.currentHouse;

        if (currentHouse == null) {
          return Scaffold(
            body: ErrorStateView(
              message: '未能加载家庭信息',
              detail: houseProvider.loadError ??
                  AppCopy.serverConnectionHint,
              onRetry: () => houseProvider.init(),
            ),
          );
        }

        // v1.13.14 第 1 项：统计按全量物品（当前家庭）计算，不受首页搜索/筛选影响；
        // v1.13.15 M1：统一走 stats_aggregation 的过滤 helper——排除回收站/垃圾桶
        // （pending 待整理仍计入），总数/总价/待估值/饼图/低库存同一口径。
        final excludedSpaceIds = excludedStatsSpaceIds(spaceProvider.spaces);
        final items = filterStatsItems(
          itemProvider.allItemsSnapshot,
          houseId: currentHouse.id,
          excludedSpaceIds: excludedSpaceIds,
        );

        // 获取过期和即将过期物品（v1.15.0 A1：与首页今日待办/过期子页同一口径 helper）
        final filteredExpiredItems = expiredItemsInScope(
          itemProvider.allItemsSnapshot,
          houseId: currentHouse.id,
          excludedSpaceIds: excludedSpaceIds,
        );
        final filteredExpiringItems = expiringItemsInScope(
          itemProvider.allItemsSnapshot,
          houseId: currentHouse.id,
          days: settingsProvider.expiringThresholdDays,
          excludedSpaceIds: excludedSpaceIds,
        );

        final expiredCount = filteredExpiredItems.length;
        final expiringCount = filteredExpiringItems.length;

        final totalItems = items.length;
        final totalValue = items.fold<double>(
            0, (sum, item) => sum + (item.price ?? 0) * item.quantity);
        final pendingValueItems =
            items.where((item) => item.price == null).length;

        // v1.13.15 M1/M14：低库存计数同口径排除回收站/垃圾桶；空间集合变化时重算
        final lowStockScopeKey =
            '${currentHouse.id}|${(excludedSpaceIds.toList()..sort()).join(',')}';
        if (_lowStockCountHouseId != lowStockScopeKey) {
          _lowStockCountHouseId = lowStockScopeKey;
          _lowStockCountFuture = null;
        }
        _lowStockCountFuture ??= itemProvider.getLowStockItemsCount(
          currentHouse.id,
          excludedSpaceIds: excludedSpaceIds,
        );

        if (_consumptionHouseId != currentHouse.id) {
          _consumptionHouseId = currentHouse.id;
          _consumptionFuture = null;
        }
        _consumptionFuture ??= StatsApi(
                context.read<ServerSettingsProvider>().api)
            .consumption(currentHouse.id, days: 30);

        return FutureBuilder<int>(
          future: _lowStockCountFuture,
          // v1.13.15 M14：去掉假 0 初值 —— 加载中不再先闪一帧「0件」
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Scaffold(
                appBar: AppBar(title: const Text('统计')),
                body: ErrorStateView(
                  message: '未能加载统计数据',
                  detail: friendlyErrorDetail(snapshot.error.toString()),
                  onRetry: () => setState(() {
                    _lowStockCountFuture = null;
                  }),
                ),
              );
            }
            final int? lowStockItems = snapshot.data;

            return Scaffold(
              appBar: AppBar(
                title: const Text('统计'),
                actions: [
                  _buildHouseSelector(
                      context, houseProvider, currentHouse, itemProvider, spaceProvider),
                ],
              ),
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // v1.13.14 第 1 项 + v1.14.2 G14 口径补全
                    Text(
                      '统计按全量物品计算（当前家庭），不受首页搜索/筛选影响；'
                      '不含回收站/垃圾桶，待整理计入；饼图按数量合计',
                      style: AppText.bodySmall(context).copyWith(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    _buildOverviewCards(
                        context, totalItems, totalValue, expiredCount, expiringCount),
                    const SizedBox(height: AppSpacing.lg),
                    _buildSecondaryIndicators(
                        context, pendingValueItems, lowStockItems),
                    const SizedBox(height: AppSpacing.lg),
                    // B 项：断舍离助手入口（第四张统计子页）
                    Card(
                      margin: EdgeInsets.zero,
                      child: ListTile(
                        leading: Icon(
                          Icons.spa_outlined,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        title: const Text('断舍离助手'),
                        subtitle: const Text('很久没用的物品清单，冷静决断'),
                        trailing: const Icon(Icons.chevron_right_outlined),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const DeclutterPage(),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    _buildConsumptionCard(context),
                    const SizedBox(height: AppSpacing.sm),
                    _buildDimensionSelector(context),
                    const SizedBox(height: AppSpacing.sm),
                    _buildPieChart(context, items, spaceProvider, currentHouse.name),
                    if (_selectedPrimaryValue != null) ...[
                      const SizedBox(height: AppSpacing.lg),
                      _buildSecondaryPieChart(context, items, spaceProvider, categoryProvider, currentHouse.name),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// 右上角家庭切换（与首页右上角小房子一致，不再置顶——顺序 = 家庭管理页顺序）
  Widget _buildHouseSelector(BuildContext context, HouseProvider houseProvider,
      dynamic currentHouse, ItemProvider itemProvider, SpaceProvider spaceProvider) {
    return Container(
      // 与首页一致：圆距屏幕右缘 16px（AppBar actions 默认右缘 4px）
      margin: const EdgeInsets.only(right: AppSpacing.md),
      decoration: BoxDecoration(
        // §5 反例3：L2 底替代白圆斑，深色为 #1E221E
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        shape: BoxShape.circle,
      ),
      child: PopupMenuButton<String>(
        icon: const Icon(Icons.home_outlined, size: AppIconSize.lg),
        padding: const EdgeInsets.all(AppSpacing.md),
        constraints: const BoxConstraints(),
        // v1.13.4：顺序 = 家庭管理页顺序；选中态统一为右侧对勾
        itemBuilder: (context) {
          return houseProvider.houses.map((house) {
            final selected = house.id == currentHouse.id;
            return PopupMenuItem<String>(
              value: house.id,
              child: Row(
                children: [
                  Icon(
                    Icons.home_outlined,
                    size: AppIconSize.sm,
                    color: selected
                        ? Theme.of(context).colorScheme.primary
                        : null,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      house.name,
                      style: AppText.bodyMedium(context).copyWith(
                        fontWeight: selected ? FontWeight.w600 : null,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (selected)
                    Icon(
                      Icons.check,
                      size: AppIconSize.sm,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                ],
              ),
            );
          }).toList();
        },
        onSelected: (houseId) async {
          final house = houseProvider.houses.firstWhere((h) => h.id == houseId);
          houseProvider.switchHouse(house);
          await itemProvider.loadItems(houseId);
          if (!mounted || !context.mounted) return;
          await context.read<CategoryProvider>().loadCategories();
          if (!mounted || !context.mounted) return;
          await spaceProvider.loadSpaces(houseId);
          if (!mounted || !context.mounted) return;
          await context.read<TagProvider>().loadTags();
        },
      ),
    );
  }

  Widget _buildOverviewCards(BuildContext context, int totalItems,
      double totalValue, int expiredCount, int expiringCount) {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: _buildStatCard(
                context,
                '物品总数',
                '$totalItems件',
                Icons.inventory_2_outlined,
                Theme.of(context).colorScheme.primary,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: InkWell(
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const TotalValueItemsPage(),
                    ),
                  );
                },
                borderRadius: BorderRadius.circular(AppRadius.lg),
                child: _buildStatCard(
                  context,
                  '物品总价',
                  '¥${formatMoney(totalValue)}',
                  Icons.money_outlined,
                  Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
          ],
        ),
        // 真机反馈:指标区行距同步收紧 12→8
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const ExpiredItemsPage(isExpiring: false),
                    ),
                  );
                },
                borderRadius: BorderRadius.circular(AppRadius.lg),
                child: _buildStatCard(
                  context,
                  '已过期',
                  '$expiredCount件',
                  Icons.warning_outlined,
                  Theme.of(context).colorScheme.error,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: InkWell(
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const ExpiredItemsPage(isExpiring: true),
                    ),
                  );
                },
                borderRadius: BorderRadius.circular(AppRadius.lg),
                child: _buildStatCard(
                  context,
                  '即将过期',
                  '$expiringCount件',
                  Icons.schedule_outlined,
                  AppColors.of(context).warning,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// 近 30 天消耗卡：总数 + 日均 + 逐日趋势迷你图（数据来自 quantity_logs 流水）。
  Widget _buildConsumptionCard(BuildContext context) {
    return FutureBuilder<List<ConsumptionDay>>(
      future: _consumptionFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: AppSpacing.xl),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            ),
          );
        }
        if (snapshot.hasError) {
          // 统计卡片失败不阻塞整页，静默收起
          return const SizedBox.shrink();
        }
        final data = snapshot.data ?? const <ConsumptionDay>[];
        final total = data.fold<int>(0, (sum, d) => sum + d.consumed);
        final activeDays = data.where((d) => d.consumed > 0).length;
        final avg = activeDays > 0 ? total / activeDays : 0.0;
        final color = Theme.of(context).colorScheme.primary;
        final onSurfaceVariant =
            Theme.of(context).colorScheme.onSurfaceVariant;
        final maxDay =
            data.fold<int>(0, (m, d) => d.consumed > m ? d.consumed : m);

        return Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '近30天消耗',
                  style: AppText.bodySmall(context).copyWith(
                        color: onSurfaceVariant,
                      ),
                ),
                const SizedBox(height: 2),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '$total 件',
                      // v1.14.3 R25①：辅助层降 14sp，突出概览主数值
                      style: AppText.bodyMedium(context).copyWith(
                            fontWeight: FontWeight.w600,
                            color: color,
                          ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    // v1.15.3 C4：1.3× 字号下摘要行不再右溢出 13px
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Text(
                          activeDays > 0
                              ? '有消耗的 $activeDays 天，日均 ${avg.toStringAsFixed(1)} 件'
                              : '暂无消耗记录，加减数量后这里会生成趋势',
                          maxLines: 2,
                          style: AppText.bodySmall(context).copyWith(
                                color: onSurfaceVariant,
                              ),
                        ),
                      ),
                    ),
                  ],
                ),
                if (total > 0 && maxDay > 0) ...[
                  const SizedBox(height: AppSpacing.md),
                  SizedBox(
                    height: 56,
                    child: LineChart(
                      LineChartData(
                        minY: 0,
                        maxY: maxDay.toDouble() + 1,
                        gridData: const FlGridData(show: false),
                        titlesData: const FlTitlesData(show: false),
                        borderData: FlBorderData(show: false),
                        lineTouchData: const LineTouchData(enabled: false),
                        lineBarsData: [
                          LineChartBarData(
                            spots: [
                              for (var i = 0; i < data.length; i++)
                                FlSpot(i.toDouble(),
                                    data[i].consumed.toDouble()),
                            ],
                            isCurved: true,
                            barWidth: 2,
                            dotData: const FlDotData(show: false),
                            color: color,
                            belowBarData: BarAreaData(
                              show: true,
                              color: color.withValues(alpha: AppDataPalette.functionIconTint), // alpha: 数据色板淡填充
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildStatCard(BuildContext context, String title, String value,
      IconData icon, Color color) {    return Card(
      margin: EdgeInsets.zero,
      // 真机反馈:指标区 6 卡占位过多挤压下方图表,收紧行内留白
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: AppText.bodySmall(context).copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: 2),
            Text(
              value,
              // v1.14.3 R25①：概览卡主数值升 28sp，与辅助层拉开层级
              style: AppText.headlineMedium(context).copyWith(
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSecondaryIndicators(
      BuildContext context, int pendingValueItems, int? lowStockItems) {
    return Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const PendingValueItemsPage(),
                ),
              );
            },
            borderRadius: BorderRadius.circular(AppRadius.lg),
            child: Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '等待估值',
                      style: AppText.bodySmall(context).copyWith(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$pendingValueItems件',
                      // v1.14.3 R25①：次卡数值降为辅助层
                      style: AppText.bodyMedium(context).copyWith(
                            fontWeight: FontWeight.w600,
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: InkWell(
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const LowStockItemsPage(),
                ),
              );
            },
            borderRadius: BorderRadius.circular(AppRadius.lg),
            child: Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '库存不足',
                      style: AppText.bodySmall(context).copyWith(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                    const SizedBox(height: 2),
                    // v1.13.15 M14：未取到前显示占位「…」，不再假装 0 件
                    Text(
                      lowStockItems == null ? '…' : '$lowStockItems件',
                      // v1.14.3 R25①：次卡数值降为辅助层
                      style: AppText.bodyMedium(context).copyWith(
                            fontWeight: FontWeight.w600,
                            color: (lowStockItems ?? 0) > 0
                              ? AppColors.of(context).warning
                              : Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDimensionSelector(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _buildDimensionChip('按分类', 'category'),
          const SizedBox(width: AppSpacing.sm),
          _buildDimensionChip('按房间', 'space'),
          const SizedBox(width: AppSpacing.sm),
          _buildDimensionChip('按标签', 'tag'),
        ],
      ),
    );
  }

  Widget _buildDimensionChip(String label, String value) {
    final isSelected = _selectedDimension == value;
    // v1.7.18 P5：改用与首页一致的共享 AppFilterChip——
    // 36dp pill、无对钩（ChoiceChip 的 M3 默认对钩去掉）、配色描边统一。
    return AppFilterChip(
      label: label,
      selected: isSelected,
      onTap: () {
        if (!isSelected) {
          setState(() {
            _selectedDimension = value;
            _selectedPrimaryValue = null;
          });
        }
      },
    );
  }

  Widget _buildPieChart(BuildContext context, List<dynamic> items, SpaceProvider spaceProvider, String houseName) {
    if (items.isEmpty) {
      return Card(
        margin: EdgeInsets.zero,
        child: Container(
          height: 300,
          padding: const EdgeInsets.all(AppSpacing.xxl),
          child: Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.pie_chart_outline, size: AppIconSize.display, color: Theme.of(context).colorScheme.onSurfaceVariant),
                const SizedBox(height: AppSpacing.lg),
                Text(
                  '暂无数据',
                  style: AppText.bodyMedium(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final categoryData = _groupByDimension(items, _selectedDimension, spaceProvider, houseName);

    if (categoryData.isEmpty) {
      return Card(
        margin: EdgeInsets.zero,
        child: Container(
          height: 300,
          padding: const EdgeInsets.all(AppSpacing.xxl),
          child: Center(
            child: Text(
              '该维度暂无分类数据',
              style: AppText.bodyMedium(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ),
        ),
      );
    }

    final colors = _getColors(categoryData.keys.toList(),
        useCategoryIdentity: _selectedDimension == 'category');
    final total = categoryData.values.fold<int>(0, (sum, count) => sum + count);

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          children: [
            // v1.13.13 第 7 项（F3）：口径提示——按数量合计（混合单位仅供参考）；
            // 标签维度多标签物品按每个标签各计一次（合计可大于物品总数）。
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _selectedDimension == 'tag'
                    ? '按数量合计，混合单位仅供参考；多标签物品按每个标签各计一次'
                    : '按数量合计，混合单位仅供参考',
                style: AppText.bodySmall(context).copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            SizedBox(
              height: 250,
              child: PieChart(
                PieChartData(
                  pieTouchData: PieTouchData(
                    touchCallback: (FlTouchEvent event, PieTouchResponse? response) {
                      if (event is FlTapUpEvent && response != null && response.touchedSection != null) {
                        final index = response.touchedSection!.touchedSectionIndex;
                        final entries = categoryData.entries.toList();
                        if (index >= 0 && index < entries.length) {
                          final selected = entries[index].key;
                          setState(() {
                            _selectedPrimaryValue = _selectedPrimaryValue == selected ? null : selected;
                          });
                        }
                      }
                    },
                  ),
                  sections: categoryData.entries.toList().asMap().entries.map((entry) {
                    final index = entry.key;
                    final count = entry.value.value;
                    final percentage = total > 0 ? (count / total * 100).toStringAsFixed(1) : '0.0';
                    final isSelected = entry.value.key == _selectedPrimaryValue;

                    return PieChartSectionData(
                      color: colors[index],
                      value: count.toDouble(),
                      title: '$percentage%',
                      radius: isSelected ? 95 : 80,
                      // v1.8.1 F5：占比标签外置——扇区内标签（黑/白二选一）
                      // 在饱和中暗色上只有 4.6~6.7:1，观感浑浊（真机反馈）。
                      // 外置后标签落在卡片底色上，统一 onSurface，无对比度问题。
                      titlePositionPercentageOffset: 1.15,
                      titleStyle: AppText.bodySmall(context).copyWith(
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    );
                  }).toList(),
                  sectionsSpace: 2,
                  centerSpaceRadius: 40,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              children: categoryData.entries.toList().asMap().entries.map((entry) {
                final index = entry.key;
                final category = entry.value.key;
                final count = entry.value.value;
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: colors[index],
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Flexible(
                      child: Text(
                        '$category ($count)',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  Map<String, int> _groupByDimension(List<dynamic> items, String dimension, SpaceProvider spaceProvider, String houseName) {
    // v1.13.13 第 7 项（F3）：聚合口径下沉到 stats_aggregation.dart（纯函数可单测）——
    // 按数量合计、未分类/无标签保留在图例、多标签各计一次、空间缺失归「未知位置」不抛异常。
    switch (dimension) {
      case 'category':
        return aggregateByCategory(items);
      case 'space':
        return aggregateBySpace(items, _spaceNames(spaceProvider), _spaceParents(spaceProvider));
      case 'tag':
        return aggregateByTag(items);
      default:
        return aggregateByKeys(items, (item) => const ['其他']);
    }
  }

  Map<String, String> _spaceNames(SpaceProvider spaceProvider) =>
      {for (final s in spaceProvider.spaces) s.id: s.name};

  Map<String, String?> _spaceParents(SpaceProvider spaceProvider) =>
      {for (final s in spaceProvider.spaces) s.id: s.parentId};

  Widget _buildSecondaryPieChart(BuildContext context, List<dynamic> items, SpaceProvider spaceProvider, CategoryProvider categoryProvider, String houseName) {
    if (_selectedPrimaryValue == null) return const SizedBox();

    Map<String, int> secondaryData;
    String title;

    switch (_selectedDimension) {
      case 'category':
        secondaryData = _groupBySubcategory(items, _selectedPrimaryValue!, categoryProvider);
        title = '$_selectedPrimaryValue · 二级分类';
        break;
      case 'space':
        secondaryData = _groupBySubSpace(items, _selectedPrimaryValue!, spaceProvider);
        title = '$_selectedPrimaryValue · 空间分布';
        break;
      case 'tag':
        secondaryData = _groupByRelatedTags(items, _selectedPrimaryValue!);
        title = '$_selectedPrimaryValue · 关联标签';
        break;
      default:
        return const SizedBox();
    }

    if (secondaryData.isEmpty) {
      return Card(
        margin: EdgeInsets.zero,
        child: Container(
          height: 200,
          padding: const EdgeInsets.all(AppSpacing.xxl),
          child: Center(
            child: Text(
              '暂无二级数据',
              style: AppText.bodyMedium(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ),
        ),
      );
    }

    final colors = _getColors(secondaryData.keys.toList());
    final total = secondaryData.values.fold<int>(0, (sum, count) => sum + count);

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  title,
                  style: AppText.titleMedium(context),
                ),
                const Spacer(),
                IconButton(
                  tooltip: '取消选择',
                  icon: const Icon(Icons.close_outlined, size: AppIconSize.md),
                  onPressed: () {
                    setState(() {
                      _selectedPrimaryValue = null;
                    });
                  },
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            SizedBox(
              height: 200,
              child: PieChart(
                PieChartData(
                  sections: secondaryData.entries.toList().asMap().entries.map((entry) {
                    final index = entry.key;
                    final count = entry.value.value;
                    final percentage = total > 0 ? (count / total * 100).toStringAsFixed(1) : '0.0';

                    return PieChartSectionData(
                      color: colors[index],
                      value: count.toDouble(),
                      title: '$percentage%',
                      radius: 70,
                      // v1.8.1 F5：同上，标签外置（见第一处说明）。
                      titlePositionPercentageOffset: 1.15,
                      titleStyle: AppText.bodySmall(context).copyWith(
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    );
                  }).toList(),
                  sectionsSpace: 2,
                  centerSpaceRadius: 30,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              children: secondaryData.entries.toList().asMap().entries.map((entry) {
                final index = entry.key;
                final label = entry.value.key;
                final count = entry.value.value;
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: colors[index],
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Flexible(
                      child: Text(
                        '$label ($count)',
                        style: AppText.bodySmall(context),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  Map<String, int> _groupBySubcategory(List<dynamic> items, String categoryName, CategoryProvider categoryProvider) {
    final category = categoryProvider.categories.firstWhereOrNull((c) => c.name == categoryName);
    final subMap = <String, String>{};
    if (category != null) {
      for (final sub in categoryProvider.getSubcategoriesForCategory(category.id)) {
        subMap[sub.id] = sub.name;
      }
    }
    // v1.13.13 第 7 项：按数量合计；「未分类」也可下钻（无分类字典时落到未分类桶）
    return aggregateSubcategory(items, categoryName, subMap);
  }

  Map<String, int> _groupBySubSpace(List<dynamic> items, String topLevelSpaceNameValue, SpaceProvider spaceProvider) {
    // 顶层空间可能重名：沿用旧口径取第一个同名空间
    final top = spaceProvider.spaces.firstWhereOrNull((s) => s.name == topLevelSpaceNameValue);
    if (top == null) return {};
    // v1.13.13 第 7 项：按数量合计；多层子空间（孙空间）一并计入一级子空间，
    // 保证二级图各扇区合计 = 该顶层空间子树内的全部数量（旧实现只数直接子空间）
    return aggregateSubSpace(
      items,
      top.id,
      _spaceNames(spaceProvider),
      _spaceParents(spaceProvider),
    );
  }

  Map<String, int> _groupByRelatedTags(List<dynamic> items, String tagName) {
    // v1.13.13 第 7 项：按数量合计（与一级图同口径）
    return aggregateRelatedTags(items, tagName);
  }

  /// v1.15.0 A1（muse §A1）：按维度取色。
  /// - 分类维度：优先取 [AppDataPalette.category] 身份色（饼图与分类图标逐位同色）；
  ///   自定义分类 / 「未分类」不在表内 → 回退 chartSeries 循环（不用灰兜底，防撞色）。
  /// - 空间 / 标签 / 二级饼图：保持 chartSeries 序列色。
  List<Color> _getColors(List<String> keys, {bool useCategoryIdentity = false}) {
    const series = AppDataPalette.chartSeries;
    return List<Color>.generate(keys.length, (i) {
      if (useCategoryIdentity) {
        final dark = Theme.of(context).brightness == Brightness.dark;
        final id = dark
            ? AppDataPalette.categoryDark[keys[i]]
            : AppDataPalette.category[keys[i]];
        if (id != null) return id;
      }
      return series[i % series.length];
    });
  }

}
