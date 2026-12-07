import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import 'package:provider/provider.dart';
import 'package:collection/collection.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/models.dart';
import '../../widgets/remote_image.dart';
import '../../providers/house_provider.dart';
import '../../providers/space_provider.dart';
import '../../providers/item_provider.dart';
import '../../providers/attribute_provider.dart';
import '../../providers/settings_provider.dart';
import 'space_hierarchy_page.dart';
import 'space_edit_page.dart';
import '../item/item_detail_page.dart';
import '../home/restock_page.dart';
import '../../widgets/space_target_selector.dart';
import '../../widgets/item_thumbnail.dart';
import '../../widgets/space_avatar.dart';
import '../../widgets/slidable_action_button.dart';
import '../../widgets/photo_preview.dart';
import '../../widgets/list_layout_toggle.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/batch_progress.dart';
import '../../domain/expiry_semantics.dart';
import '../../theme/app_text.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../utils/app_navigation.dart';

/// 网格拖拽载荷；spaceId 用于提交前重新校验 index，避免重建后错位。
class _GridDragPayload {
  final String spaceId;
  final int oldIndex;
  const _GridDragPayload(this.spaceId, this.oldIndex);
}

/// Flutter ReorderableList 给的是「删除前槽位」，reorderSpaces 要的是「删除后插入位置」。
int _normalizedInsertIndex(int oldIndex, int slot) =>
    slot > oldIndex ? slot - 1 : slot;

class SpaceTab extends StatefulWidget {
  const SpaceTab({super.key});

  @override
  State<SpaceTab> createState() => _SpaceTabState();
}

class _SpaceTabState extends State<SpaceTab> {
  bool _isSelectionMode = false;
  final Set<String> _selectedItemIds = {};
  String _displayMode = 'default'; // default, expire, price

  // 网格拖拽排序状态
  int? _hoveredGridIndex;
  bool _isGridDragging = false;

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
      } else {
        _selectedItemIds.add(itemId);
      }
    });
  }

  void _clearSelection() {
    setState(() {
      _selectedItemIds.clear();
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

  Future<void> _batchMoveItems(BuildContext context, ItemProvider itemProvider, SpaceProvider spaceProvider) async {
    final allItems = itemProvider.allItems;
    final selectedItems = allItems.where((item) => _selectedItemIds.contains(item.id)).toList();
    if (selectedItems.isEmpty) return;

    // 回收站批量恢复：全部物品在回收站且原位置一致时，先询问是否一键恢复
    final sharedOriginal = _sharedOriginalLocation(selectedItems, spaceProvider);
    if (sharedOriginal != null) {
      final choice = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('恢复到原位置'),
          content: Text('将 ${selectedItems.length} 个物品恢复到「${sharedOriginal.name}」吗？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, 'cancel'),
              child: const Text('取消'),
            ),
            OutlinedButton(
              onPressed: () => Navigator.pop(dialogContext, 'pick'),
              child: const Text('选择其他位置'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(dialogContext, 'restore'),
              icon: const Icon(Icons.restore),
              label: const Text('恢复到原位置'),
            ),
          ],
        ),
      );
      if (choice == 'restore') {
        for (final item in selectedItems) {
          await itemProvider.moveItem(item, sharedOriginal.id);
        }
        _clearSelection();
        _toggleSelectionMode();
        await _refreshData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已恢复 ${selectedItems.length} 个物品到「${sharedOriginal.name}」')),
          );
        }
        return;
      }
      if (choice == 'cancel' || choice == null) return;
      // choice == 'pick' → 继续走原选择器
    }

    final result = await SpaceTargetSelector.show(
      context: context,
      spaceProvider: spaceProvider,
      houseId: selectedItems.first.houseId,
      title: '选择目标空间',
      itemCount: selectedItems.length,
    );

    if (result != null) {
      for (final item in selectedItems) {
        await itemProvider.moveItem(item, result);
      }
      _clearSelection();
      _toggleSelectionMode();
      // 刷新数据以即时更新空间物品数量
      await _refreshData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已移动 ${selectedItems.length} 个物品')),
        );
      }
    }
  }

  /// 全部选中物品都在回收站、原位置一致且原空间仍存在时，返回该原空间；否则 null。
  Space? _sharedOriginalLocation(List<Item> selectedItems, SpaceProvider spaceProvider) {
    if (selectedItems.isEmpty) return null;
    String? original;
    for (final item in selectedItems) {
      final space = spaceProvider.getSpaceById(item.spaceId);
      if (space?.type != 'recycle') return null;
      final orig = item.originalSpaceId ?? '';
      if (orig.isEmpty) return null;
      original ??= orig;
      if (original != orig) return null;
    }
    return spaceProvider.getSpaceById(original);
  }

  /// 列出受影响对象与数量（每行「物品名 · 位置」，最多 5 行）。
  String _formatDeleteTargets(List<Item> items, SpaceProvider spaceProvider) {
    final lines = <String>[];
    for (final item in items.take(5)) {
      final space = spaceProvider.spaces.firstWhereOrNull((s) => s.id == item.spaceId);
      lines.add('· ${item.name} · ${space?.name ?? '未知位置'}');
    }
    if (items.length > 5) lines.add('· 等共 ${items.length} 件');
    return lines.join('\n');
  }

  /// 批量删除：按实际目标空间分组。混合批次拆成 2 个独立确认框（危险 → 可逆）。
  /// dialog 的 ctx pop 后失效，第二框与后续 await 一律用 await 前取好的
  /// 页面 State.context，避免 use_build_context_synchronously fatal。
  Future<void> _showBatchDeleteDialog(
    BuildContext context,
    ItemProvider itemProvider,
    SpaceProvider spaceProvider,
  ) async {
    final pageContext = context;
    final allItems = itemProvider.allItems;
    final selectedItems = allItems.where((item) => _selectedItemIds.contains(item.id)).toList();
    if (selectedItems.isEmpty) return;

    bool inSpecialSpace(Item item) {
      final space = spaceProvider.spaces.firstWhereOrNull((s) => s.id == item.spaceId);
      return space != null && (space.type == 'recycle' || space.type == 'trash');
    }

    final specialItems = selectedItems.where(inSpecialSpace).toList();
    final normalItems = selectedItems.where((item) => !inSpecialSpace(item)).toList();
    final mixed = specialItems.isNotEmpty && normalItems.isNotEmpty;

    if (mixed) {
      final dangerOk = await showActionConfirmDialog(
        context: pageContext,
        title: '彻底删除',
        message: '以下 ${specialItems.length} 件已在回收站/垃圾桶，将彻底删除：\n'
            '${_formatDeleteTargets(specialItems, spaceProvider)}\n\n此操作无法撤销。',
        confirmLabel: '彻底删除',
        danger: true,
      );
      if (!mounted) return;

      final normalOk = await showActionConfirmDialog(
        context: pageContext,
        title: '移至回收站',
        message: '以下 ${normalItems.length} 件将移入回收站：\n'
            '${_formatDeleteTargets(normalItems, spaceProvider)}',
        confirmLabel: '移至回收站',
      );
      if (!mounted) return;

      await _batchDeleteMixed(
        itemProvider,
        spaceProvider,
        dangerOk == true ? specialItems : const <Item>[],
        normalOk == true ? normalItems : const <Item>[],
      );
      return;
    }

    if (specialItems.isNotEmpty) {
      final ok = await showActionConfirmDialog(
        context: pageContext,
        title: '彻底删除',
        message: '以下 ${specialItems.length} 件将彻底删除：\n'
            '${_formatDeleteTargets(specialItems, spaceProvider)}\n\n此操作无法撤销。',
        confirmLabel: '彻底删除',
        danger: true,
      );
      if (!mounted || ok != true) return;
      await _batchDeleteItems(itemProvider, spaceProvider, true);
      return;
    }

    final ok = await showActionConfirmDialog(
      context: pageContext,
      title: '移至回收站',
      message: '以下 ${normalItems.length} 件将移入回收站：\n'
          '${_formatDeleteTargets(normalItems, spaceProvider)}',
      confirmLabel: '移至回收站',
    );
    if (!mounted || ok != true) return;
    await _batchDeleteItems(itemProvider, spaceProvider, false);
  }

  /// 混合批次删除：回收站/垃圾桶物品彻底删除，其余移入回收站。
  /// 确认弹窗 pop 之后其 context 失效，句柄必须在 await 前取好。
  Future<void> _batchDeleteMixed(
    ItemProvider itemProvider,
    SpaceProvider spaceProvider,
    List<Item> specialItems,
    List<Item> normalItems,
  ) async {
    final total = specialItems.length + normalItems.length;
    if (total == 0) return;

    final messenger = ScaffoldMessenger.of(context);

    var movedOk = 0;
    var movedFail = 0;
    var deletedOk = 0;
    var deletedFail = 0;
    var cancelled = false;

    if (normalItems.isNotEmpty) {
      final recycleSpace = spaceProvider.getRecycleBinSpace(normalItems.first.houseId);
      if (recycleSpace == null) {
        messenger.showSnackBar(
          const SnackBar(content: Text('未找到回收站，已取消本次删除')),
        );
        return;
      }
      final progress = showBatchProgress(context, label: '删除中', total: total);
      final (ok, failed) = await itemProvider.moveItems(
        normalItems,
        recycleSpace.id,
        onProgress: (done, _) => progress.update(done),
        shouldContinue: progress.shouldContinue,
      );
      movedOk = ok;
      movedFail = failed;
      cancelled = progress.isCancelled;
      progress.dismiss();
    }

    // 第一阶段被取消则跳过第二阶段（彻底删除），避免违背用户意图
    if (specialItems.isNotEmpty && !cancelled) {
      final progress = showBatchProgress(context, label: '删除中', total: total);
      final (ok, failed) = await itemProvider.deleteItems(
        specialItems,
        permanent: true,
        onProgress: (done, _) => progress.update(normalItems.length + done),
        shouldContinue: progress.shouldContinue,
      );
      deletedOk = ok;
      deletedFail = failed;
      cancelled = cancelled || progress.isCancelled;
      progress.dismiss();
    }

    _clearSelection();
    _toggleSelectionMode();
    // 刷新数据以即时更新空间物品数量
    await _refreshData();

    final msg = StringBuffer('已移入回收站 $movedOk 个，彻底删除 $deletedOk 个');
    final failCount = movedFail + deletedFail;
    if (failCount > 0) msg.write('，$failCount 个失败');
    if (cancelled) msg.write('（已取消剩余部分）');
    messenger.showSnackBar(SnackBar(content: Text(msg.toString())));
  }

  /// 批量删除。注意：确认弹窗 pop 之后其 context 会失效，
  /// 因此这里必须用页面自身的 [context]（State.context），
  /// 并在异步循环开始前就取好 ScaffoldMessenger 句柄。
  Future<void> _batchDeleteItems(ItemProvider itemProvider, SpaceProvider spaceProvider, bool permanentDelete) async {
    final allItems = itemProvider.allItems;
    final selectedItems = allItems.where((item) => _selectedItemIds.contains(item.id)).toList();
    if (selectedItems.isEmpty) return;

    final messenger = ScaffoldMessenger.of(context);

    if (permanentDelete) {
      final progress = showBatchProgress(context, label: '删除中', total: selectedItems.length);
      final (ok, failed) = await itemProvider.deleteItems(
        selectedItems,
        permanent: true,
        onProgress: (done, _) => progress.update(done),
        shouldContinue: progress.shouldContinue,
      );
      progress.dismiss();
      _clearSelection();
      _toggleSelectionMode();
      // 刷新数据以即时更新空间物品数量
      await _refreshData();
      messenger.showSnackBar(
        SnackBar(content: Text(failed == 0
            ? '已彻底删除 ${selectedItems.length} 个物品'
            : '已彻底删除 $ok 个，$failed 个失败')),
      );
    } else {
      final recycleSpace = spaceProvider.getRecycleBinSpace(selectedItems.first.houseId);
      if (recycleSpace == null) {
        messenger.showSnackBar(
          const SnackBar(content: Text('未找到回收站')),
        );
        return;
      }

      final progress = showBatchProgress(context, label: '移至回收站', total: selectedItems.length);
      final (ok, failed) = await itemProvider.moveItems(
        selectedItems,
        recycleSpace.id,
        onProgress: (done, _) => progress.update(done),
        shouldContinue: progress.shouldContinue,
      );
      progress.dismiss();
      _clearSelection();
      _toggleSelectionMode();
      // 刷新数据以即时更新空间物品数量
      await _refreshData();
      messenger.showSnackBar(
        SnackBar(content: Text(failed == 0
            ? '已移至回收站 ${selectedItems.length} 个物品'
            : '已移至回收站 $ok 个，$failed 个失败')),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _loadDisplayMode();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadData();
    });
    // 扫码 deep link：聚焦指定空间（AppNavigation.goToSpace 触发）
    AppNavigation.spaceFocusRequest.addListener(_onSpaceFocusRequest);
  }

  @override
  void dispose() {
    AppNavigation.spaceFocusRequest.removeListener(_onSpaceFocusRequest);
    super.dispose();
  }

  void _onSpaceFocusRequest() {
    final spaceId = AppNavigation.spaceFocusRequest.value;
    if (spaceId == null || !mounted) return;
    AppNavigation.spaceFocusRequest.value = null;
    _focusSpace(spaceId);
  }

  Future<void> _focusSpace(String spaceId) async {
    final spaceProvider = context.read<SpaceProvider>();
    final ok = await spaceProvider.focusSpace(spaceId);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(const SnackBar(
            content: Text('未找到该空间，可能属于其他家庭或已删除')));
    }
  }

  Future<void> _loadDisplayMode() async {
    final prefs = await SharedPreferences.getInstance();
    final savedMode = prefs.getString('space_tab_display_mode');
    if (savedMode != null &&
        ['default', 'expire', 'price'].contains(savedMode)) {
      setState(() {
        _displayMode = savedMode;
      });
    }
  }

  Future<void> _saveDisplayMode(String mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('space_tab_display_mode', mode);
  }

  Future<void> _loadData() async {
    final houseProvider = context.read<HouseProvider>();
    final currentHouse = houseProvider.currentHouse;
    if (currentHouse != null) {
      await context.read<SpaceProvider>().loadSpaces(currentHouse.id);
      await context.read<SpaceProvider>().loadCurrentLevel(currentHouse.id);
    }
  }

  Future<void> _refreshData() async {
    final houseProvider = context.read<HouseProvider>();
    final currentHouse = houseProvider.currentHouse;
    if (currentHouse != null) {
      final spaceProvider = context.read<SpaceProvider>();
      // 保存当前空间状态（loadSpaces 会重置 currentSpace）
      final currentSpaceId = spaceProvider.currentSpace?.id;
      
      // 刷新物品数据
      await context.read<ItemProvider>().loadItems(currentHouse.id);
      // 刷新空间数据（这会重置 currentSpace）
      await spaceProvider.loadSpaces(currentHouse.id);
      // 恢复到之前的空间层级
      await spaceProvider.loadCurrentLevel(
        currentHouse.id,
        parentId: currentSpaceId,
      );
    }
  }

  Widget _buildModeButton(BuildContext context) {
    final modeOptions = {
      'default': '默认模式',
      'expire': '过期模式',
      'price': '价格模式',
    };
    return PopupMenuButton<String>(
      // 与首页显示模式菜单同图标（tune = 信息维度切换，与 grid/list 排布区分）
      icon: const Icon(Icons.tune_outlined),
      tooltip: '模式: ${modeOptions[_displayMode] ?? _displayMode}',
      onSelected: (value) {
        setState(() {
          _displayMode = value;
        });
        _saveDisplayMode(value);
      },
      itemBuilder: (context) => modeOptions.entries.map((entry) {
        return PopupMenuItem<String>(
          value: entry.key,
          child: Row(
            children: [
              if (_displayMode == entry.key)
                Icon(Icons.check,
                    size: 18, color: Theme.of(context).colorScheme.primary)
              else
                const SizedBox(width: 18),
              const SizedBox(width: 8),
              Text(entry.value),
            ],
          ),
        );
      }).toList(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Consumer4<HouseProvider, SpaceProvider, ItemProvider, SettingsProvider>(
      builder: (context, houseProvider, spaceProvider, itemProvider, settingsProvider, _) {
        final currentHouse = houseProvider.currentHouse;

        if (currentHouse == null) {
          return Scaffold(
            body: ErrorStateView(
              message: '未能加载家庭信息',
              detail: houseProvider.loadError ??
                  '请检查服务器连接后重试，或到「我的 → 服务器设置」确认地址。',
              onRetry: () => houseProvider.init(),
            ),
          );
        }

        final breadcrumb = spaceProvider.breadcrumb;
        final allItems = itemProvider.allItems;
        final currentSpace = spaceProvider.currentSpace;
        final currentSpaceItems = currentSpace != null
            ? spaceProvider.getItemsInSpace(allItems, currentSpace.id)
            : <Item>[];

        return PopScope(
          canPop: !_isSelectionMode && breadcrumb.isEmpty,
          onPopInvokedWithResult: (bool didPop, Object? result) {
            if (!didPop) {
              if (_isSelectionMode) {
                _toggleSelectionMode();
              } else if (breadcrumb.isNotEmpty) {
                if (currentSpace?.parentId != null) {
                  spaceProvider.loadCurrentLevel(
                    currentHouse.id,
                    parentId: currentSpace?.parentId,
                  );
                } else {
                  spaceProvider.loadCurrentLevel(currentHouse.id);
                }
              }
            }
          },
          child: Scaffold(
            appBar: _isSelectionMode
                ? AppBar(
                    leading: IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: _toggleSelectionMode,
                    ),
                    title: Text('已选择 ${_selectedItemIds.length} 个物品'),
                    actions: [
                      IconButton(
                        icon: const Icon(Icons.select_all),
                        onPressed: () => _selectAll(currentSpaceItems),
                        tooltip: '全选',
                      ),
                      IconButton(
                        icon: const Icon(Icons.drive_file_move),
                        onPressed: _selectedItemIds.isEmpty ? null : () => _batchMoveItems(context, itemProvider, spaceProvider),
                        tooltip: '移动',
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete),
                        onPressed: _selectedItemIds.isEmpty ? null : () => _showBatchDeleteDialog(context, itemProvider, spaceProvider),
                        tooltip: '删除',
                      ),
                    ],
                  )
                : AppBar(
                    title: const Text('空间管理'),
                    leading: breadcrumb.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.arrow_back),
                            onPressed: () async {
                              if (currentSpace?.parentId != null) {
                                await spaceProvider.loadCurrentLevel(
                                  currentHouse.id,
                                  parentId: currentSpace?.parentId,
                                );
                              } else {
                                await spaceProvider.loadCurrentLevel(currentHouse.id);
                              }
                            },
                          )
                        : null,
                    actions: [
                      _buildModeButton(context),
                      IconButton(
                        icon: const Icon(Icons.account_tree_outlined),
                        onPressed: () => _showSpaceHierarchy(context, spaceProvider, currentHouse.id),
                        tooltip: '空间层级管理',
                      ),
                      const ListLayoutToggle(),
                    ],
                  ),
            body: Column(
              children: [
                _buildBreadcrumb(context, breadcrumb, currentHouse.name),
                Expanded(
                  child: _buildSpaceList(context, spaceProvider, currentHouse.id,
                      allItems, settingsProvider.isGridView),
                ),
              ],
            ),
            floatingActionButton: FloatingActionButton(
              onPressed: () => _showAddSpaceDialog(context, spaceProvider, currentHouse.id, currentSpace?.id),
              child: const Icon(Icons.add),
            ),
          ),
        );
      },
    );
  }

  Widget _buildBreadcrumb(BuildContext context, List<dynamic> breadcrumb, String houseName) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      alignment: Alignment.centerLeft,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.start,
          children: [
            InkWell(
              onTap: () async {
                final houseProvider = context.read<HouseProvider>();
                final spaceProvider = context.read<SpaceProvider>();
                final currentHouse = houseProvider.currentHouse;
                if (currentHouse != null) {
                  await spaceProvider.loadCurrentLevel(currentHouse.id);
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Row(
                  children: [
                    Icon(Icons.home, size: 22, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 6),
                    Text(
                      houseName,
                      style: AppText.titleMedium(context).copyWith(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            ),
            ...breadcrumb.asMap().entries.map((entry) {
              final space = entry.value;
              return Row(
                children: [
                  Icon(Icons.chevron_right, size: 16, color: Theme.of(context).colorScheme.outline),
                  InkWell(
                    onTap: () async {
                      final spaceProvider = context.read<SpaceProvider>();
                      final houseProvider = context.read<HouseProvider>();
                      final currentHouse = houseProvider.currentHouse;
                      if (currentHouse != null) {
                        await spaceProvider.loadCurrentLevel(
                          currentHouse.id,
                          parentId: space.id,
                        );
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                      child: Text(space.name),
                    ),
                  ),
                ],
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildSpaceList(BuildContext context, SpaceProvider spaceProvider,
      String houseId, List<Item> allItems, bool isGrid) {
    final currentSpaces = spaceProvider.currentSpaces;
    final pendingSpace = spaceProvider.getPendingSpace(houseId);
    final recycleBinSpace = spaceProvider.getRecycleBinSpace(houseId);
    final currentSpace = spaceProvider.currentSpace;
    final currentSpaceItems = currentSpace != null
        ? spaceProvider.getItemsInSpace(allItems, currentSpace.id)
        : <Item>[];
    final hasItems = currentSpaceItems.isNotEmpty;

    final List<Widget> topItems = [];

    // 特殊空间卡片（顶层，固定位置，不参与排序）
    if (currentSpace == null && pendingSpace != null) {
      final pendingDirectCount = spaceProvider.getItemsInSpace(allItems, pendingSpace.id).length;
      final pendingChildCount = spaceProvider.getChildSpaces(pendingSpace.id).length;
      final pendingTotalCount = pendingDirectCount + _getChildItemsCount(spaceProvider, allItems, pendingSpace.id);
      topItems.add(_buildSpecialSpaceCard(
        context, pendingSpace, Icons.pending_actions, '待整理', AppColors.of(context).warning,
        pendingDirectCount, pendingChildCount, pendingTotalCount,
      ));
    }
    if (currentSpace == null && recycleBinSpace != null) {
      final recycleDirectCount = spaceProvider.getItemsInSpace(allItems, recycleBinSpace.id).length;
      final recycleChildCount = spaceProvider.getChildSpaces(recycleBinSpace.id).length;
      final recycleTotalCount = recycleDirectCount + _getChildItemsCount(spaceProvider, allItems, recycleBinSpace.id);
      topItems.add(_buildSpecialSpaceCard(
        context, recycleBinSpace, Icons.delete_outline, '回收站', Theme.of(context).colorScheme.error,
        recycleDirectCount, recycleChildCount, recycleTotalCount,
      ));
    }

    if (currentSpaces.isEmpty) {
      if (topItems.isEmpty && !hasItems) return _buildSpaceEmptyState(context);
      if (isGrid) {
        return CustomScrollView(
          slivers: [
            if (topItems.isNotEmpty)
              SliverList(delegate: SliverChildListDelegate(topItems)),
            if (hasItems) _buildItemsTitleSliver(context, currentSpaceItems.length),
            if (hasItems) _buildItemGridSliver(context, currentSpaceItems, currentSpace!.type),
          ],
        );
      }
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ...topItems,
          if (hasItems) _buildItemsTitle(context, currentSpaceItems.length),
          if (hasItems)
            ...currentSpaceItems.map((item) => _buildItemCard(context, item, currentSpace!.type)),
        ],
      );
    }

    if (isGrid) {
      return CustomScrollView(
        slivers: [
          if (topItems.isNotEmpty)
            SliverList(delegate: SliverChildListDelegate(topItems)),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: 1.0,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, index) => _buildGridSpaceCard(
                    context, currentSpaces[index], spaceProvider, houseId, index),
                childCount: currentSpaces.length,
              ),
            ),
          ),
          if (hasItems) _buildItemsTitleSliver(context, currentSpaceItems.length),
          if (hasItems) _buildItemGridSliver(context, currentSpaceItems, currentSpace!.type),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 16, bottom: 80),
              child: Text(
                '拖住卡片右上角手柄调整空间顺序\n滑动空间卡片可编辑删除',
                style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
      );
    }

    // 列表模式：保留原 ReorderableList，并修正 onReorder 的槽位换算
    return CustomScrollView(
      slivers: [
        if (topItems.isNotEmpty)
          SliverList(delegate: SliverChildListDelegate(topItems)),
        SliverReorderableList(
          itemBuilder: (context, index) {
            final space = currentSpaces[index];
            return ReorderableDelayedDragStartListener(
              key: ValueKey(space.id),
              index: index,
              child: _buildReorderableSpaceCard(
                  context, space, spaceProvider, houseId),
            );
          },
          itemCount: currentSpaces.length,
          onReorder: (oldIndex, newIndex) async {
            await spaceProvider.reorderSpaces(
              houseId,
              currentSpace?.id,
              oldIndex,
              _normalizedInsertIndex(oldIndex, newIndex),
            );
          },
        ),
        if (hasItems)
          SliverList(
            delegate: SliverChildListDelegate([
              _buildItemsTitle(context, currentSpaceItems.length),
              ...currentSpaceItems.map((item) =>
                  _buildItemCard(context, item, currentSpace!.type)),
            ]),
          ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 16, bottom: 80),
            child: Text(
              '长按空间卡片可拖拽排序\n滑动空间卡片可编辑删除',
              style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSpaceEmptyState(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.folder_open, size: 64, color: Theme.of(context).colorScheme.outline),
          const SizedBox(height: 16),
          Text('暂无空间', style: AppText.titleMedium(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 8),
          Text('点击右下角"+"添加空间',
              style: AppText.bodyMedium(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ],
      ),
    );
  }

  Widget _buildItemsTitle(BuildContext context, int count) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Text('物品 ($count)', style: Theme.of(context).textTheme.titleMedium),
    );
  }

  Widget _buildItemsTitleSliver(BuildContext context, int count) {
    return SliverToBoxAdapter(child: _buildItemsTitle(context, count));
  }

  SliverPadding _buildItemGridSliver(
      BuildContext context, List<Item> items, String? spaceType) {
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          // 与首页物品网格一致：0.78 消除价格下方空白
          childAspectRatio: 0.78,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, index) =>
              _buildGridItemCard(context, items[index], spaceType),
          childCount: items.length,
        ),
      ),
    );
  }

  Widget _buildGridSpaceCard(BuildContext context, dynamic space,
      SpaceProvider spaceProvider, String houseId, int index) {
    final allItems = context.read<ItemProvider>().allItems;
    final childCount = spaceProvider.getChildSpaces(space.id).length;
    final directCount = spaceProvider.getItemsInSpace(allItems, space.id).length;
    final totalCount = directCount + _getChildItemsCount(spaceProvider, allItems, space.id);
    final itemCountText = childCount > 0 && totalCount != directCount
        ? '$directCount ($totalCount) 个物品'
        : '$directCount 个物品';
    final hasImage = space.imagePath != null && space.imagePath!.isNotEmpty;

    final cell = Slidable(
      key: ValueKey(space.id),
      enabled: !_isGridDragging,
      endActionPane: ActionPane(
        motion: const ScrollMotion(),
        extentRatio: 0.4,
        children: [
          SlidableActionButton(
            onPressed: (ctx) => _editSpace(ctx, spaceProvider, space),
            backgroundColor: Theme.of(context).colorScheme.primary,

            foregroundColor: Theme.of(context).colorScheme.onPrimary,
            icon: Icons.edit,
            label: '编辑',
            borderRadius: BorderRadius.circular(12),
          ),
          SlidableActionButton(
            onPressed: (ctx) => _deleteSpace(ctx, spaceProvider, space),
            backgroundColor: Theme.of(context).colorScheme.error,

            foregroundColor: Theme.of(context).colorScheme.onError,
            icon: Icons.delete,
            label: '删除',
            borderRadius: BorderRadius.circular(12),
          ),
        ],
      ),
      child: Card(
        margin: EdgeInsets.zero,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Stack(
          children: [
            InkWell(
              onTap: () => _navigateToSpace(context, space),
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: SpaceAvatar(
                        imagePath: space.imagePath,
                        icon: space.icon,
                        type: space.type,
                        size: 96,
                        tier: ImageTier.medium,
                        onTap: hasImage
                            ? () => showPhotoPreview(context, space.imagePath!)
                            : null,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      space.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      childCount > 0
                          ? '$childCount 个子空间 · $itemCountText'
                          : itemCountText,
                      maxLines: 2,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              right: 4,
              top: 4,
              child: _buildGridDragHandle(context, space, spaceProvider, houseId, index),
            ),
          ],
        ),
      ),
    );

    return DragTarget<_GridDragPayload>(
      onWillAccept: (data) {
        if (data == null || data.spaceId == space.id) return false;
        if (_hoveredGridIndex != index) {
          setState(() => _hoveredGridIndex = index);
        }
        return true;
      },
      onLeave: (_) {
        if (_hoveredGridIndex == index) {
          setState(() => _hoveredGridIndex = null);
        }
      },
      onAccept: (data) => _commitGridReorder(data, index, spaceProvider, houseId),
      builder: (context, candidate, rejected) {
        final hovered = _hoveredGridIndex == index;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: hovered
                ? Border.all(
                    color: Theme.of(context).colorScheme.primary, width: 2)
                : null,
          ),
          child: cell,
        );
      },
    );
  }

  Widget _buildGridDragHandle(BuildContext context, dynamic space,
      SpaceProvider spaceProvider, String houseId, int index) {
    return LongPressDraggable<_GridDragPayload>(
      data: _GridDragPayload(space.id, index),
      feedback: IgnorePointer(
        child: Transform.scale(
          scale: 0.9,
          child: Material(
            elevation: 4,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              constraints: const BoxConstraints(maxWidth: 180),
              color: Theme.of(context).cardColor,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(spaceIcon(space.icon, space.type), size: 20),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      space.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      childWhenDragging: const SizedBox(width: 32, height: 32),
      onDragStarted: () => setState(() => _isGridDragging = true),
      onDragEnd: (_) => setState(() {
        _isGridDragging = false;
        _hoveredGridIndex = null;
      }),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {}, // 吞掉轻点，避免误触发整卡进入子空间
        child: const Padding(
          padding: EdgeInsets.all(4),
          child: Icon(Icons.drag_handle, size: 24),
        ),
      ),
    );
  }

  Future<void> _commitGridReorder(_GridDragPayload payload, int cellIndex,
      SpaceProvider spaceProvider, String houseId) async {
    setState(() => _hoveredGridIndex = null);
    final currentSpaces = spaceProvider.currentSpaces;
    final oldIndex = currentSpaces.indexWhere((s) => s.id == payload.spaceId);
    if (oldIndex < 0 || oldIndex >= currentSpaces.length) return;
    if (cellIndex < 0 || cellIndex >= currentSpaces.length) return;
    if (cellIndex == oldIndex) return;
    // 网格目标格 index 即最终位置，reorderSpaces 内部是 removeAt + insert
    await spaceProvider.reorderSpaces(
      houseId,
      spaceProvider.currentSpace?.id,
      oldIndex,
      cellIndex,
    );
  }

  Widget _buildGridItemCard(BuildContext context, Item item, String? spaceType) {
    final isSelected = _selectedItemIds.contains(item.id);
    final isExpired = item.expireDate != null &&
        item.expireDate!.isBefore(DateTime.now());
    final isSpecialSpace = spaceType == 'recycle' || spaceType == 'trash';
    final itemDisplayMode = _getItemDisplayMode(item);

    if (itemDisplayMode == 'price') {
      final totalPrice = (item.price ?? 0) * item.quantity;
      final itemProvider = context.read<ItemProvider>();
      return FutureBuilder<Map<String, dynamic>>(
        future: _getPriceItemCardData(
            item, context.read<AttributeProvider>(), itemProvider),
        builder: (context, snapshot) {
          final data = snapshot.data ?? {};
          final hasPurchaseDate = data['hasPurchaseDate'] == true;
          final hasUsageCount = data['hasUsageCount'] == true;
          final daysOwned = data['daysOwned'] as int? ?? 0;
          final usageCount = data['usageCount'] as int? ?? 0;
          final lines = <String>[];
          if (hasPurchaseDate) {
            final dailyCost = daysOwned > 0 ? totalPrice / daysOwned : totalPrice;
            lines.add('¥${dailyCost.toStringAsFixed(2)} × $daysOwned天');
          }
          if (hasUsageCount) {
            final costPerUse = usageCount > 0 ? totalPrice / usageCount : totalPrice;
            lines.add('¥${costPerUse.toStringAsFixed(2)} × $usageCount次');
          }
          if (lines.isEmpty) {
            lines.add('¥${item.price?.toStringAsFixed(2) ?? "0.00"} × ${item.quantity}件');
          }
          final priceText =
              '¥${totalPrice >= 10000 ? totalPrice.toInt() : totalPrice.toStringAsFixed(2)}';
          return _buildGridItemCardBody(context, item, isSelected, lines,
              priceText, isExpired, isSpecialSpace, spaceType);
        },
      );
    }

    final categoryText = item.category ?? '未分类';
    return _buildGridItemCardBody(context, item, isSelected, [categoryText],
        null, isExpired, isSpecialSpace, spaceType);
  }

  Widget _buildGridItemCardBody(
    BuildContext context,
    Item item,
    bool isSelected,
    List<String> subtitleLines,
    String? priceText,
    bool isExpired,
    bool isSpecialSpace,
    String? spaceType,
  ) {
    final hasImage = item.imagePath != null && item.imagePath!.isNotEmpty;
    final theme = Theme.of(context);
    final card = Card(
      margin: EdgeInsets.zero,
      color: isSelected ? theme.colorScheme.primaryContainer : null,
      child: Stack(
        children: [
          InkWell(
            onTap: () async {
              if (_isSelectionMode) {
                _toggleItemSelection(item.id);
                return;
              }
              await Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => ItemDetailPage(item: item)),
              );
              if (mounted) await _refreshData();
            },
            onLongPress: _isSelectionMode
                ? null
                : () {
                    _toggleSelectionMode();
                    _toggleItemSelection(item.id);
                  },
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: 100,
                    child: Center(
                      child: ItemThumbnail(
                        imagePath: item.imagePath,
                        category: item.category,
                        size: 96,
                        tier: ImageTier.medium,
                        radius: 12,
                        onTap: (_isSelectionMode || !hasImage)
                            ? null
                            : () => showPhotoPreview(context, item.imagePath!),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '×${item.quantity}',
                    style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                  if (priceText == null) ...[
                    const SizedBox(height: 4),
                    _buildPropertyValue(context, item),
                  ],
                  ...subtitleLines.map(
                    (line) => Text(
                      line,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                  ),
                  if (priceText != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      priceText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.titleMedium(context).copyWith(fontWeight: FontWeight.bold, color: theme.colorScheme.primary),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (_isSelectionMode)
            Positioned(
              right: 8,
              top: 8,
              child: IgnorePointer(
                child: CircleAvatar(
                  radius: 12,
                  backgroundColor:
                      isSelected ? theme.colorScheme.primary : Colors.transparent,
                  child: Icon(
                    isSelected ? Icons.check : Icons.circle_outlined,
                    size: 16,
                    color: isSelected ? Theme.of(context).colorScheme.onPrimary : Theme.of(context).colorScheme.outline,
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    if (_isSelectionMode) return card;
    return Slidable(
      key: ValueKey(item.id),
      startActionPane: isSpecialSpace
          ? null
          : _buildLeftSlideActions(context, item, isExpired),
      endActionPane: isSpecialSpace
          ? _buildSpecialSpaceItemSlideActions(context, item)
          : _buildRightSlideActions(context, item, isExpired),
      child: card,
    );
  }

  Widget _buildReorderableSpaceCard(BuildContext context, dynamic space,
      SpaceProvider spaceProvider, String houseId) {
    final allItems = context.read<ItemProvider>().allItems;
    final childCount = spaceProvider.getChildSpaces(space.id).length;
    final directCount = spaceProvider.getItemsInSpace(allItems, space.id).length;
    final totalCount = directCount + _getChildItemsCount(spaceProvider, allItems, space.id);
    final itemCountText = childCount > 0 && totalCount != directCount
        ? '$directCount ($totalCount) 个物品'
        : '$directCount 个物品';

    return Slidable(
      key: ValueKey(space.id),
      endActionPane: ActionPane(
        motion: const ScrollMotion(),
        extentRatio: 0.4,
        children: [
          SlidableActionButton(
            onPressed: (context) => _editSpace(context, spaceProvider, space),
            backgroundColor: Theme.of(context).colorScheme.primary,

            foregroundColor: Theme.of(context).colorScheme.onPrimary,
            icon: Icons.edit,
            label: '编辑',
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(12),
              bottomLeft: Radius.circular(12),
              topRight: Radius.circular(12),
              bottomRight: Radius.circular(12),
            ),
            flex: 1,
          ),
          SlidableActionButton(
            onPressed: (context) => _deleteSpace(context, spaceProvider, space),
            backgroundColor: Theme.of(context).colorScheme.error,

            foregroundColor: Theme.of(context).colorScheme.onError,
            icon: Icons.delete,
            label: '删除',
            borderRadius: const BorderRadius.only(
              topRight: Radius.circular(12),
              bottomRight: Radius.circular(12),
              topLeft: Radius.circular(12),
              bottomLeft: Radius.circular(12),
            ),
            flex: 1,
          ),
        ],
      ),
      child: Card(
        margin: const EdgeInsets.only(bottom: 12),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        child: InkWell(
          onTap: () => _navigateToSpace(context, space),
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                _buildSpaceAvatar(context, space),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        space.name,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        childCount > 0
                            ? '$childCount 个子空间 · $itemCountText'
                            : itemCountText,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                // 拖拽手柄图标
                ReorderableDragStartListener(
                  index: spaceProvider.currentSpaces.indexOf(space),
                  child: Icon(
                    Icons.drag_handle,
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSpecialSpaceCard(BuildContext context, dynamic space,
      IconData icon, String title, Color color, int directItemCount, int childCount, int totalCount) {
    final itemCountText = childCount > 0 && totalCount != directItemCount
        ? '$directItemCount ($totalCount) 个物品'
        : '$directItemCount 个物品';
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: color.withOpacity(0.15),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
      ),
      child: InkWell(
        onTap: () => _navigateToSpace(context, space),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: color.withOpacity(0.2),
                radius: 20,
                child: Icon(icon, color: color, size: 24),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      childCount > 0
                          ? '$childCount 个子空间 · $itemCountText'
                          : itemCountText,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSpaceAvatar(BuildContext context, dynamic space) {
    final hasImage = space.imagePath != null && space.imagePath!.isNotEmpty;
    return SpaceAvatar(
      imagePath: space.imagePath,
      icon: space.icon,
      type: space.type,
      size: 40,
      onTap: hasImage ? () => showPhotoPreview(context, space.imagePath!) : null,
    );
  }

  String _getItemDisplayMode(Item item) {
    if (_displayMode != 'default') return _displayMode;
    if (item.expireDate != null) return 'expire';
    if (item.price != null && item.price! > 0) return 'price';
    return 'expire';
  }

  Widget _buildItemCard(BuildContext context, Item item, [String? spaceType]) {
    final isSelected = _selectedItemIds.contains(item.id);
    final isExpired = item.expireDate != null &&
        item.expireDate!.isBefore(DateTime.now());
    final isSpecialSpace = spaceType == 'recycle' || spaceType == 'trash';
    final itemDisplayMode = _getItemDisplayMode(item);
    final categoryText = item.category ?? '未分类';

    if (_isSelectionMode) {
      return Card(
        margin: const EdgeInsets.only(bottom: 12),
        color: isSelected
            ? Theme.of(context).colorScheme.primaryContainer
            : null,
        child: ListTile(
          leading: Checkbox(
            value: isSelected,
            onChanged: (value) => _toggleItemSelection(item.id),
          ),
          title: Text(item.name),
          subtitle: Row(
            children: [
              Flexible(
                child: Text(
                  categoryText,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.bodySmall(context),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '×${item.quantity}',
                style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.secondary, fontWeight: FontWeight.w500),
              ),
            ],
          ),
          trailing: _buildPropertyValue(context, item),
          onTap: () => _toggleItemSelection(item.id),
        ),
      );
    }

    if (itemDisplayMode == 'price') {
      return _buildPriceItemCard(context, item, isExpired, isSpecialSpace, spaceType);
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Slidable(
        startActionPane: isSpecialSpace
            ? null
            : _buildLeftSlideActions(context, item, isExpired),
        endActionPane: isSpecialSpace
            ? _buildSpecialSpaceItemSlideActions(context, item)
            : _buildRightSlideActions(context, item, isExpired),
        child: ListTile(
          leading: _buildItemImage(context, item),
          title: Text(item.name),
          subtitle: Row(
            children: [
              Flexible(
                child: Text(
                  categoryText,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.bodySmall(context),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '×${item.quantity}',
                style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.secondary, fontWeight: FontWeight.w500),
              ),
            ],
          ),
          trailing: _buildPropertyValue(context, item),
          onTap: () async {
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => ItemDetailPage(item: item),
              ),
            );
            // 返回后刷新数据
            if (mounted) {
              await _refreshData();
            }
          },
          onLongPress: () {
            _toggleSelectionMode();
            _toggleItemSelection(item.id);
          },
        ),
      ),
    );
  }

  Widget _buildPriceItemCard(BuildContext context, Item item, bool isExpired,
      bool isSpecialSpace, String? spaceType) {
    final totalPrice = (item.price ?? 0) * item.quantity;
    final attributeProvider = context.read<AttributeProvider>();
    final itemProvider = context.read<ItemProvider>();

    return FutureBuilder<Map<String, dynamic>>(
      future: _getPriceItemCardData(item, attributeProvider, itemProvider),
      builder: (context, snapshot) {
        final data = snapshot.data ?? {};
        final hasPurchaseDate = data['hasPurchaseDate'] == true;
        final hasUsageCount = data['hasUsageCount'] == true;
        final daysOwned = data['daysOwned'] as int? ?? 0;
        final usageCount = data['usageCount'] as int? ?? 0;

        final List<String> subtitleLines = [];
        if (hasPurchaseDate) {
          final dailyCost = daysOwned > 0 ? totalPrice / daysOwned : totalPrice;
          subtitleLines.add('¥${dailyCost.toStringAsFixed(2)} × $daysOwned天');
        }
        if (hasUsageCount) {
          final costPerUse = usageCount > 0 ? totalPrice / usageCount : totalPrice;
          subtitleLines.add('¥${costPerUse.toStringAsFixed(2)} × $usageCount次');
        }
        if (subtitleLines.isEmpty) {
          subtitleLines.add(
              '¥${item.price?.toStringAsFixed(2) ?? "0.00"} × ${item.quantity}件');
        }

        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: Slidable(
            startActionPane: isSpecialSpace
                ? null
                : _buildLeftSlideActions(context, item, isExpired),
            endActionPane: isSpecialSpace
                ? _buildSpecialSpaceItemSlideActions(context, item)
                : _buildRightSlideActions(context, item, isExpired),
            child: InkWell(
              onTap: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => ItemDetailPage(item: item),
                  ),
                );
                if (mounted) {
                  await _refreshData();
                }
              },
              onLongPress: () {
                _toggleSelectionMode();
                _toggleItemSelection(item.id);
              },
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    _buildItemImage(context, item),
                    const SizedBox(width: 12),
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
                          const SizedBox(height: 4),
                          ...subtitleLines.map((line) => Text(
                                line,
                                style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.outline),
                              )),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '¥${totalPrice >= 10000 ? totalPrice.toInt() : totalPrice.toStringAsFixed(2)}',
                          style: AppText.titleMedium(context).copyWith(fontWeight: FontWeight.bold, color: Theme.of(context).colorScheme.primary),
                          maxLines: 1,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<Map<String, dynamic>> _getPriceItemCardData(
      Item item, AttributeProvider attributeProvider, ItemProvider itemProvider) async {
    if (attributeProvider.attributes.isEmpty) {
      await attributeProvider.loadAttributes();
    }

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

    final attrs = await itemProvider.getItemAttributes(item.id);
    final result = <String, dynamic>{};

    if (purchaseDateAttr.id.isNotEmpty && attrs.containsKey(purchaseDateAttr.id)) {
      final dateStr = attrs[purchaseDateAttr.id];
      if (dateStr != null && dateStr.isNotEmpty) {
        try {
          final purchaseDate = DateTime.parse(dateStr);
          final now = DateTime.now();
          final today = DateTime(now.year, now.month, now.day);
          final purchaseDay = DateTime(
              purchaseDate.year, purchaseDate.month, purchaseDate.day);
          final daysOwned = today.difference(purchaseDay).inDays;
          if (daysOwned >= 0) {
            result['hasPurchaseDate'] = true;
            result['daysOwned'] = daysOwned;
          }
        } catch (_) {}
      }
    }

    if (usageCountAttr.id.isNotEmpty && attrs.containsKey(usageCountAttr.id)) {
      final countStr = attrs[usageCountAttr.id];
      if (countStr != null && countStr.isNotEmpty) {
        final count = int.tryParse(countStr);
        if (count != null && count >= 0) {
          result['hasUsageCount'] = true;
          result['usageCount'] = count;
        }
      }
    }

    return result;
  }

  /// 过期文案单一出口：与首页共用 ExpiryInfo + AppText.expiry，
  /// 阈值从 settingsProvider 读，保证同物品跨页文案与色 token 逐字一致。
  Widget _buildPropertyValue(BuildContext context, Item item) {
    final threshold = context.read<SettingsProvider>().expiringThresholdDays;
    final info = ExpiryInfo.ofItem(item, threshold: threshold);
    return AppText.expiry(
      context,
      info.label,
      level: info.level,
      semanticsLabel: info.semanticsLabel,
    );
  }

  ActionPane? _buildLeftSlideActions(BuildContext context, Item item, bool isExpired) {
    // 恒定映射（§4.9）：过期物品左侧不提供动作（右滑有 补货/扔掉），
    // 未过期左 = -1/+1，与首页一致。
    if (isExpired) {
      return null;
    }
    return ActionPane(
      motion: const ScrollMotion(),
      extentRatio: 0.4,
      children: [
        SlidableActionButton(
          onPressed: (ctx) async {
            if (item.quantity <= 1) {
              _showConfirmDialog(ctx, '移至回收站',
                  '确定将物品移至回收站吗？', () async {
                await _moveToRecycleBin(context, item);
              });
            } else {
              await _decrementQuantity(item);
            }
          },
          backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,

          foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
          label: '-1',
          semanticsLabel: '减少数量',
          borderRadius: BorderRadius.circular(12),
        ),
        SlidableActionButton(
          onPressed: (context) async {
            await _incrementQuantity(item);
          },
          backgroundColor: Theme.of(context).colorScheme.primaryContainer,

          foregroundColor: Theme.of(context).colorScheme.onPrimaryContainer,
          label: '+1',
          semanticsLabel: '增加数量',
          borderRadius: BorderRadius.circular(12),
        ),
      ],
    );
  }

  ActionPane _buildRightSlideActions(BuildContext context, Item item, bool isExpired) {
    if (isExpired) {
      // 恒定映射（§4.9）：过期物品右 = 补货/扔掉，与首页、过期页一致；
      // 扔掉固定右 2 位 + 二次确认。
      return ActionPane(
        motion: const ScrollMotion(),
        extentRatio: 0.4,
        children: [
          SlidableActionButton(
            onPressed: (context) async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => RestockPage(item: item),
                ),
              );
              if (mounted) {
                await _refreshData();
              }
            },
            backgroundColor: Theme.of(context).colorScheme.primaryContainer,
            foregroundColor: Theme.of(context).colorScheme.onPrimaryContainer,
            icon: Icons.refresh,
            label: '补货',
            semanticsLabel: '补货',
            borderRadius: BorderRadius.circular(12),
          ),
          SlidableActionButton(
            onPressed: (context) {
              _showConfirmDialog(context, '扔掉物品',
                  '确定将物品移至垃圾桶吗？', () async {
                await _moveItemToTrash(context, item);
              });
            },
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
            icon: Icons.delete,
            label: '扔掉',
            semanticsLabel: '扔掉，移至垃圾桶，无法撤销',
            borderRadius: BorderRadius.circular(12),
          ),
        ],
      );
    }
    return ActionPane(
      motion: const ScrollMotion(),
      // 恒定映射（§4.9）：右 = 复制/拆分，2 个动作固定 0.4
      extentRatio: 0.4,
      children: [
        SlidableActionButton(
          onPressed: (context) async {
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => ItemDetailPage(item: item, isCopy: true),
              ),
            );
            // 返回后刷新数据
            if (mounted) {
              await _refreshData();
            }
          },
          backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,

          foregroundColor: Theme.of(context).colorScheme.tertiary,
          icon: Icons.copy,
          label: '复制',
          semanticsLabel: '复制物品',
          borderRadius: BorderRadius.circular(12),
        ),
        SlidableActionButton(
          onPressed: (context) async {
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => ItemDetailPage(item: item, isSplit: true),
              ),
            );
            // 返回后刷新数据
            if (mounted) {
              await _refreshData();
            }
          },
          backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,

          foregroundColor: Theme.of(context).colorScheme.tertiary,
          icon: Icons.cut,
          label: '拆分',
          semanticsLabel: '拆分物品',
          borderRadius: BorderRadius.circular(12),
        ),
      ],
    );
  }

  ActionPane _buildSpecialSpaceItemSlideActions(BuildContext context, Item item) {
    return ActionPane(
      motion: const ScrollMotion(),
      // 特殊空间（回收站/垃圾桶）：2 个动作固定 0.4（§4.9 几何规则）
      extentRatio: 0.4,
      children: [
        SlidableActionButton(
          onPressed: (context) async {
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => RestockPage(item: item),
              ),
            );
            // 返回后刷新数据
            if (mounted) {
              await _refreshData();
            }
          },
          backgroundColor: Theme.of(context).colorScheme.primaryContainer,

          foregroundColor: Theme.of(context).colorScheme.onPrimaryContainer,
          icon: Icons.refresh,
          label: '补货',
          borderRadius: BorderRadius.circular(12),
        ),
        SlidableActionButton(
          onPressed: (context) async {
            // ⚠️ 数据安全：彻底删除不可恢复，此前滑动直接删、无任何确认。
            // provider 与 messenger 在弹窗前取好，onConfirm 里不再碰弹窗 context。
            final itemProvider =
                Provider.of<ItemProvider>(this.context, listen: false);
            _showConfirmDialog(
              context,
              '彻底删除',
              '确定要彻底删除「${item.name}」吗？此操作无法撤销。',
              () async {
                await itemProvider.permanentDeleteItem(item);
                // 删除后刷新数据
                if (mounted) {
                  await _refreshData();
                }
              },
            );
          },
          backgroundColor: Theme.of(context).colorScheme.error,

          foregroundColor: Theme.of(context).colorScheme.onError,
          icon: Icons.delete_forever,
          label: '删除',
          borderRadius: BorderRadius.circular(12),
        ),
      ],
    );
  }

  void _showConfirmDialog(BuildContext context, String title, String message, Future<void> Function() onConfirm) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.pop(context);
              await onConfirm();
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  Future<void> _incrementQuantity(Item item) async {
    await context.read<ItemProvider>().incrementQuantity(item);
    // 刷新数据以即时更新空间物品数量
    await _refreshData();
  }

  Future<void> _decrementQuantity(Item item) async {
    await context.read<ItemProvider>().decrementQuantity(item);
    // 刷新数据以即时更新空间物品数量
    await _refreshData();
  }

  Future<void> _moveToRecycleBin(BuildContext context, Item item) async {
    final itemProvider = context.read<ItemProvider>();
    // 服务端 DELETE 默认软删（移入回收站）
    await itemProvider.deleteItem(item);
    // 刷新数据以即时更新空间物品数量
    await _refreshData();
  }

  Future<void> _moveItemToTrash(BuildContext context, Item item) async {
    final itemProvider = context.read<ItemProvider>();
    // 服务端减至 0 自动移入垃圾桶（这里直接走 provider 的 moveToTrash）
    await itemProvider.moveToTrash(item);
    // 刷新数据以即时更新空间物品数量
    await _refreshData();
  }

  Widget _buildItemImage(BuildContext context, Item item) {
    final hasImage = item.imagePath != null && item.imagePath!.isNotEmpty;
    return ItemThumbnail(
      imagePath: item.imagePath,
      category: item.category,
      onTap: hasImage ? () => showPhotoPreview(context, item.imagePath!) : null,
    );
  }

  Future<void> _navigateToSpace(BuildContext context, dynamic space) async {
    final houseProvider = context.read<HouseProvider>();
    final spaceProvider = context.read<SpaceProvider>();
    final currentHouse = houseProvider.currentHouse;

    if (currentHouse != null) {
      await spaceProvider.loadCurrentLevel(currentHouse.id, parentId: space.id);
    }
  }

  void _showAddSpaceDialog(BuildContext context, SpaceProvider spaceProvider,
      String houseId, String? parentId) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => SpaceEditPage(
          isAdd: true,
          houseId: houseId,
          parentId: parentId,
        ),
      ),
    );
    // 返回后刷新数据
    if (mounted) {
      await _refreshData();
    }
  }

  void _editSpace(
      BuildContext context, SpaceProvider spaceProvider, dynamic space) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => SpaceEditPage(
          isAdd: false,
          space: space,
        ),
      ),
    );
    // 返回后刷新数据
    if (mounted) {
      await _refreshData();
    }
  }

  void _deleteSpace(
      BuildContext context, SpaceProvider spaceProvider, dynamic space) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除空间'),
        content: Text('确定要删除"${space.name}"吗？该空间下的所有物品也会被删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              await spaceProvider.deleteSpace(space);
              if (context.mounted) {
                Navigator.pop(context);
              }
            },
            style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
            child: const Text('删除'),
          ),
        ],
      ),
    );
  }

  void _showSpaceHierarchy(BuildContext context, SpaceProvider spaceProvider, String houseId) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const SpaceHierarchyPage()),
    );
  }

  int _getChildItemsCount(SpaceProvider spaceProvider, List<Item> allItems, String parentSpaceId) {
    int count = 0;
    final childSpaces = spaceProvider.getChildSpaces(parentSpaceId);
    for (final child in childSpaces) {
      count += spaceProvider.getItemsInSpace(allItems, child.id).length;
      count += _getChildItemsCount(spaceProvider, allItems, child.id);
    }
    return count;
  }
}
