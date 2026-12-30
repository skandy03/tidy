import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_shape.dart';
import 'package:provider/provider.dart';
import 'package:collection/collection.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import '../../models/models.dart';
import '../../domain/expiry_semantics.dart';
import '../../utils/quantity_actions.dart';
import '../../widgets/remote_image.dart';
import '../../providers/house_provider.dart';
import '../../providers/space_provider.dart';
import '../../providers/item_provider.dart';
import '../../providers/settings_provider.dart';
import 'space_hierarchy_page.dart';
import 'space_edit_page.dart';
import '../item/item_detail_page.dart';
import '../home/restock_page.dart';
import '../../widgets/item_card.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/batch_feedback.dart';
import '../../widgets/space_target_selector.dart';
import '../../widgets/space_avatar.dart';
import '../../widgets/slidable_action_button.dart';
import '../../widgets/photo_preview.dart';
import '../../widgets/list_layout_toggle.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/brand_motif.dart';
import '../../widgets/filter_chip.dart';
import '../../theme/card_density.dart';
import '../../widgets/batch_progress.dart';
import '../../theme/app_text.dart';
import '../../utils/app_navigation.dart';
import '../../api/api_client.dart';
import '../../theme/app_icon_size.dart';
import '../../utils/prefs_namespace.dart';

part 'space_sections/batch_actions.dart';
part 'space_sections/breadcrumb_browser.dart';
part 'space_sections/space_cards.dart';
part 'space_sections/item_actions.dart';
part 'space_sections/space_dialogs.dart';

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

class _SpaceTabState extends State<SpaceTab> with SpaceBatchActions, SpaceBreadcrumbBrowser, SpaceCards, SpaceItemActions, SpaceDialogs {
  @override
  bool _isSelectionMode = false;
  @override
  final Set<String> _selectedItemIds = {};
  String _displayMode = 'default'; // default, expire, price

  // 网格拖拽排序状态
  @override
  int? _hoveredGridIndex;
  @override
  bool _isGridDragging = false;






  /// 全部选中物品都在回收站、原位置一致且原空间仍存在时，返回该原空间；否则 null。
  @override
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

  /// 批量删除：按实际目标空间分组。混合批次拆成 2 个独立确认框（危险 → 可逆）。
  /// dialog 的 ctx pop 后失效，第二框与后续 await 一律用 await 前取好的
  /// 页面 State.context，避免 use_build_context_synchronously fatal。

  /// 混合批次删除：回收站/垃圾桶物品彻底删除，其余移入回收站。
  /// 确认弹窗 pop 之后其 context 失效，句柄必须在 await 前取好。

  /// 批量删除。注意：确认弹窗 pop 之后其 context 会失效，
  /// 因此这里必须用页面自身的 [context]（State.context），
  /// 并在异步循环开始前就取好 ScaffoldMessenger 句柄。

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
    final prefs = await NamespacedPrefs.getInstance();
    final savedMode = prefs.getString('space_tab_display_mode');
    if (savedMode != null &&
        ['default', 'expire', 'price'].contains(savedMode)) {
      setState(() {
        _displayMode = savedMode;
      });
    }
  }

  Future<void> _saveDisplayMode(String mode) async {
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setString('space_tab_display_mode', mode);
  }

  Future<void> _loadData() async {
    final houseProvider = context.read<HouseProvider>();
    final currentHouse = houseProvider.currentHouse;
    if (currentHouse != null) {
      final spaceProvider = context.read<SpaceProvider>();
      await spaceProvider.loadSpaces(currentHouse.id);
      await spaceProvider.loadCurrentLevel(currentHouse.id);
    }
  }

  /// [reloadItems] 默认 true；批量移动后 items 已由 moveItems 内部刷新一次，
  /// 传 false 避免重复全量请求（v1.9.11 P1-a4）。
  @override
  Future<void> _refreshData({bool reloadItems = true}) async {
    final houseProvider = context.read<HouseProvider>();
    final currentHouse = houseProvider.currentHouse;
    if (currentHouse != null) {
      final spaceProvider = context.read<SpaceProvider>();
      // 保存当前空间状态（loadSpaces 会重置 currentSpace）
      final currentSpaceId = spaceProvider.currentSpace?.id;

      // 刷新物品数据（批量移动后由 moveItems 负责，此处跳过）
      if (reloadItems) {
        await context.read<ItemProvider>().loadItems(currentHouse.id);
      }
      // 刷新空间数据（这会重置 currentSpace）
      await spaceProvider.loadSpaces(currentHouse.id);
      // 恢复到之前的空间层级
      await spaceProvider.loadCurrentLevel(
        currentHouse.id,
        parentId: currentSpaceId,
      );
    }
  }

  /// v1.15.3 D3：顶部容器 chip 切换层——物品仍在一级，容器在切换层；
  /// 复用 AppFilterChip 与既有 token，不改主色、不重构层级数据模型。
  /// 保留「浏览全部层级」原层级页入口（AppBar 树图标亦保留）。
  Widget _buildContainerChipBar(
    BuildContext context,
    SpaceProvider spaceProvider,
    String houseId,
  ) {
    final rootContainers = spaceProvider.spaces
        .where((s) =>
            s.houseId == houseId &&
            s.parentId == null &&
            s.type != 'pending' &&
            s.type != 'trash' &&
            s.type != 'recycle')
        .toList();
    final breadcrumb = spaceProvider.breadcrumb;
    final activeRootId = breadcrumb.isNotEmpty ? breadcrumb.first.id : null;
    return Container(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg, AppSpacing.xs, AppSpacing.lg, AppSpacing.xs),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppFilterChip(
              label: '全部',
              selected: activeRootId == null,
              onTap: () => spaceProvider.loadCurrentLevel(houseId),
            ),
            ...rootContainers.map((space) => Padding(
                  padding: const EdgeInsets.only(left: AppSpacing.sm),
                  child: AppFilterChip(
                    label: space.name,
                    selected: activeRootId == space.id,
                    onTap: () => spaceProvider.loadCurrentLevel(
                      houseId,
                      parentId: space.id,
                    ),
                  ),
                )),
            Padding(
              padding: const EdgeInsets.only(left: AppSpacing.sm),
              child: AppFilterChip(
                label: '浏览全部层级',
                selected: false,
                prefixIcon: Icons.account_tree_outlined,
                onTap: () => _showSpaceHierarchy(context, spaceProvider, houseId),
              ),
            ),
          ],
        ),
      ),
    );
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
                    size: AppIconSize.sm, color: Theme.of(context).colorScheme.primary)
              else
                const SizedBox(width: 18),
              const SizedBox(width: AppSpacing.sm),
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
                  AppCopy.serverConnectionHint,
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
                      tooltip: '退出多选',
                      icon: const Icon(Icons.close_outlined),
                      onPressed: _toggleSelectionMode,
                    ),
                    title: Text('已选择 ${_selectedItemIds.length} 个物品'),
                    actions: [
                      IconButton(
                        icon: const Icon(Icons.select_all_outlined),
                        onPressed: () => _selectAll(currentSpaceItems),
                        tooltip: '全选',
                      ),
                      IconButton(
                        icon: const Icon(Icons.drive_file_move_outlined),
                        onPressed: _selectedItemIds.isEmpty ? null : () => _batchMoveItems(context, itemProvider, spaceProvider),
                        tooltip: '移动',
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outlined),
                        onPressed: _selectedItemIds.isEmpty ? null : () => _showBatchDeleteDialog(context, itemProvider, spaceProvider),
                        tooltip: '删除',
                      ),
                    ],
                  )
                : AppBar(
                    title: const Text('空间管理'),
                    leading: breadcrumb.isNotEmpty
                        ? IconButton(
                          tooltip: '返回上一级',
                            icon: const Icon(Icons.arrow_back_outlined),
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
                _buildContainerChipBar(context, spaceProvider, currentHouse.id),
                Expanded(
                  // 左滑互斥：所有空间/物品分支的 Slidable 都在此子树内，
                  // 统一由 SlidableAutoCloseBehavior 调度，划开一条自动关闭其他
                  child: SlidableAutoCloseBehavior(
                    child: _buildSpaceList(context, spaceProvider, currentHouse.id,
                        allItems, settingsProvider.isGridView),
                  ),
                ),
              ],
            ),
            floatingActionButton: FloatingActionButton(
              tooltip: '添加空间',
              onPressed: () => _showAddSpaceDialog(context, spaceProvider, currentHouse.id, currentSpace?.id),
              child: const Icon(Icons.add_outlined),
            ),
          ),
        );
      },
    );
  }






  @override
  SliverPadding _buildItemGridSliver(
      BuildContext context, List<Item> items, String? spaceType) {
    final density = CardDensitySpec.of(context);
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.gutter, 0, AppSpacing.gutter, AppSpacing.lg),
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: density.gridColumns,
          crossAxisSpacing: density.cardSpacing,
          mainAxisSpacing: density.cardSpacing,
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




  Widget _buildGridItemCard(BuildContext context, Item item, String? spaceType) {
    final isExpired = isExpiredByCalendarDay(item);
    final isSpecialSpace = spaceType == 'recycle' || spaceType == 'trash';
    // G2：网格卡主体下沉到 widgets/item_card.dart（home/space 共用）
    return itemGridCard(
      context: context,
      item: item,
      heroTag: 'space-grid-${item.id}',
      displayMode: _displayMode,
      metaText: '×${item.quantity}',
      defaultSubLines: [item.category ?? '未分类'],
      isSelectionMode: _isSelectionMode,
      isSelected: _selectedItemIds.contains(item.id),
      isExpired: isExpired,
      startActionPane: isSpecialSpace
          ? null
          : _buildLeftSlideActions(context, item, isExpired),
      endActionPane: isSpecialSpace
          ? _buildSpecialSpaceItemSlideActions(context, item)
          : _buildRightSlideActions(context, item, isExpired),
      onToggleSelection: () => _toggleItemSelection(item.id),
      onLongPress: () {
        _toggleSelectionMode();
        _toggleItemSelection(item.id);
      },
      onDetailClosed: () async {
        if (!mounted) return;
        await _refreshData();
      },
    );
  }

  @override
  Widget _buildItemCard(BuildContext context, Item item, [String? spaceType]) {
    final isExpired = isExpiredByCalendarDay(item);
    final isSpecialSpace = spaceType == 'recycle' || spaceType == 'trash';
    // G2：列表卡三态（选择/常规/价格）下沉到 widgets/item_card.dart
    return itemListCard(
      context: context,
      item: item,
      displayMode: _displayMode,
      isSelectionMode: _isSelectionMode,
      isSelected: _selectedItemIds.contains(item.id),
      isExpired: isExpired,
      subtitle: item.category ?? '未分类',
      startActionPane: isSpecialSpace
          ? null
          : _buildLeftSlideActions(context, item, isExpired),
      endActionPane: isSpecialSpace
          ? _buildSpecialSpaceItemSlideActions(context, item)
          : _buildRightSlideActions(context, item, isExpired),
      onToggleSelection: () => _toggleItemSelection(item.id),
      onLongPress: () {
        _toggleSelectionMode();
        _toggleItemSelection(item.id);
      },
      onDetailClosed: () async {
        if (!mounted) return;
        await _refreshData();
      },
    );
  }








  // v1.8.4 J 组：±1 收敛到 utils/quantity_actions.dart（共享触感+SnackBar 反馈）








}
