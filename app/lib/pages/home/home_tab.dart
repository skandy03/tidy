import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'dart:async';
import 'dart:math' as math;
import '../../providers/house_provider.dart';
import '../../providers/item_provider.dart';
import '../../providers/category_provider.dart';
import '../../providers/space_provider.dart';
import '../../providers/tag_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/notification_provider.dart';
import '../../providers/attribute_provider.dart';
import '../../providers/loan_provider.dart';
import '../../models/models.dart';
import '../../theme/status_vocabulary.dart';
import '../../utils/quantity_actions.dart';
import '../../utils/money_format.dart';
import '../../utils/space_path.dart';
import '../item/item_detail_page.dart';
import '../loan/loan_list_page.dart';
import '../notification/notification_page.dart';
import '../stats/total_value_items_page.dart';
import '../../domain/expiry_filter.dart';
import '../qr/qr_print_center_page.dart';
import 'expired_items_page.dart';
import 'shopping_scope.dart';
import 'restock_page.dart';
import '../../widgets/space_target_selector.dart';
import '../../widgets/batch_progress.dart';
import '../../widgets/slidable_action_button.dart';
import '../../widgets/item_card.dart';
import '../../widgets/brand_motif.dart';
import '../../widgets/empty_state_view.dart';
import '../../theme/card_density.dart';
import '../../widgets/list_layout_toggle.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/no_house_guide_view.dart';
import '../../widgets/filter_chip.dart';
import 'shopping_list_page.dart';
import '../../theme/app_text.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_shape.dart';
import '../../utils/app_navigation.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/batch_feedback.dart';
import '../../theme/app_icon_size.dart';
import '../../utils/prefs_namespace.dart';

part 'home_sections/statistics_banner.dart';
part 'home_sections/today_summary.dart';
part 'home_sections/search_filter.dart';
part 'home_sections/empty_states.dart';
part 'home_sections/batch_actions.dart';
part 'home_sections/slide_actions.dart';
part 'home_sections/house_top_bar.dart';

class HomeTab extends StatefulWidget {
  const HomeTab({super.key});

  @override
  State<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<HomeTab> with HomeTodaySummary, HomeStatisticsBanner, HomeSearchFilter, HomeEmptyStates, HomeSlideActions, HomeBatchActions, HomeHouseTopBar {
  @override
  final TextEditingController _searchController = TextEditingController();
  @override
  final FocusNode _searchFocus = FocusNode();
  @override
  Timer? _searchDebounce;

  // v1.15.0 V3：网格/列表各持一个滚动控制器——切视图时把上一布局的偏移
  // 带到新布局（不重复 loadItems），搜索词/筛选/排序/多选集合本来就在
  // provider 与 State 里，天然保留。
  final ScrollController _gridScrollController = ScrollController();
  final ScrollController _listScrollController = ScrollController();
  double _itemScrollAnchor = 0;
  bool? _lastGridViewForScroll;

  // v1.7.19 S2：搜索历史——最近 10 条，去重最新在前，SharedPreferences 持久化。
  static const String _kSearchHistoryPref = 'home_search_history';
  static const int _kSearchHistoryMax = 10;
  @override
  List<String> _searchHistory = [];

  @override
  void initState() {
    super.initState();
    _loadDisplayMode();
    _loadSearchHistory();
    // S2：历史面板依赖「聚焦 + 输入框为空」两个状态，任一变化都要刷新面板显隐。
    _searchFocus.addListener(_onSearchUiChanged);
    // v1.15.0 A6：失焦时记一条搜索历史（写入时机三态之一）
    _searchFocus.addListener(_onSearchFocusLost);
    _searchController.addListener(_onSearchUiChanged);
  }

  void _onSearchUiChanged() {
    if (mounted) setState(() {});
  }




  /// 点历史词条：回填 + 立即执行搜索（不走防抖）+ 收起键盘与面板。

  /// 连续输入时只在停顿 250ms 后过滤，避免每敲一个字符重建整列表+图片卡片。
  String _sortBy = 'createdAt';
@override
  String _displayMode = 'default'; // default, expire, price
  String? _lastHouseId;

  // A 项：购物清单待购数（低库存计数按家庭缓存，避免每次重建 N+1）
@override
  Future<int>? _shoppingCountFuture;
@override
  String? _shoppingCountHouseId;
  int _lastSpaceCount = 0;
  // v1.13.4：空间 id:name 签名（与 _lastSpaceCount 同源 spaceProvider.spaces），重命名空间时触发路径缓存刷新
  String _lastSpaceSignature = '';
  @override
  bool _isSelectionMode = false;
  @override
  final Set<String> _selectedItemIds = {};





  Future<void> _loadDisplayMode() async {
    final prefs = await NamespacedPrefs.getInstance();
    final savedMode = prefs.getString('home_display_mode');
    if (savedMode != null && mounted) {
      setState(() {
        _displayMode = savedMode;
      });
    }
  }

  Future<void> _saveDisplayMode(String mode) async {
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setString('home_display_mode', mode);
  }

  @override
  void dispose() {
    _gridScrollController.dispose();
    _listScrollController.dispose();
    _searchDebounce?.cancel();
    _searchFocus.removeListener(_onSearchUiChanged);
    _searchFocus.removeListener(_onSearchFocusLost);
    _searchFocus.dispose();
    _searchController.removeListener(_onSearchUiChanged);
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // G1 拆区：外层只监听 House（空态兜底）+ Space/Item（初始化同步与选择模式
    // 动作）；分类/标签/设置/通知角标变化只重建各自区块，不再整页重建。
    return Consumer<HouseProvider>(
      builder: (context, houseProvider, _) {
        final currentHouse = houseProvider.currentHouse;

        if (currentHouse == null) {
          // v6 区分两类空态：加载失败 → 错误态重试；确实没有家庭 → 空态引导
          // （不再自动建家，三按钮：扫码加入/输码加入/创建，计划 5.1）
          if (houseProvider.loadError == null &&
              !houseProvider.isLoading &&
              houseProvider.houses.isEmpty) {
            return const NoHouseGuideView();
          }
          // 不再永久转圈：说清原因 + 重试（houseProvider.init 会重建列表）
          return ErrorStateView(
            message: '未能加载家庭信息',
            detail: houseProvider.loadError ??
                AppCopy.serverConnectionHint,
            onRetry: () => houseProvider.init(),
          );
        }

        // v1.13.14 第 6 项：外层只监听 SpaceProvider（特殊空间同步 + 选择模式动作
        // 才需要 ItemProvider，用 read 取即可）；物品列表由下方 _buildItemList 的
        // Consumer2 独立重建，改一件物品不再整页重建。
        return Consumer<SpaceProvider>(
          builder: (context, spaceProvider, _) {
            final itemProvider = context.read<ItemProvider>();
            // 当家庭变化或空间数据变化时，设置特殊空间ID
            // 必须在 post-frame 回调中执行，避免在 build 期间调用 notifyListeners
            final signature =
                spaceProvider.spaces.map((s) => '${s.id}:${s.name}').join('|');
            if (_lastHouseId != currentHouse.id ||
                _lastSpaceCount != spaceProvider.spaces.length ||
                _lastSpaceSignature != signature) {
              _lastHouseId = currentHouse.id;
              _lastSpaceCount = spaceProvider.spaces.length;
              _lastSpaceSignature = signature;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  _setSpecialSpaceIds(spaceProvider, itemProvider, currentHouse.id);
                  _setSpaceNames(spaceProvider, itemProvider);
                  // v1.15.0 A6：换家庭后按新家庭重读搜索历史（历史不串家庭）
                  _syncSearchHistoryScope();
                }
              });
            }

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
                          onPressed: () => _selectAll(itemProvider.items),
                          tooltip: '全选',
                        ),
                        IconButton(
                          icon: const Icon(Icons.drive_file_move_outlined),
                          onPressed: _selectedItemIds.isEmpty ? null : () => _batchMoveItems(context, itemProvider, spaceProvider),
                          tooltip: '移动',
                        ),
                        IconButton(
                          icon: const Icon(Icons.home_work_outlined),
                          onPressed: _selectedItemIds.isEmpty ? null : () => _batchMoveToHouse(context, itemProvider, spaceProvider, houseProvider),
                          tooltip: '移到其他家庭',
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outlined),
                          onPressed: _selectedItemIds.isEmpty ? null : () => _showBatchDeleteDialog(context, itemProvider, spaceProvider),
                          tooltip: '删除',
                        ),
                        PopupMenuButton<String>(
                          icon: const Icon(Icons.more_vert_outlined),
                          tooltip: '更多',
                          onSelected: (value) {
                            if (value == 'print_labels' && _selectedItemIds.isNotEmpty) {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => QrPrintCenterPage(
                                    initialSelection: {
                                      for (final id in _selectedItemIds) 'i:$id',
                                    },
                                  ),
                                ),
                              );
                            }
                          },
                          // v6 5.4：查看角色隐藏打印中心（服务端仍裁决）
                          itemBuilder: (context) => [
                            if (context.read<HouseProvider>().canEdit)
                              const PopupMenuItem<String>(
                                value: 'print_labels',
                                child: Row(
                                  children: [
                                    Icon(Icons.print_outlined, size: AppIconSize.sm),
                                    SizedBox(width: AppSpacing.sm),
                                    Text('打印选中标签'),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ],
                    )
                  : null,
                body: SafeArea(
                  // v1.16 V1-3：标题行与状态胶囊行同处 outer header，随滚动收起
                  // （标题在上、胶囊在下，§1.3 A）；搜索/筛选/排序条仍在 inner
                  // body 常驻钉住。SafeArea 位置不动、不开 floatHeaderSlivers。
                  child: NestedScrollView(
                    headerSliverBuilder: (context, innerBoxIsScrolled) => [
                      if (!_isSelectionMode)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, 0),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: <Widget>[
                                Text(
                                  '我的收纳',
                                  style: AppText.headlineMedium(context).copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                ),
                                Row(
                                  children: <Widget>[
                                    _buildNotificationButton(context),
                                    const SizedBox(width: AppSpacing.sm),
                                    _buildHouseSelector(context, houseProvider, currentHouse),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      // 多选时胶囊行一并隐藏，注意力留给批量操作（v1.16 V1-3）。
                      if (!_isSelectionMode)
                        SliverToBoxAdapter(
                          child: _buildTodaySummary(context, currentHouse.id),
                        ),
                    ],
                    body: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        _buildSearchBar(context),
                        const SizedBox(height: AppSpacing.sm),
                        // v1.16 V1-4 第 3 步（§2.5 定版）：工具条在已选行上方
                        // ——已选行是过滤按钮的结果回显，贴在工具条下、列表上。
                        _buildSortAndPropertyBar(context),
                        _buildActiveFilterRow(context),
                        Expanded(
                          child: _buildItemList(context),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSortAndPropertyBar(BuildContext context) {
    return Consumer<ItemProvider>(
      builder: (context, itemProvider, _) {
    // v1.16 V1-4 第 2 步：工具条合并——计数标题 + 过滤按钮（角标走 badgeTheme）。
    final activeCount = (itemProvider.selectedCategory == null ? 0 : 1) +
        (itemProvider.selectedTag == null ? 0 : 1);
    return Container(
      padding: const EdgeInsets.only(left: AppSpacing.lg, right: AppSpacing.lg, top: AppSpacing.sm, bottom: AppSpacing.xs),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            // N 为筛选+搜索后计数：有条件时称筛选结果，防误导。
            child: Text(
              (activeCount > 0 || itemProvider.searchQuery.isNotEmpty)
                  ? '筛选结果 · ${itemProvider.items.length}'
                  : '全部物品 · ${itemProvider.items.length}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.titleMedium(context).copyWith(
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
          Row(
            children: [
              // 多选时禁用（注意力留给批量操作）。
              Badge(
                isLabelVisible: activeCount > 0,
                label: Text('$activeCount'),
                child: IconButton(
                  icon: const Icon(Icons.filter_list_outlined),
                  tooltip: activeCount > 0
                      ? '筛选，已选 $activeCount 项'
                      : '筛选',
                  onPressed: _isSelectionMode
                      ? null
                      : () => _showFilterSheet(context),
                ),
              ),
              _buildModeButton(context, itemProvider),
              _buildSortButton(context, itemProvider),
              const ListLayoutToggle(),
            ],
          ),
        ],
      ),
        );
        },
      );
  }

  Widget _buildModeButton(BuildContext context, ItemProvider itemProvider) {
    final modeOptions = {
      'default': '默认模式',
      'expire': '过期模式',
      'price': '价格模式',
    };
    final modeLabel = modeOptions[_displayMode] ?? _displayMode;
    return Semantics(
      button: true,
      label: '显示模式：$modeLabel，点击切换',
      child: PopupMenuButton<String>(
      // 与相邻布局按钮区分：tune = 改变信息维度，grid/list = 改变排布
      icon: const Icon(Icons.tune_outlined),
      tooltip: '显示模式：$modeLabel，点击切换',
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
                Icon(Icons.check, size: AppIconSize.sm, color: Theme.of(context).colorScheme.primary)
              else
                const SizedBox(width: AppIconSize.sm),
              const SizedBox(width: AppSpacing.sm),
              Text(entry.value),
            ],
          ),
        );
      }).toList(),
      ),
    );
  }

  Widget _buildSortButton(BuildContext context, ItemProvider itemProvider) {
    final sortOptions = {
      'createdAt': '最近添加',
      'updatedAt': '最近修改',
      // v1.15.0 V4：排序改用户词汇（与 setSortBy 的升降序口径一致）
      'expireDate': '最快到期',
      'price': '价格从高到低',
    };
    return PopupMenuButton<String>(
      icon: const Icon(Icons.sort_outlined),
      tooltip: '排序: ${sortOptions[_sortBy] ?? _sortBy}',
      onSelected: (value) {
        setState(() {
          _sortBy = value;
        });
        itemProvider.setSortBy(value, ascending: value == 'expireDate');
      },
      itemBuilder: (context) => sortOptions.entries.map((entry) {
        return PopupMenuItem<String>(
          value: entry.key,
          child: Row(
            children: [
              if (_sortBy == entry.key)
                Icon(Icons.check, size: AppIconSize.sm, color: Theme.of(context).colorScheme.primary)
              else
                const SizedBox(width: AppIconSize.sm),
              const SizedBox(width: AppSpacing.sm),
              Text(entry.value),
            ],
          ),
        );
      }).toList(),
    );
  }

  /// 过期统计卡常驻可见：任何显示模式都显示「已过期 / 即将过期」两张卡；
  /// price 模式在下方追加「物品总价 / 日均成本」，功能不丢失。
  /// 去掉全部 LinearGradient / Colors.white / 阴影，改用 primaryContainer 表面分层。
  /// G1 拆区：横幅自带 `Consumer3<Item, Space, Settings>`，原顶层构建期的
  /// 过期/临期计算原样搬入（纯函数，逻辑不变），设置变化只重建本区块。

  /// A 项：购物清单入口卡——待购数为低库存计数（按家庭缓存，避免每次重建 N+1）。
  /// 从清单页返回时刷新计数（勾买入库后物品离开低库存集合）。

  /// price 模式的遗留两张卡：语义色底 + 自适应数值，避免长价格溢出。


  /// 统计数值字号阶梯：headlineMedium(28) 起向下 7 级（P2-8）。
  /// 连续无级收缩会破坏字阶节奏，收缩结果对齐到本阶梯。
  static const List<double> _statFontLadder = [28, 24, 22, 20, 18, 16, 14];

  @override
  double _quantizeToStatLadder(double size) {
    for (final step in _statFontLadder) {
      if (size >= step) return step;
    }
    return _statFontLadder.last;
  }

  @override
  double _calculateUniformFontSize(List<String> values, double maxWidth, {double baseFontSize = 32}) {
    final maxTextWidth = values.map((value) {
      final textPainter = TextPainter(
        text: TextSpan(
          text: value,
          // P2-8：测量带上 textScaler——无障碍大字下真实渲染更宽，
          // 不带会低估宽度导致溢出。此处裸写仅为离屏测量，不用于渲染。
          // AppText 保留：离屏测量用动态字号，与渲染解耦
          style: TextStyle(fontSize: baseFontSize, fontWeight: FontWeight.w600),
        ),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
      );
      textPainter.layout();
      return textPainter.width;
    }).reduce(math.max);

    if (maxTextWidth <= maxWidth) return baseFontSize;
    return baseFontSize * (maxWidth / maxTextWidth);
  }

  /// 统计卡统一视觉：primaryContainer 底 / radius16 / 高≥88dp / 无渐变 / 无白块。
  /// 数值 headlineMedium（已过期卡用 error），标签 bodySmall，onPrimaryContainer。


  /// v1.7.19 S2：搜索历史面板——聚焦且输入框为空时展示，点词条回填即搜。


  /// §4.3 筛选 Chip：v1.7.18 P5 起委托共享组件 AppFilterChip
  /// （widgets/filter_chip.dart），与统计页维度切换单一样式源。


  Widget _buildItemList(BuildContext context) {
    return Consumer2<ItemProvider, SpaceProvider>(
      builder: (context, itemProvider, spaceProvider, _) {
    final items = itemProvider.items;
    // v1.15.0 V3：视图切换保留滚动锚点——不重复 loadItems，也不重置偏移。
    final isGridView = context.select<SettingsProvider, bool>((s) => s.isGridView);
    final itemScrollController =
        isGridView ? _gridScrollController : _listScrollController;
    if (_lastGridViewForScroll != null && _lastGridViewForScroll != isGridView) {
      final previous = _lastGridViewForScroll!
          ? _gridScrollController
          : _listScrollController;
      if (previous.hasClients) _itemScrollAnchor = previous.offset;
      final target = _itemScrollAnchor;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !itemScrollController.hasClients) return;
        final max = itemScrollController.position.maxScrollExtent;
        itemScrollController
            .jumpTo(target < 0 ? 0 : (target > max ? max : target));
      });
    }
    _lastGridViewForScroll = isGridView;
    // v1.7.19 S1：搜索词非空时空间也进结果（按名称匹配），
    // 命中则在物品列表上方出「空间」分组卡；两组独立计数互不挤占。
    // v1.13.4：与物品过滤同源——取 250ms 防抖后写入 ItemProvider 的 searchQuery
    final query = itemProvider.searchQuery.trim().toLowerCase();
    final spaceMatches =
        query.isEmpty ? <Space>[] : _matchingSpaces(query, spaceProvider);
    if (items.isEmpty && spaceMatches.isEmpty) {
      return _buildEmptyState(context, itemProvider);
    }

    Widget listWidget;
    if (isGridView) {
      final density = CardDensitySpec.of(context);
      listWidget = SlidableAutoCloseBehavior(
        child: GridView.builder(
          controller: itemScrollController,
          padding: const EdgeInsets.only(left: AppSpacing.lg, right: AppSpacing.lg, bottom: AppSpacing.lg, top: AppSpacing.xs),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: density.gridColumns,
            crossAxisSpacing: density.cardSpacing,
            mainAxisSpacing: density.cardSpacing,
            // 0.78：卡片高度贴近内容，价格下方不再留大片空白（原 0.68 偏矮导致底部空洞）
            childAspectRatio: 0.78,
          ),
          itemCount: items.length,
          itemBuilder: (context, index) =>
              _buildGridItemCard(context, items[index], itemProvider, spaceProvider),
        ),
      );
    } else {
      listWidget = SlidableAutoCloseBehavior(
        child: ListView.builder(
          controller: itemScrollController,
          padding: const EdgeInsets.only(left: AppSpacing.lg, right: AppSpacing.lg, bottom: AppSpacing.lg, top: AppSpacing.xs),
          itemCount: items.length,
          itemBuilder: (context, index) =>
              _buildItemCard(context, items[index], itemProvider, spaceProvider),
        ),
      );
    }
    if (spaceMatches.isEmpty) return listWidget;
    // v1.13.4：空间结果限高 28% 屏高防挤爆，内部可滚动，下方物品列表始终可见
    return Column(
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.28,
          ),
          child: SingleChildScrollView(child: _buildSpaceResults(context, spaceMatches)),
        ),
        Expanded(child: listWidget),
      ],
    );
        },
      );
  }

  /// S1：按名称匹配空间（currentSpaces 已排除回收站/垃圾桶等特殊空间）。
  List<Space> _matchingSpaces(String query, SpaceProvider spaceProvider) {
    final q = query.toLowerCase();
    return spaceProvider.currentSpaces
        .where((s) => s.name.toLowerCase().contains(q))
        .toList();
  }

  /// S1：空间层级路径（如 客厅 > 电视柜）；父级不在列表则尽力展示已有链。
  /// v1.13.14 第 3 项：收敛到公共实现（visited 环守卫 + 深度截断）。
  String _spacePathFor(Space space, List<Space> all) {
    return formatSpacePath(all, space.id);
  }

  /// v1.7.19 S1：空间结果分组卡——点词条直达空间页。
  Widget _buildSpaceResults(BuildContext context, List<Space> matches) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: AppSpacing.lg, right: AppSpacing.lg, top: AppSpacing.xs),
      child: Card(
        margin: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.xs),
              child: Text(
                '空间 ${matches.length}',
                style: AppText.bodySmall(context).copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    ),
              ),
            ),
            for (final space in matches)
              Builder(
                builder: (context) {
                  final all = context
                      .read<SpaceProvider>()
                      .currentSpaces;
                  final path = _spacePathFor(space, all);
                  return ListTile(
                    dense: true,
                    leading: Icon(Icons.folder_outlined,
                        color: colorScheme.onSurfaceVariant),
                    title: Text(space.name),
                    subtitle:
                        path != space.name
                            ? Text(path, maxLines: 1, overflow: TextOverflow.ellipsis)
                            : null,
                    trailing: const Icon(Icons.chevron_right_outlined),
                    onTap: () {
                      _searchFocus.unfocus();
                      AppNavigation.goToSpace(space.id);
                    },
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  /// 先判状态再渲染（§3.1）：范围内有物品但筛选结果为 0 → 空态 B；
  /// 真无数据 → 空态 A。判定基于已防抖的结果，保持 250ms 防抖与 Center 居中。

  /// 空态 A：真无数据

  /// 空态 B：筛选无结果——「清除筛选」是恢复首选，置于主操作之前。

  /// 清空关键词与全部筛选 Chip，保留空间层级不跳转；沿用现有 250ms 防抖。

  Widget _buildGridItemCard(BuildContext context, dynamic item,
      ItemProvider itemProvider, SpaceProvider spaceProvider) {
    final i = item as Item;
    final space = spaceProvider.spaces.firstWhere(
      (s) => s.id == i.spaceId,
      orElse: () => Space(
        id: '', houseId: i.houseId, name: '未知位置', type: 'room',
        createdAt: DateTime.now(), updatedAt: DateTime.now(),
      ),
    );
    final spacePath = _getSpacePath(space, spaceProvider);
    final isExpired = isExpiredByCalendarDay(i);
    // v1.13.1 批次 2：以防抖后的 itemProvider.searchQuery 判定搜索态，
    // 避免打字瞬间闪烁；搜索态用可点击空间路径微标替代重复的路径文本。
    final searchingLocation =
        itemProvider.searchQuery.trim().isNotEmpty && space.id.isNotEmpty;
    // G2：网格卡主体下沉到 widgets/item_card.dart（home/space 共用）
    return itemGridCard(
      context: context,
      item: i,
      heroTag: 'home-grid-${i.id}',
      displayMode: _displayMode,
      metaText: searchingLocation ? '×${i.quantity}' : '$spacePath  ×${i.quantity}',
      searchLocationPath: searchingLocation ? spacePath : null,
      onLocationTap: searchingLocation
          ? () {
              _searchFocus.unfocus();
              AppNavigation.goToSpace(space.id);
            }
          : null,
      defaultSubLines: const [],
      isSelectionMode: _isSelectionMode,
      isSelected: _selectedItemIds.contains(i.id),
      isExpired: isExpired,
      startActionPane: _buildLeftSlideActions(context, i, itemProvider, spaceProvider, isExpired),
      endActionPane: _buildRightSlideActions(context, i, itemProvider, spaceProvider, isExpired),
      onToggleSelection: () => _toggleItemSelection(i.id),
      onLongPress: () {
        _toggleSelectionMode();
        _toggleItemSelection(i.id);
      },
      onDetailClosed: () async {
        if (!mounted) return;
        final houseProvider = context.read<HouseProvider>();
        final currentHouse = houseProvider.currentHouse;
        if (currentHouse != null) {
          await context.read<ItemProvider>().loadItems(currentHouse.id);
        }
      },
    );
  }

  Widget _buildItemCard(
      BuildContext context, dynamic item, ItemProvider itemProvider, SpaceProvider spaceProvider) {
    final i = item as Item;
    final space = spaceProvider.spaces.firstWhere(
      (s) => s.id == i.spaceId,
      orElse: () => Space(id: '', houseId: i.houseId, name: '未知位置', type: 'room', createdAt: DateTime.now(), updatedAt: DateTime.now()),
    );
    final spacePath = _getSpacePath(space, spaceProvider);
    final isExpired = isExpiredByCalendarDay(i);
    final searchingLocation =
        itemProvider.searchQuery.trim().isNotEmpty && space.id.isNotEmpty;
    // G2：列表卡三态（选择/常规/价格）下沉到 widgets/item_card.dart
    return itemListCard(
      context: context,
      item: i,
      displayMode: _displayMode,
      isSelectionMode: _isSelectionMode,
      isSelected: _selectedItemIds.contains(i.id),
      isExpired: isExpired,
      subtitle: searchingLocation ? '' : spacePath,
      searchLocationPath: searchingLocation ? spacePath : null,
      onLocationTap: searchingLocation
          ? () {
              _searchFocus.unfocus();
              AppNavigation.goToSpace(space.id);
            }
          : null,
      startActionPane: _buildLeftSlideActions(context, i, itemProvider, spaceProvider, isExpired),
      endActionPane: _buildRightSlideActions(context, i, itemProvider, spaceProvider, isExpired),
      onToggleSelection: () => _toggleItemSelection(i.id),
      onLongPress: () {
        _toggleSelectionMode();
        _toggleItemSelection(i.id);
      },
      onDetailClosed: () async {
        if (!mounted) return;
        final houseProvider = context.read<HouseProvider>();
        final currentHouse = houseProvider.currentHouse;
        if (currentHouse != null) {
          await context.read<ItemProvider>().loadItems(currentHouse.id);
        }
      },
    );
  }








  /// v1.13.14 第 3 项：收敛到公共实现（带 visited 环守卫；旧实现成环会死循环）
  @override
  String _getSpacePath(Space space, SpaceProvider spaceProvider) {
    return formatSpacePath(spaceProvider.spaces, space.id, separator: ' - ');
  }

  /// 过期文案单一出口：阈值从 settingsProvider 读，5 档判定/文案/色 token
  /// 全部来自 ExpiryInfo，页内不再有 isExpired 分支与 7/30 硬编码。

  /// 列出受影响对象与数量（每行「物品名 · 位置」，最多 5 行）。

  /// 批量删除：按实际目标空间分组。混合批次拆成 2 个独立确认框（危险 → 可逆）。
  /// 两框可各自独立取消；dialog 的 ctx pop 后失效，第二框与后续 await 一律用
  /// await 前取好的页面 State.context，避免 use_build_context_synchronously fatal。

  /// 混合批次删除：回收站物品彻底删除，其余移入回收站。
  /// 确认弹窗 pop 之后其 context 失效，句柄必须在 await 前取好。

  /// H3 批量物品跨家庭：多选 → 过滤回收站物品 → 选目标家庭 → 选目标空间 →
  /// 确认（N 件 → 家庭·路径）→ 带进度逐条走 /move（服务端 house_id 跟目标空间走）。

  /// 批量删除。注意：确认弹窗 pop 之后其 context 会失效，
  /// 因此这里必须用页面自身的 [context]（State.context），
  /// 并在异步循环开始前就取好 ScaffoldMessenger 句柄。

  @override
  void _setSpecialSpaceIds(SpaceProvider spaceProvider, ItemProvider itemProvider, String houseId) {
    final specialSpaceIds = <String>[];
    
    // 获取回收站空间
    final recycleSpace = spaceProvider.getRecycleBinSpace(houseId);
    if (recycleSpace != null) {
      specialSpaceIds.add(recycleSpace.id);
    }

    // 获取垃圾桶空间
    Space? trashSpace;
    for (final space in spaceProvider.spaces) {
      if (space.houseId == houseId && space.type == 'trash') {
        trashSpace = space;
        break;
      }
    }
    if (trashSpace != null) {
      specialSpaceIds.add(trashSpace.id);
    }
    
    // 待整理空间不应该被排除，用户应该能在首页看到待整理的物品
    
    // 设置到 itemProvider
    itemProvider.setSpecialSpaceIds(specialSpaceIds);
  }
  
  // 设置空间名称缓存用于搜索
  void _setSpaceNames(SpaceProvider spaceProvider, ItemProvider itemProvider) {
    final spaceNames = <String, String>{};
    for (final space in spaceProvider.spaces) {
      spaceNames[space.id] = space.name;
    }
    itemProvider.setSpaceNames(spaceNames);
  }


}