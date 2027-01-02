import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../item/item_detail_page.dart';
import '../../providers/item_provider.dart';
import '../../providers/space_provider.dart';
import '../../widgets/space_target_selector.dart';
import '../../providers/attribute_provider.dart';
import '../../providers/house_provider.dart';
import '../../models/models.dart';
import '../../utils/quantity_actions.dart';
import '../../utils/money_format.dart';
import '../../widgets/item_thumbnail.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/slidable_action_button.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/batch_feedback.dart';
import '../../widgets/batch_progress.dart';
import '../../theme/app_text.dart';
import '../../widgets/empty_state_view.dart';
import '../../theme/app_spacing.dart';
import '../../services/asset_report_service.dart';
import '../../theme/app_shape.dart';
import '../../domain/expiry_filter.dart';

class TotalValueItemsPage extends StatefulWidget {
  const TotalValueItemsPage({super.key});

  @override
  State<TotalValueItemsPage> createState() => _TotalValueItemsPageState();
}

class _TotalValueItemsPageState extends State<TotalValueItemsPage> {
  bool _isSelectionMode = false;
  // v1.15.0 R24⑥：资产清单导出态（防抖 + 按钮进度）
  bool _isExporting = false;
  final Set<String> _selectedItemIds = {};

  void _toggleSelectionMode() {
    setState(() {
      _isSelectionMode = !_isSelectionMode;
      if (!_isSelectionMode) {
        _selectedItemIds.clear();
      }
    });
  }

  void _toggleItemSelection(String itemId) {
    setState(() {
      if (_selectedItemIds.contains(itemId)) {
        _selectedItemIds.remove(itemId);
        if (_selectedItemIds.isEmpty) {
          _isSelectionMode = false;
        }
      } else {
        _selectedItemIds.add(itemId);
      }
    });
  }

  void _selectAll(List<Item> items) {
    setState(() {
      final allSelected = items.isNotEmpty &&
          items.every((item) => _selectedItemIds.contains(item.id));
      if (allSelected) {
        _selectedItemIds.clear();
      } else {
        _selectedItemIds.addAll(items.map((item) => item.id));
      }
    });
  }

  Future<void> _batchMoveItems(BuildContext context, ItemProvider itemProvider,
      SpaceProvider spaceProvider) async {
    final selectedItems = itemProvider.allItems
        .where((item) => _selectedItemIds.contains(item.id))
        .toList();
    if (selectedItems.isEmpty) return;

    final result = await SpaceTargetSelector.show(
      context: context,
      spaceProvider: spaceProvider,
      houseId: selectedItems.first.houseId,
      title: '选择目标空间',
      itemCount: selectedItems.length,
    );

    if (result != null) {
      if (!mounted || !context.mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      final progress = showBatchProgress(context,
          label: '移动中', total: selectedItems.length);
      final (ok, failed) = await itemProvider.moveItems(
        selectedItems,
        result,
        onProgress: (done, _) => progress.update(done),
        shouldContinue: progress.shouldContinue,
      );
      final cancelled = progress.isCancelled;
      progress.dismiss();
      _toggleSelectionMode();
      messenger.showSnackBar(
        SnackBar(content: Text(batchResultMessage(
          actionLabel: '已移动', ok: ok, failed: failed, cancelled: cancelled,
        ))),
      );
    }
  }

  Future<void> _batchDeleteItems(BuildContext context, ItemProvider itemProvider,
      SpaceProvider spaceProvider) async {
    final selectedItems = itemProvider.allItems
        .where((item) => _selectedItemIds.contains(item.id))
        .toList();
    if (selectedItems.isEmpty) return;

    final isFromRecycleOrTrash = selectedItems.every((item) {
      final space = spaceProvider.spaces.firstWhere(
        (s) => s.id == item.spaceId,
        orElse: () => Space(
            id: '',
            houseId: '',
            name: '',
            type: '',
            parentId: null,
            icon: null,
            createdAt: DateTime.now(),
            updatedAt: DateTime.now()),
      );
      return space.type == 'recycle' || space.type == 'trash';
    });

    final confirmed = await showActionConfirmDialog(
      context: context,
      title: isFromRecycleOrTrash ? '彻底删除' : '移至回收站',
      message: isFromRecycleOrTrash
          ? '以下 ${selectedItems.length} 件将彻底删除：\n'
              '${formatDeleteTargets(selectedItems, spaceProvider)}\n\n此操作无法撤销。'
          : '以下 ${selectedItems.length} 件将移入回收站：\n'
              '${formatDeleteTargets(selectedItems, spaceProvider)}',
      confirmLabel: isFromRecycleOrTrash ? '彻底删除' : '移至回收站',
      danger: isFromRecycleOrTrash,
    );

    if (confirmed ?? false) {
      if (!mounted || !context.mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      final progress = showBatchProgress(context, label: '处理中', total: selectedItems.length);
      final (ok, failed) = await itemProvider.deleteItems(
        selectedItems,
        permanent: isFromRecycleOrTrash,
        onProgress: (done, _) => progress.update(done),
        shouldContinue: progress.shouldContinue,
      );
      final cancelled = progress.isCancelled;
      progress.dismiss();
      _toggleSelectionMode();
      messenger.showSnackBar(
        SnackBar(content: Text(batchResultMessage(
          actionLabel: '已处理', ok: ok, failed: failed, cancelled: cancelled,
        ))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Consumer3<HouseProvider, ItemProvider, SpaceProvider>(
      builder: (context, houseProvider, itemProvider, spaceProvider, _) {
        final currentHouse = houseProvider.currentHouse;
        if (currentHouse == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('物品总价')),
            body: ErrorStateView(
              message: '未能加载家庭信息',
              detail: houseProvider.loadError ??
                  AppCopy.serverConnectionHint,
              onRetry: () => houseProvider.init(),
            ),
          );
        }

        // v1.13.14 第 1 项：总价值按全量物品统计，不受首页筛选影响
        // v1.13.15 M1：排除回收站/垃圾桶（pending 待整理仍计入）
        final items = filterStatsItems(
          itemProvider.allItemsSnapshot,
          houseId: currentHouse.id,
          excludedSpaceIds: excludedStatsSpaceIds(spaceProvider.spaces),
        ).where((item) => item.price != null).toList();

        items.sort((a, b) {
          final totalA = (a.price ?? 0) * a.quantity;
          final totalB = (b.price ?? 0) * b.quantity;
          return totalB.compareTo(totalA);
        });

        return PopScope(
          canPop: !_isSelectionMode,
          onPopInvokedWithResult: (bool didPop, Object? result) {
            if (!didPop && _isSelectionMode) {
              _toggleSelectionMode();
            }
          },
          child: Scaffold(
            appBar: _isSelectionMode
                ? AppBar(
                    leading: IconButton(
                      tooltip: '退出多选',
                      icon: const Icon(Icons.close_outlined),
                      onPressed: _toggleSelectionMode,
                    ),
                    title: Text('已选择 ${_selectedItemIds.length} 个物品'),
                    actions: [
                      IconButton(
                        icon: const Icon(Icons.select_all_outlined),
                        onPressed: () => _selectAll(items),
                        tooltip: '全选',
                      ),
                      IconButton(
                        icon: const Icon(Icons.drive_file_move_outlined),
                        onPressed: _selectedItemIds.isEmpty
                            ? null
                            : () => _batchMoveItems(context, itemProvider, spaceProvider),
                        tooltip: '移动',
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outlined),
                        onPressed: _selectedItemIds.isEmpty
                            ? null
                            : () => _batchDeleteItems(context, itemProvider, spaceProvider),
                        tooltip: '删除',
                      ),
                    ],
                  )
                : AppBar(
                    title: const Text('物品总价'),
                    actions: [
                      // v1.11.9 改动 2：导出资产清单 PDF（仅已估值物品，与页面口径一致）
                      IconButton(
                        icon: _isExporting
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.picture_as_pdf_outlined),
                        tooltip: '导出资产清单',
                        // v1.15.0 R24⑥：导出中禁点（防抖）
                        onPressed: _isExporting
                            ? null
                            : () => _exportAssetReport(
                                  context, items, currentHouse.name, spaceProvider.spaces,
                                ),
                      ),
                    ],
                  ),
            body: items.isEmpty
                ? const EmptyStateView(
                    icon: Icons.money_outlined,
                    title: '暂无已估值的物品',
                    // v1.16 V1-5 §4.1 #20：补指路 message。
                    message: '给物品填单价后会出现在这里',
                  )
                : SlidableAutoCloseBehavior(
                    child: ListView.builder(
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      itemCount: items.length + 1,
                      itemBuilder: (context, index) {
                        if (index == 0) {
                          return _buildSummaryCard(context, items);
                        }
                        return _buildItemCard(context, items[index - 1], itemProvider, spaceProvider);
                      },
                    ),
                  ),
          ),
        );
      },
    );
  }

  /// v1.11.9 改动 2：导出资产清单 PDF 并分享。
  /// 口径与页面一致（仅已估值物品），总价按 (price ?? 0) * quantity 汇总。
  Future<void> _exportAssetReport(
    BuildContext context,
    List<Item> items,
    String houseName,
    List<Space> spaces,
  ) async {
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('暂无已估值的物品可导出')),
      );
      return;
    }
    // v1.15.0 R24⑥：导出进行中重复点击直接忽略（防抖）
    if (_isExporting) return;
    double total = 0;
    for (final it in items) {
      total += (it.price ?? 0) * it.quantity;
    }
    setState(() => _isExporting = true);
    File? file;
    try {
      final bytes = await AssetReportService().build(
        items: items,
        spaces: spaces,
        houseName: houseName,
        totalValue: total,
      );
      final dir = await getApplicationDocumentsDirectory();
      final safeName = houseName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      file = File(
        '${dir.path}/资产清单_${safeName}_${DateTime.now().millisecondsSinceEpoch}.pdf',
      );
      await file.writeAsBytes(bytes);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'application/pdf')],
          subject: '$houseName 资产清单',
          text: '资产清单已生成，共 ${items.length} 种物品',
        ),
      );
    } catch (e) {
      if (context.mounted) {
        showFriendlyError(context, e.toString(), prefix: '导出失败：');
      }
    } finally {
      // v1.15.0 R24⑥：导出后回收临时 PDF，避免文档目录累积
      if (file != null) {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Widget _buildSummaryCard(BuildContext context, List<Item> items) {
    // 计算所有物品的总价
    double totalPrice = 0;
    for (var item in items) {
      totalPrice += (item.price ?? 0) * item.quantity;
    }

    // v1.13.8 第 7 项：同步读属性缓存计算日均成本
    {
      double totalDailyCost = 0;
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      for (final item in items) {
        final purchaseDate = _getPurchaseDate(item.id);
        if (purchaseDate != null) {
          final purchaseDay = DateTime(
            purchaseDate.year,
            purchaseDate.month,
            purchaseDate.day,
          );
          final daysOwned = today.difference(purchaseDay).inDays;
          if (daysOwned >= 0) {
            final itemTotalPrice = (item.price ?? 0) * item.quantity;
            totalDailyCost += itemTotalPrice / (daysOwned == 0 ? 1 : daysOwned);
          }
        }
      }

        return Card(
          margin: const EdgeInsets.only(bottom: AppSpacing.lg),
          color: Theme.of(context).colorScheme.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '物品总价',
                        style: AppText.bodyMedium(context).copyWith(color: Theme.of(context).colorScheme.onPrimaryContainer),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        '¥${formatMoney(totalPrice)}',
                        style: AppText.headlineMedium(context).copyWith(fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.onPrimaryContainer),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '日均成本',
                        style: AppText.bodyMedium(context).copyWith(color: Theme.of(context).colorScheme.onPrimaryContainer),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        totalDailyCost > 0
                            ? formatCurrency(totalDailyCost)
                            : '—',
                        style: AppText.headlineMedium(context).copyWith(fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.onPrimaryContainer),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
    }
  }

  Widget _buildItemCard(BuildContext context, Item item, ItemProvider itemProvider, SpaceProvider spaceProvider) {
    final totalPrice = (item.price ?? 0) * item.quantity;
    final isSelected = _selectedItemIds.contains(item.id);

    if (_isSelectionMode) {
      return Card(
        margin: const EdgeInsets.only(bottom: AppSpacing.md),
        color: isSelected ? Theme.of(context).colorScheme.primaryContainer : null,
        shape: AppShape.card(BorderRadius.circular(AppRadius.md)),
        child: ListTile(
          leading: Checkbox(
            value: isSelected,
            onChanged: (value) => _toggleItemSelection(item.id),
          ),
          title: Text(item.name),
          subtitle: Text(
            '¥${formatMoney(totalPrice)}',
            style: AppText.bodyMedium(context).copyWith(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w500),
          ),
          onTap: () => _toggleItemSelection(item.id),
        ),
      );
    }

    return Slidable(
      key: ValueKey(item.id),
      groupTag: 'tidy_stats_items',
      // 恒定映射（§4.9，U1）：与待整理页一致——右 = -1/+1，左 = 复制/拆分。
      // 原「使用+1」下沉详情页数量流水卡。
      startActionPane: ActionPane(
        motion: const ScrollMotion(),
        extentRatio: 0.32,
        children: [
          SlidableActionButton(
            onPressed: (ctx) async {
              // 数量=1 时 -1 会把物品移入回收站（服务端清零自动回收），
              // 与首页/其他统计页同构：先确认再执行，避免静默删除。
              // v1.8.4 J 组：确认框附注可恢复性；±1 走共享反馈（触感+SnackBar）。
              if (item.quantity <= 1) {
                final confirmed = await showActionConfirmDialog(
                  context: ctx,
                  title: '移至回收站',
                  message: '"${item.name}"数量为 1，减少后将移入回收站。',
                  confirmLabel: '移至回收站',
                  danger: true,
                  dangerNote: '可在回收站找回',
                );
                if (confirmed != true || !ctx.mounted) return;
              }
              await quickAdjustQuantity(ctx, item, itemProvider, delta: -1);
            },
            backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
            foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
            label: '-1',
            semanticsLabel: item.quantity <= 1 ? '移入回收站' : '减少数量',
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          SlidableActionButton(
            onPressed: (ctx) async {
              await quickAdjustQuantity(ctx, item, itemProvider, delta: 1);
            },
            backgroundColor: Theme.of(context).colorScheme.primaryContainer,
            foregroundColor: Theme.of(context).colorScheme.onPrimaryContainer,
            label: '+1',
            semanticsLabel: '增加数量',
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
        ],
      ),
      endActionPane: ActionPane(
        motion: const ScrollMotion(),
        // 恒定映射（§4.9）：2 个动作固定 0.32
        extentRatio: 0.32,
        children: [
          SlidableActionButton(
            onPressed: (ctx) {
              Navigator.push(
                ctx,
                MaterialPageRoute(
                  builder: (context) => ItemDetailPage(item: item, isCopy: true),
                ),
              );
            },
            backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
            foregroundColor: Theme.of(context).colorScheme.tertiary,
            icon: Icons.copy_outlined,
            label: '复制',
            semanticsLabel: '复制物品',
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          SlidableActionButton(
            onPressed: (ctx) {
              Navigator.push(
                ctx,
                MaterialPageRoute(
                  builder: (context) => ItemDetailPage(item: item, isSplit: true),
                ),
              );
            },
            backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
            foregroundColor: Theme.of(context).colorScheme.tertiary,
            icon: Icons.cut_outlined,
            label: '拆分',
            semanticsLabel: '拆分物品',
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
        ],
      ),
      child: Card(
        margin: const EdgeInsets.only(bottom: AppSpacing.md),
        child: InkWell(
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => ItemDetailPage(item: item),
              ),
            );
          },
          onLongPress: () {
            _toggleSelectionMode();
            _toggleItemSelection(item.id);
          },
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Row(
              children: [
                _buildItemImage(context, item),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        style: AppText.titleMedium(context).copyWith(fontWeight: FontWeight.w500),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      _buildOwnershipInfo(context, item, totalPrice),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Flexible(
                  child: Text(
                    '¥${formatMoney(totalPrice)}',
                    style: AppText.titleMedium(context).copyWith(fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.primary),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildOwnershipInfo(BuildContext context, Item item, double totalPrice) {
    {
      final purchaseDate = _getPurchaseDate(item.id);
      final usageCount = _getUsageCount(item.id);

        final children = <Widget>[];

        if (purchaseDate == null && usageCount == null) {
          children.add(
            Text(
              // v1.13.15 M12：未估价不显示 ¥0.00，统一 formatCurrency
              '${item.price == null ? '未估价' : formatCurrency(item.price!)} × ${item.quantity}件',
              style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          );
        }

        if (purchaseDate != null) {
          final now = DateTime.now();
          final today = DateTime(now.year, now.month, now.day);
          final purchaseDay = DateTime(purchaseDate.year, purchaseDate.month, purchaseDate.day);
          final daysOwned = today.difference(purchaseDay).inDays;

          if (daysOwned >= 0) {
            final dailyCost = totalPrice / (daysOwned == 0 ? 1 : daysOwned);
            children.add(
              Text(
                '${formatCurrency(dailyCost)} × $daysOwned天',
                style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                overflow: TextOverflow.ellipsis,
              ),
            );
          }
        }

        if (usageCount != null && usageCount > 0) {
          final costPerUse = totalPrice / usageCount;
          children.add(
            Text(
              '${formatCurrency(costPerUse)} × $usageCount次',
              style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              overflow: TextOverflow.ellipsis,
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        );
    }
  }

  DateTime? _getPurchaseDate(String itemId) {
    final attributeProvider = context.read<AttributeProvider>();
    final itemProvider = context.read<ItemProvider>();

    final purchaseDateAttr = attributeProvider.attributes.firstWhere(
      (a) => a.name == '购买日期',
      orElse: () => Attribute(
        id: '',
        houseId: '',
        name: '',
        type: '',
        hint: null,
        options: null,
        required: false,
        sortOrder: 0,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    );

    if (purchaseDateAttr.id.isEmpty) return null;

    final attrs = itemProvider.attributesOf(itemId);
    final dateStr = attrs[purchaseDateAttr.id];
    if (dateStr == null || dateStr.isEmpty) return null;

    try {
      return DateTime.parse(dateStr);
    } catch (_) {
      return null;
    }
  }

  int? _getUsageCount(String itemId) {
    final attributeProvider = context.read<AttributeProvider>();
    final itemProvider = context.read<ItemProvider>();

    final usageCountAttr = attributeProvider.attributes.firstWhere(
      (a) => a.name == '使用次数',
      orElse: () => Attribute(
        id: '',
        houseId: '',
        name: '',
        type: '',
        hint: null,
        options: null,
        required: false,
        sortOrder: 0,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    );

    if (usageCountAttr.id.isEmpty) return null;

    final attrs = itemProvider.attributesOf(itemId);
    final countStr = attrs[usageCountAttr.id];
    if (countStr == null || countStr.isEmpty) return null;

    return int.tryParse(countStr);
  }

  Widget _buildItemImage(BuildContext context, Item item) {
    return ItemThumbnail(imagePath: item.imagePath, category: item.category, size: 48);
  }
}
