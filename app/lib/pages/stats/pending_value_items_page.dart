import 'package:flutter/material.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:provider/provider.dart';
import '../home/restock_page.dart';
import '../item/item_detail_page.dart';
import '../../providers/item_provider.dart';
import '../../providers/space_provider.dart';
import '../../providers/house_provider.dart';
import '../../models/models.dart';
import '../../utils/quantity_actions.dart';
import '../../widgets/space_target_selector.dart';
import '../../widgets/item_thumbnail.dart';
import '../../widgets/photo_preview.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/slidable_action_button.dart';
import '../../widgets/batch_feedback.dart';
import '../../widgets/batch_progress.dart';
import '../../providers/settings_provider.dart';
import '../../domain/expiry_semantics.dart';
import '../../theme/app_text.dart';
import '../../widgets/empty_state_view.dart';
import '../../theme/app_spacing.dart';
import '../../domain/expiry_filter.dart';

class PendingValueItemsPage extends StatefulWidget {
  const PendingValueItemsPage({super.key});

  @override
  State<PendingValueItemsPage> createState() => _PendingValueItemsPageState();
}

class _PendingValueItemsPageState extends State<PendingValueItemsPage> {
  bool _isSelectionMode = false;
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
    final selectedItems = itemProvider.items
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
      if (!mounted) return;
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
    final selectedItems = itemProvider.items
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
      if (!mounted) return;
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
    return PopScope(
      canPop: !_isSelectionMode,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop && _isSelectionMode) {
          _toggleSelectionMode();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_isSelectionMode ? '已选择 ${_selectedItemIds.length} 个物品' : '等待估值'),
          leading: _isSelectionMode
              ? IconButton(
                tooltip: '退出多选',
                  icon: const Icon(Icons.close_outlined),
                  onPressed: _toggleSelectionMode,
                )
              : null,
          actions: _isSelectionMode
              ? [
                  IconButton(
                    icon: const Icon(Icons.select_all_outlined),
                    onPressed: () {
                      final itemProvider = Provider.of<ItemProvider>(context, listen: false);
                      final houseProvider = Provider.of<HouseProvider>(context, listen: false);
                      final spaceProvider = Provider.of<SpaceProvider>(context, listen: false);
                      final currentHouse = houseProvider.currentHouse;
                      if (currentHouse == null) return;
                      // v1.13.14 第 1 项：按全量物品统计待估值
                      // v1.13.15 M1：排除回收站/垃圾桶（pending 待整理仍计入）
                      final items = filterStatsItems(
                        itemProvider.allItemsSnapshot,
                        houseId: currentHouse.id,
                        excludedSpaceIds: excludedStatsSpaceIds(spaceProvider.spaces),
                      ).where((item) => item.price == null).toList();
                      _selectAll(items);
                    },
                    tooltip: '全选',
                  ),
                  IconButton(
                    icon: const Icon(Icons.drive_file_move_outlined),
                    onPressed: () {
                      final itemProvider = Provider.of<ItemProvider>(context, listen: false);
                      final spaceProvider = Provider.of<SpaceProvider>(context, listen: false);
                      _batchMoveItems(context, itemProvider, spaceProvider);
                    },
                    tooltip: '移动',
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outlined),
                    onPressed: () {
                      final itemProvider = Provider.of<ItemProvider>(context, listen: false);
                      final spaceProvider = Provider.of<SpaceProvider>(context, listen: false);
                      _batchDeleteItems(context, itemProvider, spaceProvider);
                    },
                    tooltip: '删除',
                  ),
                ]
              : null,
        ),
        body: Consumer3<HouseProvider, ItemProvider, SpaceProvider>(
        builder: (context, houseProvider, itemProvider, spaceProvider, _) {
          final currentHouse = houseProvider.currentHouse;
          if (currentHouse == null) {
            return ErrorStateView(
              message: '未能加载家庭信息',
              detail: houseProvider.loadError ??
                  AppCopy.serverConnectionHint,
              onRetry: () => houseProvider.init(),
            );
          }

          // v1.13.14 第 1 项：按全量物品统计待估值
          // v1.13.15 M1：排除回收站/垃圾桶（pending 待整理仍计入）
          final items = filterStatsItems(
            itemProvider.allItemsSnapshot,
            houseId: currentHouse.id,
            excludedSpaceIds: excludedStatsSpaceIds(spaceProvider.spaces),
          ).where((item) => item.price == null).toList();

          if (items.isEmpty) {
            return const EmptyStateView(
              icon: Icons.money_outlined,
              title: '暂无等待估值的物品',
            );
          }

          return SlidableAutoCloseBehavior(
            child: ListView.builder(
              padding: const EdgeInsets.all(AppSpacing.lg),
              itemCount: items.length,
              itemBuilder: (context, index) {
                return _buildItemCard(context, items[index], itemProvider, spaceProvider);
              },
            ),
          );
        },
      ),
      ),
    );
  }

  Widget _buildItemCard(BuildContext context, Item item, ItemProvider itemProvider, SpaceProvider spaceProvider) {
    final space = spaceProvider.spaces.firstWhere(
      (s) => s.id == item.spaceId,
      orElse: () => Space(id: '', houseId: '', name: '未知', type: '', parentId: null, icon: null, createdAt: DateTime.now(), updatedAt: DateTime.now()),
    );
    final isExpired = isExpiredByCalendarDay(item);
    final isSelected = _selectedItemIds.contains(item.id);

    if (_isSelectionMode) {
      return Card(
        margin: const EdgeInsets.only(bottom: AppSpacing.md),
        color: isSelected ? Theme.of(context).colorScheme.primaryContainer : null,
        child: ListTile(
          leading: Checkbox(
            value: isSelected,
            onChanged: (value) => _toggleItemSelection(item.id),
          ),
          title: Text(item.name),
          subtitle: Text(
            '${space.name} ×${item.quantity}',
            style: AppText.bodySmall(context),
          ),
          trailing: _buildExpireText(context, item),
          onTap: () => _toggleItemSelection(item.id),
        ),
      );
    }

    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Slidable(
        groupTag: 'tidy_stats_items',
        startActionPane: _buildLeftSlideActions(context, item, itemProvider, spaceProvider, isExpired),
        endActionPane: _buildRightSlideActions(context, item, itemProvider, spaceProvider, isExpired),
        child: ListTile(
          leading: _buildItemImage(context, item),
          title: Text(item.name),
          subtitle: Text(
            '${space.name} ×${item.quantity}',
            style: AppText.bodySmall(context),
          ),
          trailing: _buildExpireText(context, item),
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
        ),
      ),
    );
  }

  ActionPane? _buildLeftSlideActions(BuildContext context, Item item, ItemProvider itemProvider,
      SpaceProvider spaceProvider, bool isExpired) {
    if (isExpired) {
      return null;
    }
    return ActionPane(
      motion: const ScrollMotion(),
      extentRatio: 0.32,
      children: [
        SlidableActionButton(
          onPressed: (ctx) async {
            if (item.quantity <= 1) {
              _showConfirmDialog(ctx, '移至回收站',
                  '确定将物品移至回收站吗？', () async {
                await _moveToRecycleBin(ctx, item, itemProvider, spaceProvider);
              }, danger: true, dangerNote: '可在回收站找回'); // v1.8.4 J 组红色化
            } else {
              await quickAdjustQuantity(ctx, item, itemProvider, delta: -1);
            }
          },
          backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,

          foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
          label: '-1',
          semanticsLabel: item.quantity <= 1 ? '移入回收站' : '减少数量',
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        SlidableActionButton(
          onPressed: (context) async {
            await quickAdjustQuantity(context, item, itemProvider, delta: 1);
          },
          backgroundColor: Theme.of(context).colorScheme.primaryContainer,

          foregroundColor: Theme.of(context).colorScheme.onPrimaryContainer,
          label: '+1',
          semanticsLabel: '增加数量',
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ],
    );
  }

  ActionPane _buildRightSlideActions(BuildContext context, Item item, ItemProvider itemProvider,
      SpaceProvider spaceProvider, bool isExpired) {
    if (isExpired) {
      // 恒定映射（§4.9）：过期物品右 = 补货/扔掉；扔掉固定右 2 位 + 二次确认。
      return ActionPane(
        motion: const ScrollMotion(),
        extentRatio: 0.32,
        children: [
          SlidableActionButton(
            onPressed: (context) => _navigateToRestockPage(context, item),
            backgroundColor: Theme.of(context).colorScheme.primaryContainer,

            foregroundColor: Theme.of(context).colorScheme.onPrimaryContainer,
            icon: Icons.refresh_outlined,
            label: '补货',
            semanticsLabel: '补货',
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          SlidableActionButton(
            onPressed: (context) => _showConfirmDialog(context, '扔掉物品',
                '确定将物品移至垃圾桶吗？', () async {
              await _moveToTrashOrDelete(context, item, itemProvider, spaceProvider, true);
            }, danger: true, dangerNote: '可在垃圾桶找回'), // v1.8.4 J 组红色化
            backgroundColor: Theme.of(context).colorScheme.error,

            foregroundColor: Theme.of(context).colorScheme.onError,
            icon: Icons.delete_outlined,
            label: '扔掉',
            semanticsLabel: '扔掉，移至垃圾桶，可在垃圾桶找回',
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
        ],
      );
    }
    return ActionPane(
      motion: const ScrollMotion(),
      // 恒定映射（§4.9）：右 = 复制/拆分，2 个动作固定 0.32
      extentRatio: 0.32,
      children: [
        SlidableActionButton(
          onPressed: (context) {
            Navigator.push(
              context,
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
          onPressed: (context) {
            Navigator.push(
              context,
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
    );
  }

  void _navigateToRestockPage(BuildContext context, Item item) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => RestockPage(item: item),
      ),
    );
  }

  // v1.8.4 J 组：±1 收敛到 utils/quantity_actions.dart（共享触感+SnackBar 反馈）

  Future<void> _moveToTrashOrDelete(BuildContext ctx, Item item, ItemProvider itemProvider, SpaceProvider spaceProvider, bool forceDelete) async {
    final trashSpace = spaceProvider.spaces.firstWhere(
      (s) => s.houseId == item.houseId && s.type == 'trash',
      orElse: () => Space(id: '', houseId: item.houseId, name: '垃圾桶', type: 'trash', parentId: null, icon: null, createdAt: DateTime.now(), updatedAt: DateTime.now()),
    );

    if (trashSpace.id.isEmpty) {
      ScaffoldMessenger.of(ctx).showSnackBar(
        const SnackBar(content: Text('未找到垃圾桶空间')),
      );
      return;
    }

    await itemProvider.moveItem(item, trashSpace.id);

    if (mounted) {
      ScaffoldMessenger.of(ctx).showSnackBar(
        const SnackBar(content: Text('物品已移至垃圾桶')),
      );
    }
  }

  Future<void> _moveToRecycleBin(BuildContext ctx, Item item, ItemProvider itemProvider, SpaceProvider spaceProvider) async {
    // 服务端 DELETE 默认软删（移入回收站）
    await itemProvider.deleteItem(item);
  }

  void _showConfirmDialog(BuildContext context, String title, String message, VoidCallback onConfirm, {bool danger = false, String? dangerNote}) {
    // 统一走 danger_confirm_dialog：动词主按钮 + 取消默认焦点（§2.3）。
    // v1.8.4 J 组：danger 模式附注可自定义（回收站类「可在回收站找回」）。
    showActionConfirmDialog(
      context: context,
      title: title,
      message: message,
      confirmLabel: title,
      danger: danger,
      dangerNote: dangerNote,
    ).then((confirmed) {
      if (confirmed == true) onConfirm();
    });
  }

  /// 过期文案单一出口：阈值从 settingsProvider 读，无日期显示「—」
  /// 且读屏播报「过期状态：无」。
  Widget _buildExpireText(BuildContext context, dynamic item) {
    final threshold = context.read<SettingsProvider>().expiringThresholdDays;
    final info = ExpiryInfo.ofItem(item as Item, threshold: threshold);
    return AppText.expiry(
      context,
      info.label,
      level: info.level,
      semanticsLabel: info.semanticsLabel,
    );
  }

  Widget _buildItemImage(BuildContext context, dynamic item) {
    final hasImage = item.imagePath != null && item.imagePath!.isNotEmpty;
    return ItemThumbnail(
      imagePath: item.imagePath,
      category: item.category,
      fallback: Icons.category_outlined,
      onTap: hasImage ? () => showPhotoPreview(context, item.imagePath!) : null,
    );
  }
}
