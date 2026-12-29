import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../providers/item_provider.dart';
import '../../providers/house_provider.dart';
import '../../providers/attribute_provider.dart';
import '../../providers/space_provider.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../theme/app_text.dart';
import '../../theme/app_spacing.dart';
import '../../utils/prefs_namespace.dart';
import 'stats_aggregation.dart';

/// 断舍离助手（B 项 / v1.7.14，统计 Tab 第四张子页）：
/// 聚合「购买超过 X 天 且 使用次数 ≤ Y」的物品，辅助冷静决策。
/// - 留着：本会话隐藏并持久化，不再出现
/// - 犹豫：打标记沉底，下次再看
/// - 断舍：确认后移入回收站（走现有软删除，可反悔），累计释放价值
class DeclutterPage extends StatefulWidget {
  const DeclutterPage({super.key});

  @override
  State<DeclutterPage> createState() => _DeclutterPageState();
}

class _DeclutterPageState extends State<DeclutterPage> {
  static const String _keyDays = 'declutter_days';
  static const String _keyMaxUsage = 'declutter_max_usage';
  static const String _keyDismissed = 'declutter_dismissed_ids';
  static const String _keyHesitated = 'declutter_hesitated_ids';

  int _days = 365;
  int _maxUsage = 2;
  final Set<String> _dismissed = {};
  final Set<String> _hesitated = {};

  // 本次会话决断统计
  int _freedCount = 0;
  double _freedValue = 0;

  // 必须缓存：N+1 属性请求不能跟着 build 跑
  Future<List<_Candidate>>? _candidatesFuture;
  String? _candidatesHouseId;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final prefs = await NamespacedPrefs.getInstance();
    if (!mounted) return;
    setState(() {
      _days = prefs.getInt(_keyDays) ?? 365;
      _maxUsage = prefs.getInt(_keyMaxUsage) ?? 2;
      _dismissed.addAll(prefs.getStringList(_keyDismissed) ?? []);
      _hesitated.addAll(prefs.getStringList(_keyHesitated) ?? []);
      _candidatesFuture = null; // 阈值加载完成后再算
    });
  }

  Future<void> _persistIds(String key, Set<String> ids) async {
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setStringList(key, ids.toList());
  }

  Future<void> _setDays(int days) async {
    setState(() {
      _days = days;
      _candidatesFuture = null;
    });
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setInt(_keyDays, days);
  }

  Future<void> _setMaxUsage(int maxUsage) async {
    setState(() {
      _maxUsage = maxUsage;
      _candidatesFuture = null;
    });
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setInt(_keyMaxUsage, maxUsage);
  }

  @override
  Widget build(BuildContext context) {
    final currentHouse = context.read<HouseProvider>().currentHouse;
    return Scaffold(
      appBar: AppBar(
        title: const Text('断舍离助手'),
      ),
      body: currentHouse == null
          ? const EmptyStateView(
              icon: Icons.home_outlined,
              title: '未选择家庭',
              message: '请先在「我的」中选择家庭',
            )
          : _buildBody(context, currentHouse.id),
    );
  }

  Widget _buildBody(BuildContext context, String houseId) {
    final itemProvider = context.read<ItemProvider>();
    if (_candidatesHouseId != houseId || _candidatesFuture == null) {
      _candidatesHouseId = houseId;
      _candidatesFuture = _loadCandidates(
        itemProvider,
        houseId,
        context.read<AttributeProvider>(),
        excludedSpaceIds:
            excludedStatsSpaceIds(context.read<SpaceProvider>().spaces),
      );
    }

    return FutureBuilder<List<_Candidate>>(
      future: _candidatesFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return ErrorStateView(
            message: '未能加载物品数据',
            detail: snapshot.error.toString(),
            onRetry: () => setState(() => _candidatesFuture = null),
          );
        }

        final all = snapshot.data ?? [];
        final candidates = all.where((c) => !_dismissed.contains(c.item.id)).toList()
          ..sort((a, b) {
            // 犹豫的沉底；同级按持有天数降序
            final ha = _hesitated.contains(a.item.id) ? 1 : 0;
            final hb = _hesitated.contains(b.item.id) ? 1 : 0;
            if (ha != hb) return ha - hb;
            return b.daysOwned.compareTo(a.daysOwned);
          });

        // v1.13.14 第 6 项：长列表改懒加载（此前一次性构造全部候选卡）
        final hasFreed = _freedCount > 0;
        final bodyCount = candidates.isEmpty ? 1 : candidates.length;
        return ListView.builder(
          padding: const EdgeInsets.all(AppSpacing.lg),
          itemCount: 2 + bodyCount + (hasFreed ? 2 : 0),
          itemBuilder: (context, index) {
            if (index == 0) return _buildThresholdCard(context);
            if (index == 1) return const SizedBox(height: AppSpacing.lg);
            if (index < 2 + bodyCount) {
              if (candidates.isEmpty) {
                return EmptyStateView(
                  icon: Icons.spa_outlined,
                  title: '没有符合条件的项目',
                  message: '没有「购买超过 $_days 天且使用 ≤ $_maxUsage 次」的物品，'
                      '可调上方阈值再看\n\n'
                      '提示：使用次数属性已启用但未记值的物品不参与判定，补记后自动纳入',
                );
              }
              final c = candidates[index - 2];
              return KeyedSubtree(
                key: ValueKey('declutter-${c.item.id}'),
                child: _buildCandidateCard(context, c),
              );
            }
            if (index == 2 + bodyCount) {
              return const SizedBox(height: AppSpacing.lg);
            }
            return Card(
              color: Theme.of(context).colorScheme.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Text(
                  '本次决断 $_freedCount 件 · 释放价值 ¥${_freedValue.toStringAsFixed(2)}',
                  style: AppText.titleMedium(context),
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// 阈值卡：持有天数 X / 使用次数上限 Y，Chip 可调。
  Widget _buildThresholdCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('筛选条件', style: AppText.titleMedium(context)),
            const SizedBox(height: AppSpacing.sm),
            const Text('购买超过'),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: 8,
              children: [180, 365, 730].map((d) {
                // v1.7.26 P3-declutter：收口到统一 chip 色板（无对钩/描边/bodySmall）
                return ChoiceChip(
                  label: Text('$d 天', style: AppText.bodySmall(context)),
                  selected: _days == d,
                  showCheckmark: false,
                  selectedColor: Theme.of(context).colorScheme.primaryContainer,
                  backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
                  side: BorderSide(
                    color: _days == d
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.outlineVariant,
                  ),
                  onSelected: (_) => _setDays(d),
                );
              }).toList(),
            ),
            const SizedBox(height: AppSpacing.md),
            const Text('且使用次数 ≤'),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: 8,
              children: [1, 2, 5].map((u) {
                return ChoiceChip(
                  label: Text('$u 次', style: AppText.bodySmall(context)),
                  selected: _maxUsage == u,
                  showCheckmark: false,
                  selectedColor: Theme.of(context).colorScheme.primaryContainer,
                  backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
                  side: BorderSide(
                    color: _maxUsage == u
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.outlineVariant,
                  ),
                  onSelected: (_) => _setMaxUsage(u),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCandidateCard(BuildContext context, _Candidate c) {
    final item = c.item;
    final hesitated = _hesitated.contains(item.id);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    item.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.titleMedium(context),
                  ),
                ),
                if (hesitated)
                  Chip(
                    label: const Text('犹豫'),
                    visualDensity: VisualDensity.compact,
                    onDeleted: () async {
                      _hesitated.remove(item.id);
                      await _persistIds(_keyHesitated, _hesitated);
                      if (mounted) setState(() {});
                    },
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '购于 ${c.daysOwned} 天前 · 用过 ${c.usageCount ?? 0} 次'
              ' · 价值 ¥${((item.price ?? 0) * item.quantity).toStringAsFixed(2)}',
              style: AppText.bodySmall(context).copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  // v1.14.0 F3：留着可撤销（SnackBar 提供「撤销」）
                  onPressed: () async {
                    _dismissed.add(item.id);
                    await _persistIds(_keyDismissed, _dismissed);
                    if (!mounted) return;
                    setState(() {});
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('已标记「留着」：${item.name}'),
                        action: SnackBarAction(
                          label: '撤销',
                          onPressed: () async {
                            _dismissed.remove(item.id);
                            await _persistIds(_keyDismissed, _dismissed);
                            if (mounted) setState(() {});
                          },
                        ),
                      ),
                    );
                  },
                  child: const Text('留着'),
                ),
                const SizedBox(width: AppSpacing.xs),
                TextButton(
                  onPressed: hesitated
                      ? null
                      : () async {
                          _hesitated.add(item.id);
                          await _persistIds(_keyHesitated, _hesitated);
                          if (mounted) setState(() {});
                        },
                  child: const Text('犹豫'),
                ),
                const SizedBox(width: AppSpacing.xs),
                FilledButton.tonal(
                  onPressed: () => _declutter(context, c),
                  child: const Text('断舍'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 断舍：确认后移入回收站（软删除，可从回收站恢复）。
  Future<void> _declutter(BuildContext context, _Candidate c) async {
    final item = c.item;
    final confirmed = await showActionConfirmDialog(
      context: context,
      title: '断舍离「${item.name}」',
      message: '将移入回收站（可在回收站恢复）。\n'
          '价值 ¥${((item.price ?? 0) * item.quantity).toStringAsFixed(2)}。',
      confirmLabel: '移入回收站',
      // 断舍离是可逆软删（回收站可恢复），不用危险语义，避免读屏谎报"无法撤销"
      danger: false,
    );
    if (confirmed != true || !context.mounted) return;
    final itemProvider = context.read<ItemProvider>();
    final messenger = ScaffoldMessenger.of(context);
    final (ok, failed) = await itemProvider.deleteItems([item]);
    if (!mounted) return;
    if (ok > 0) {
      setState(() {
        _freedCount++;
        _freedValue += (item.price ?? 0) * item.quantity;
        _dismissed.add(item.id); // 移回收站后不再出现在清单
      });
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            failed > 0 ? '已断舍 1 件（另有 $failed 件失败）' : '「${item.name}」已移入回收站',
          ),
        ),
      );
    } else {
      messenger.showSnackBar(
        const SnackBar(content: Text('操作失败，请检查网络后重试')),
      );
    }
  }

  Future<List<_Candidate>> _loadCandidates(
    ItemProvider itemProvider,
    String houseId,
    AttributeProvider attributeProvider, {
    Set<String> excludedSpaceIds = const <String>{},
  }) async {
    // 属性 id 解析一次（购买日期 / 使用次数是元数据属性，按名字找 id）
    String? purchaseAttrId;
    String? usageAttrId;
    for (final a in attributeProvider.attributes) {
      if (a.name == '购买日期') purchaseAttrId = a.id;
      if (a.name == '使用次数') usageAttrId = a.id;
    }

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final candidates = <_Candidate>[];

    // v1.13.14 第 1 项：断舍离候选按全量物品取，不受首页筛选影响
    // v1.13.15 M1：同统计口径排除回收站/垃圾桶（pending 待整理仍计入）
    final items = filterStatsItems(
      itemProvider.allItemsSnapshot,
      houseId: houseId,
      excludedSpaceIds: excludedSpaceIds,
    );
    for (final item in items) {
      if (purchaseAttrId == null && usageAttrId == null) break;
      final attrs = await itemProvider.getItemAttributes(item.id);

      DateTime? purchaseDate;
      if (purchaseAttrId != null) {
        final dateStr = attrs[purchaseAttrId];
        if (dateStr != null && dateStr.isNotEmpty) {
          purchaseDate = DateTime.tryParse(dateStr);
        }
      }
      int? usageCount;
      if (usageAttrId != null) {
        final countStr = attrs[usageAttrId];
        if (countStr != null && countStr.isNotEmpty) {
          usageCount = int.tryParse(countStr);
        }
      }

      // 无任何参考数据的物品不进清单（避免空跑误伤）
      if (purchaseDate == null && usageCount == null) continue;

      // v1.7.16 B1 口径（宁缺勿误）：使用次数属性已启用但该物品未记值
      // → 使用维度不可判定，排除候选（防止常用物品因"没记录"被当成 0 次误伤）。
      // 属性未启用（无数据源）时退化为仅按持有天数单维度判定，行为不变。
      if (usageAttrId != null && usageCount == null) continue;

      final daysOwned = purchaseDate == null
          ? -1
          : today.difference(
              DateTime(purchaseDate.year, purchaseDate.month, purchaseDate.day)).inDays;
      final usage = usageCount ?? 0;

      final meetsDays = purchaseDate != null && daysOwned >= _days;
      final meetsUsage = usage <= _maxUsage;
      if (meetsDays && meetsUsage) {
        candidates.add(_Candidate(
          item: item,
          daysOwned: daysOwned,
          usageCount: usageCount,
        ));
      }
    }
    return candidates;
  }
}

class _Candidate {
  final Item item;
  final int daysOwned;
  final int? usageCount;

  const _Candidate({
    required this.item,
    required this.daysOwned,
    this.usageCount,
  });
}
