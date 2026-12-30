import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:provider/provider.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../item/item_detail_page.dart';
import '../home/restock_page.dart';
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
import '../home/shopping_list_page.dart';
import '../home/shopping_scope.dart';
import '../../domain/expiry_filter.dart';
import '../../theme/app_text.dart';
import '../../widgets/empty_state_view.dart';
import '../../theme/app_spacing.dart';

class LowStockItemsPage extends StatefulWidget {
  const LowStockItemsPage({super.key});

  @override
  State<LowStockItemsPage> createState() => _LowStockItemsPageState();
}

class _LowStockItemsPageState extends State<LowStockItemsPage> {
  bool _isSelectionMode = false;
  // v1.15.0 R24⑥：补货建议导出态（防抖 + 按钮进度）
  bool _isExporting = false;
  final Set<String> _selectedItemIds = {};

  // Future 必须缓存：写在 build 里每次重建都会重新发请求（且错误态无法显示）
  Future<List<Item>>? _lowStockFuture;
  String? _lowStockHouseId;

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
    // v1.13.14 第 1 项：批量移动按全量物品解析选中项，不受首页筛选影响
    // v1.13.15 M1：同统计口径排除回收站/垃圾桶
    final excludedSpaceIds = excludedStatsSpaceIds(spaceProvider.spaces);
    final selectedItems = itemProvider.allItemsSnapshot
        .where((item) =>
            _selectedItemIds.contains(item.id) &&
            !excludedSpaceIds.contains(item.spaceId))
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
    // v1.13.14 第 1 项：批量删除按全量物品解析选中项，不受首页筛选影响
    // v1.13.15 M1：同统计口径排除回收站/垃圾桶
    final excludedSpaceIds = excludedStatsSpaceIds(spaceProvider.spaces);
    final selectedItems = itemProvider.allItemsSnapshot
        .where((item) =>
            _selectedItemIds.contains(item.id) &&
            !excludedSpaceIds.contains(item.spaceId))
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
    return PopScope(
      canPop: !_isSelectionMode,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop && _isSelectionMode) {
          _toggleSelectionMode();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_isSelectionMode ? '已选择 ${_selectedItemIds.length} 个物品' : '库存不足'),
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
                      final currentHouse = houseProvider.currentHouse;
                      if (currentHouse == null) return;
                      _selectAllLowStockItems(context, itemProvider, currentHouse.id);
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
              : [
                  // v1.11.9 改动 4：导出补货建议（文本）——与购物清单联动入口并列
                  IconButton(
                    icon: _isExporting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.file_download_outlined),
                    // v1.15.0 R24⑥：导出中禁点（防抖）
                    onPressed: _isExporting
                        ? null
                        : () => _exportRestockSuggest(context),
                    tooltip: '导出补货建议',
                  ),
                  // A 项：联动入口——看到缺货名单直接去购物清单
                  IconButton(
                    icon: const Icon(Icons.shopping_cart_outlined),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const ShoppingListPage(),
                      ),
                    ),
                    tooltip: '去购物清单',
                  ),
                ],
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

          if (_lowStockHouseId != currentHouse.id) {
            _lowStockHouseId = currentHouse.id;
            _lowStockFuture = null;
          }
          _lowStockFuture ??= _getLowStockItems(itemProvider, currentHouse.id);

          return FutureBuilder<List<Item>>(
            future: _lowStockFuture,
            builder: (context, snapshot) {
              // 加载中显示进度占位，不闪空态（§3.1；initialData 会让
              // 数据返回前先渲染「暂无库存不足」空态，误导用户）。
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return ErrorStateView(
                  message: '未能加载库存数据',
                  detail: snapshot.error.toString(),
                  onRetry: () => setState(() {
                    _lowStockFuture = null;
                  }),
                );
              }

              final lowStockItems = snapshot.data ?? [];

              if (lowStockItems.isEmpty) {
                return const EmptyStateView(
                  icon: Icons.check_circle_outline,
                  title: '暂无库存不足的物品',
                );
              }

              return SlidableAutoCloseBehavior(
                child: ListView.builder(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  itemCount: lowStockItems.length,
                  itemBuilder: (context, index) {
                    return _buildItemCard(context, lowStockItems[index], itemProvider, spaceProvider);
                  },
                ),
              );
            },
          );
        },
      ),
      ),
    );
  }

  Future<void> _selectAllLowStockItems(BuildContext context, ItemProvider itemProvider, String houseId) async {
    final lowStockItems = await _getLowStockItems(itemProvider, houseId);
    _selectAll(lowStockItems);
  }

  Future<List<Item>> _getLowStockItems(ItemProvider itemProvider, String houseId) async {
    // v1.13.12 第 7 项（F5）：与购物清单/首页角标同口径——全量集合 + 排除特殊空间。
    Set<String> specialIds = const <String>{};
    try {
      specialIds = context
          .read<SpaceProvider>()
          .spaces
          .where((s) => ShoppingScope.specialSpaceTypes.contains(s.type))
          .map((s) => s.id)
          .toSet();
    } catch (_) {}
    final items = itemProvider.allItems
        .where((item) =>
            item.houseId == houseId && !specialIds.contains(item.spaceId))
        .toList();
    final lowStockItems = <Item>[];

    for (final item in items) {
      final attrs = await itemProvider.getItemAttributes(item.id);
      final thresholdStr = attrs['_low_stock_threshold'];
      if (thresholdStr != null && thresholdStr.isNotEmpty) {
        final threshold = int.tryParse(thresholdStr);
        if (threshold != null && item.quantity <= threshold) {
          lowStockItems.add(item);
        }
      }
    }

    return lowStockItems;
  }

  /// v1.11.9 改动 4：导出补货建议为文本文件并分享。
  /// 待购数口径与购物清单一致（_defaultBuyCount = 阈值 - 现有数量 + 1，最低 1），
  /// 不新建清单、不动购物清单逻辑。
  Future<void> _exportRestockSuggest(BuildContext context) async {
    // v1.15.0 R24⑥：导出进行中重复点击直接忽略（防抖）
    if (_isExporting) return;
    final houseProvider = Provider.of<HouseProvider>(context, listen: false);
    final itemProvider = Provider.of<ItemProvider>(context, listen: false);
    final currentHouse = houseProvider.currentHouse;
    if (currentHouse == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('未能加载家庭信息')),
      );
      return;
    }
    setState(() => _isExporting = true);
    File? file;
    try {
      // v1.15.0 R24⑥：属性读取与文件生成一并放进 try（原来异常会逃逸成未捕获错误）
      final lowStockItems =
          await _getLowStockItems(itemProvider, currentHouse.id);
      if (lowStockItems.isEmpty) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('暂无库存不足的物品')),
        );
        return;
      }

      // 逐物品取阈值计算待购数（与购物清单 _defaultBuyCount 同口径）。
      final lines = <String>[
        '${currentHouse.name} 补货建议',
        '生成时间：${DateTime.now().toString().substring(0, 16)}',
        '合计 ${lowStockItems.length} 件库存不足',
        '',
      ];
      var idx = 1;
      for (final item in lowStockItems) {
        final attrs = await itemProvider.getItemAttributes(item.id);
        final threshold = int.tryParse(attrs['_low_stock_threshold'] ?? '') ?? 0;
        final need = threshold - item.quantity + 1;
        final buyCount = need > 1 ? need : 1;
        final unit = item.unit.isEmpty ? '' : item.unit;
        lines.add('$idx. ${item.name}：建议补货 $buyCount$unit'
            '（现有 ${item.quantity}$unit，阈值 $threshold$unit）');
        idx++;
      }

      final dir = await getApplicationDocumentsDirectory();
      final safeName = currentHouse.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      file = File(
          '${dir.path}/补货建议_${safeName}_${DateTime.now().millisecondsSinceEpoch}.txt');
      await file.writeAsString(lines.join('\n'), encoding: utf8);
      await Share.shareXFiles(
        [XFile(file.path, mimeType: 'text/plain')],
        subject: '${currentHouse.name} 补货建议',
        text: '补货建议已生成，共 ${lowStockItems.length} 件库存不足',
      );
    } catch (e) {
      if (context.mounted) {
        showFriendlyError(context, e.toString(), prefix: '导出失败：');
      }
    } finally {
      // v1.15.0 R24⑥：导出后回收临时文件，避免文档目录累积
      if (file != null) {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
      if (mounted) setState(() => _isExporting = false);
    }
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
    // 恒定映射（§4.9）：过期物品左侧不提供动作（右侧有 补货/扔掉）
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
      // 恒定映射（§4.9）：过期物品右 = 补货/扔掉，与首页、空间页一致；
      // 扔掉固定右 2 位 + 二次确认。
      return ActionPane(
        motion: const ScrollMotion(),
        extentRatio: 0.32,
        children: [
          SlidableActionButton(
            onPressed: (context) {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => RestockPage(item: item),
                ),
              );
            },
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

  // v1.8.4 J 组：±1 收敛到 utils/quantity_actions.dart（共享触感+SnackBar 反馈）

  Future<void> _moveToTrashOrDelete(BuildContext ctx, Item item, ItemProvider itemProvider, SpaceProvider spaceProvider, bool forceDelete) async {
    final space = spaceProvider.spaces.firstWhere(
      (s) => s.id == item.spaceId,
      orElse: () => Space(id: '', houseId: '', name: '', type: '', parentId: null, icon: null, createdAt: DateTime.now(), updatedAt: DateTime.now()),
    );

    if (forceDelete || space.type == 'recycle' || space.type == 'trash') {
      await itemProvider.permanentDeleteItem(item);
    } else {
      await itemProvider.moveToTrash(item);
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

  /// 过期文案单一出口：45 天后过期应为中性 onSurfaceVariant +「45天后过期」，
  /// 不再是空白/灰色无标识；无日期统一显示「—」。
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
