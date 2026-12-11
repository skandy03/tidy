import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:shared_preferences/shared_preferences.dart';
import '../../providers/house_provider.dart';
import '../../providers/item_provider.dart';
import '../../providers/category_provider.dart';
import '../../providers/space_provider.dart';
import '../../providers/tag_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/notification_provider.dart';
import '../../providers/attribute_provider.dart';
import '../../models/models.dart';
import '../../domain/expiry_semantics.dart';
import '../../utils/quantity_actions.dart';
import '../item/item_detail_page.dart';
import '../notification/notification_page.dart';
import '../stats/total_value_items_page.dart';
import '../qr/qr_print_center_page.dart';
import 'expired_items_page.dart';
import 'restock_page.dart';
import '../../widgets/space_target_selector.dart';
import '../../widgets/batch_progress.dart';
import '../../widgets/slidable_action_button.dart';
import '../../widgets/item_card.dart';
import '../../widgets/list_layout_toggle.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/no_house_guide_view.dart';
import '../../widgets/filter_chip.dart';
import 'shopping_list_page.dart';
import '../../theme/app_text.dart';
import '../../theme/app_spacing.dart';
import '../../utils/app_navigation.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/batch_feedback.dart';

class HomeTab extends StatefulWidget {
  const HomeTab({super.key});

  @override
  State<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<HomeTab> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  Timer? _searchDebounce;

  // v1.7.19 S2：搜索历史——最近 10 条，去重最新在前，SharedPreferences 持久化。
  static const String _kSearchHistoryPref = 'home_search_history';
  static const int _kSearchHistoryMax = 10;
  List<String> _searchHistory = [];

  @override
  void initState() {
    super.initState();
    _loadDisplayMode();
    _loadSearchHistory();
    // S2：历史面板依赖「聚焦 + 输入框为空」两个状态，任一变化都要刷新面板显隐。
    _searchFocus.addListener(_onSearchUiChanged);
    _searchController.addListener(_onSearchUiChanged);
  }

  void _onSearchUiChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadSearchHistory() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _searchHistory = prefs.getStringList(_kSearchHistoryPref) ?? [];
    });
  }

  Future<void> _addSearchHistory(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    _searchHistory
      ..remove(q)
      ..insert(0, q);
    while (_searchHistory.length > _kSearchHistoryMax) {
      _searchHistory.removeLast();
    }
    if (!mounted) return;
    setState(() {});
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kSearchHistoryPref, _searchHistory);
  }

  Future<void> _clearSearchHistory() async {
    setState(() => _searchHistory = []);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kSearchHistoryPref);
  }

  /// 点历史词条：回填 + 立即执行搜索（不走防抖）+ 收起键盘与面板。
  void _applyHistoryQuery(String q) {
    _searchDebounce?.cancel();
    _searchController.text = q;
    _addSearchHistory(q);
    if (!mounted) return;
    context.read<ItemProvider>().setSearchQuery(q);
    _searchFocus.unfocus();
  }

  /// 连续输入时只在停顿 250ms 后过滤，避免每敲一个字符重建整列表+图片卡片。
  void _applySearchDebounced(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      context.read<ItemProvider>().setSearchQuery(value);
      // S2：防抖落定即记一条历史（空词不计）。
      _addSearchHistory(value);
    });
  }
  String _sortBy = 'createdAt';
  String _displayMode = 'default'; // default, expire, price
  String? _lastHouseId;

  // A 项：购物清单待购数（低库存计数按家庭缓存，避免每次重建 N+1）
  Future<int>? _shoppingCountFuture;
  String? _shoppingCountHouseId;
  int _lastSpaceCount = 0;
  bool _isSelectionMode = false;
  final Set<String> _selectedItemIds = {};

  void _toggleSelectionMode() {
    // v6 5.4：查看角色只读——长按不进入批量选择模式（编辑/删除/移库全隐藏）
    if (!_isSelectionMode && !context.read<HouseProvider>().canEdit) return;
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

  void _selectAll(List<dynamic> items) {
    setState(() {
      final allSelected = items.isNotEmpty &&
          items.every((item) => _selectedItemIds.contains(item.id as String));
      if (allSelected) {
        _selectedItemIds.clear();
      } else {
        _selectedItemIds.addAll(items.map((item) => item.id as String));
      }
    });
  }

  void _clearSelection() {
    setState(() {
      _selectedItemIds.clear();
    });
  }

  Future<void> _loadDisplayMode() async {
    final prefs = await SharedPreferences.getInstance();
    final savedMode = prefs.getString('home_display_mode');
    if (savedMode != null && mounted) {
      setState(() {
        _displayMode = savedMode;
      });
    }
  }

  Future<void> _saveDisplayMode(String mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('home_display_mode', mode);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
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
                '请检查服务器连接后重试，或到「我的 → 服务器设置」确认地址。',
            onRetry: () => houseProvider.init(),
          );
        }

        return Consumer2<SpaceProvider, ItemProvider>(
          builder: (context, spaceProvider, itemProvider, _) {
            // 当家庭变化或空间数据变化时，设置特殊空间ID
            // 必须在 post-frame 回调中执行，避免在 build 期间调用 notifyListeners
            if (_lastHouseId != currentHouse.id || _lastSpaceCount != spaceProvider.spaces.length) {
              _lastHouseId = currentHouse.id;
              _lastSpaceCount = spaceProvider.spaces.length;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  _setSpecialSpaceIds(spaceProvider, itemProvider, currentHouse.id);
                  _setSpaceNames(spaceProvider, itemProvider);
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
                                    Icon(Icons.print_outlined, size: 18),
                                    SizedBox(width: 8),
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
                  // F4（D-2 A）：NestedScrollView——统计 banner 放 outer header
                  // 随滚动收起；标题行/搜索/筛选/排序条在 inner body 常驻钉住，
                  // 物品可视区扩大（原 Column 固定头 7 段占 ~55% 屏高）。
                  child: NestedScrollView(
                    headerSliverBuilder: (context, innerBoxIsScrolled) => [
                      SliverToBoxAdapter(
                        child: _buildStatisticsBanner(context, currentHouse.id),
                      ),
                    ],
                    body: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        if (!_isSelectionMode)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: <Widget>[
                                Text(
                                  '我的收纳',
                                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                ),
                                Row(
                                  children: <Widget>[
                                    _buildNotificationButton(context),
                                    const SizedBox(width: 8),
                                    _buildHouseSelector(context, houseProvider, currentHouse),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        _buildSearchBar(context),
                        const SizedBox(height: 8),
                        _buildCategoryFilter(context),
                        const SizedBox(height: 8),
                        _buildTagFilter(context),
                        _buildSortAndPropertyBar(context),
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
    return Container(
      padding: const EdgeInsets.only(left: 16, right: 16, top: 8, bottom: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            '物品列表',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
          ),
          Row(
            children: [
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
                Icon(Icons.check, size: 18, color: Theme.of(context).colorScheme.primary)
              else
                const SizedBox(width: 18),
              const SizedBox(width: 8),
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
      'expireDate': '最近过期',
      'price': '最高价格',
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
                Icon(Icons.check, size: 18, color: Theme.of(context).colorScheme.primary)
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

  /// 过期统计卡常驻可见：任何显示模式都显示「已过期 / 即将过期」两张卡；
  /// price 模式在下方追加「物品总价 / 日均成本」，功能不丢失。
  /// 去掉全部 LinearGradient / Colors.white / 阴影，改用 primaryContainer 表面分层。
  /// G1 拆区：横幅自带 Consumer3<Item, Space, Settings>，原顶层构建期的
  /// 过期/临期计算原样搬入（纯函数，逻辑不变），设置变化只重建本区块。
  Widget _buildStatisticsBanner(BuildContext context, String houseId) {
    return Consumer3<ItemProvider, SpaceProvider, SettingsProvider>(
      builder: (context, itemProvider, spaceProvider, settingsProvider, _) {
        final expiredItems = itemProvider.getExpiredItems(houseId);
        final expiringItems =
            itemProvider.getExpiringItems(houseId, settingsProvider.expiringThresholdDays);

        // 过滤掉回收站和垃圾桶空间的物品
        final excludedSpaceTypes = {'recycle', 'trash'};
        final excludedSpaceIds = spaceProvider.spaces
            .where((s) => excludedSpaceTypes.contains(s.type))
            .map((s) => s.id)
            .toSet();
        final filteredExpiredItems = expiredItems.where((item) => !excludedSpaceIds.contains(item.spaceId)).toList();
        final filteredExpiringItems = expiringItems.where((item) => !excludedSpaceIds.contains(item.spaceId)).toList();

        final expiredCount = filteredExpiredItems.length;
        final expiringCount = filteredExpiringItems.length;
        final items = itemProvider.items;
        final threshold = settingsProvider.expiringThresholdDays;
    final expiredCard = _buildStatCard(
      context,
      label: '已过期',
      value: '$expiredCount 件',
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => const ExpiredItemsPage(isExpiring: false),
        ),
      ),
      semanticsLabel: '已过期 $expiredCount 件，点击查看列表',
      valueIsError: true,
    );
    final expiringCard = _buildStatCard(
      context,
      label: '$threshold 天内过期',
      value: '$expiringCount 件',
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => const ExpiredItemsPage(isExpiring: true),
        ),
      ),
      semanticsLabel: '$threshold 天内过期 $expiringCount 件，点击查看列表',
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(child: expiredCard),
              const SizedBox(width: 12),
              Expanded(child: expiringCard),
            ],
          ),
        ),
        _buildShoppingListCard(context),
        if (_displayMode == 'price')
          _buildPriceStatCards(context, items),
      ],
        );
        },
      );
  }

  /// A 项：购物清单入口卡——待购数为低库存计数（按家庭缓存，避免每次重建 N+1）。
  /// 从清单页返回时刷新计数（勾买入库后物品离开低库存集合）。
  Widget _buildShoppingListCard(BuildContext context) {
    return Consumer2<HouseProvider, ItemProvider>(
      builder: (context, houseProvider, itemProvider, _) {
        final house = houseProvider.currentHouse;
        if (house != null && _shoppingCountHouseId != house.id) {
          _shoppingCountHouseId = house.id;
          _shoppingCountFuture = null;
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: Icon(
                Icons.shopping_cart_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: const Text('购物清单'),
              subtitle: const Text('低库存物品汇总，出门前勾一勾'),
              trailing: house == null
                  ? const Icon(Icons.chevron_right_outlined)
                  : FutureBuilder<int>(
                      future: _shoppingCountFuture ??=
                          itemProvider.getLowStockItemsCount(house.id),
                      builder: (context, snap) {
                        final n = snap.data ?? 0;
                        if (n <= 0) {
                          return const Icon(Icons.chevron_right_outlined);
                        }
                        return Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.primaryContainer,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '$n 件待购',
                            style: AppText.bodySmall(context).copyWith(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onPrimaryContainer,
                            ),
                          ),
                        );
                      },
                    ),
              onTap: house == null
                  ? null
                  : () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const ShoppingListPage(),
                        ),
                      );
                      // 返回后刷新待购数（可能有勾买入库）
                      setState(() {
                        _shoppingCountFuture = null;
                      });
                    },
            ),
          ),
        );
      },
    );
  }

  /// price 模式的遗留两张卡：语义色底 + 自适应数值，避免长价格溢出。
  Widget _buildPriceStatCards(BuildContext context, List<dynamic> items) {
    final totalPrice = items.fold(0.0, (sum, item) => sum + (item.price ?? 0) * item.quantity);
    return FutureBuilder<double>(
      future: _calculateTotalDailyCost(items),
      builder: (context, snapshot) {
        final dailyCost = snapshot.data ?? 0.0;
        final value1 = '¥${totalPrice >= 10000 ? totalPrice.toInt() : totalPrice.toStringAsFixed(2)}';
        final value2 = dailyCost > 0 ? '¥${dailyCost.toStringAsFixed(2)}' : '¥--';
        final screenWidth = MediaQuery.of(context).size.width;
        final cardWidth = (screenWidth - 32 - 12) / 2 - 32;
        // 基准与 headlineMedium 一致（28sp），只向下收缩防溢出，不放大；
        // 收缩结果量化到字阶（P2-8），不产生 27.3 这类非字阶值
        final fontSize = _quantizeToStatLadder(
          _calculateUniformFontSize(
            [value1, value2],
            cardWidth,
            baseFontSize: 28,
          ),
        );
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Row(
            children: [
              Expanded(
                child: _buildStatCard(
                  context,
                  label: '物品总价',
                  value: value1,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const TotalValueItemsPage(),
                    ),
                  ),
                  semanticsLabel: '物品总价 $value1，点击查看列表',
                  fontSize: fontSize,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildStatCard(
                  context,
                  label: '日均成本',
                  value: value2,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const TotalValueItemsPage(),
                    ),
                  ),
                  semanticsLabel: '日均成本 $value2，点击查看明细',
                  fontSize: fontSize,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<double> _calculateTotalDailyCost(List<dynamic> items) async {
    final attributeProvider = context.read<AttributeProvider>();
    final itemProvider = context.read<ItemProvider>();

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

    if (purchaseDateAttr.id.isEmpty) return 0.0;

    double totalDailyCost = 0.0;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    for (final item in items) {
      final itemTotalPrice = (item.price ?? 0) * item.quantity;
      if (itemTotalPrice <= 0) continue;

      final attrs = await itemProvider.getItemAttributes(item.id);
      final dateStr = attrs[purchaseDateAttr.id];
      if (dateStr == null || dateStr.isEmpty) continue;

      try {
        final purchaseDate = DateTime.parse(dateStr);
        final purchaseDay = DateTime(purchaseDate.year, purchaseDate.month, purchaseDate.day);
        final daysOwned = today.difference(purchaseDay).inDays;
        if (daysOwned >= 0) {
          totalDailyCost += itemTotalPrice / (daysOwned == 0 ? 1 : daysOwned);
        }
      } catch (_) {
        continue;
      }
    }

    return totalDailyCost;
  }

  /// 统计数值字号阶梯：headlineMedium(28) 起向下 7 级（P2-8）。
  /// 连续无级收缩会破坏字阶节奏，收缩结果对齐到本阶梯。
  static const List<double> _statFontLadder = [28, 24, 22, 20, 18, 16, 14];

  double _quantizeToStatLadder(double size) {
    for (final step in _statFontLadder) {
      if (size >= step) return step;
    }
    return _statFontLadder.last;
  }

  double _calculateUniformFontSize(List<String> values, double maxWidth, {double baseFontSize = 32}) {
    final maxTextWidth = values.map((value) {
      final textPainter = TextPainter(
        text: TextSpan(
          text: value,
          // P2-8：测量带上 textScaler——无障碍大字下真实渲染更宽，
          // 不带会低估宽度导致溢出。此处裸写仅为离屏测量，不用于渲染。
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
  Widget _buildStatCard(
    BuildContext context, {
    required String label,
    required String value,
    required VoidCallback onTap,
    required String semanticsLabel,
    bool valueIsError = false,
    double? fontSize,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final valueColor = valueIsError ? colorScheme.error : colorScheme.onPrimaryContainer;
    return Semantics(
      button: true,
      label: semanticsLabel,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 72),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          child: Container(
            // 真机反馈：统计卡与购物清单卡（ListTile 两行 72dp）等高；
            // 只压内边距不动字号，minHeight 72 收口。
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(AppRadius.lg),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  label,
                  style: AppText.bodySmall(context).copyWith(
                        color: colorScheme.onPrimaryContainer,
                      ),
                ),
                const SizedBox(height: AppSpacing.xs),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    value,
                    maxLines: 1,
                    // V5：与 _calculateUniformFontSize 的测量字重（bold）一致，
                    // 不再用默认 w400 渲染导致数值偏细、测量失真。
                    style: AppText.headlineMedium(context).copyWith(
                          color: valueColor,
                          fontSize: fontSize,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSearchBar(BuildContext context) {
    return Consumer<ItemProvider>(
      builder: (context, itemProvider, _) {
    final colorScheme = Theme.of(context).colorScheme;
    // v1.7.19 S2：聚焦且无输入词时下拉展示历史。
    final showHistory = _searchFocus.hasFocus &&
        _searchController.text.isEmpty &&
        _searchHistory.isNotEmpty;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Container(
            // v1.7.24 G1：显式固定 44dp 框高——F9 收矮后文字区 40dp 而 M3
            // prefixIcon 默认 minHeight 48 会把图标区撑高，hint 视觉偏上。
            height: 44,
            // §4.4：搜索框底色按亮度取 L1 层级（浅色页面底是 surfaceContainerLow，
            // 同色会隐形；深色页面底是 surface，需用 surfaceContainerLow 提亮）
            decoration: BoxDecoration(
              color: Theme.of(context).brightness == Brightness.light
                  ? colorScheme.surface
                  : colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(AppRadius.pill),
              border: Border.all(color: colorScheme.outline, width: 1),
            ),
            child: TextField(
              controller: _searchController,
              focusNode: _searchFocus,
          style: AppText.bodyMedium(context).copyWith(color: colorScheme.onSurface),
          decoration: InputDecoration(
            hintText: '搜索名称、分类、位置、标签、备注、品牌等...',
            hintStyle: AppText.bodyMedium(context).copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
            // 外层 Container 已自画底色+描边；必须显式关掉全局
            // inputDecorationTheme 的三件套（filled 填色 / enabledBorder /
            // focusedBorder），漏一个都会在 pill 圆角上叠加主题层的
            // 底色或描边（真机可见底纹溢出、聚焦双层边框）。
            filled: false,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            prefixIcon: Padding(
              // v1.7.24 G1：原 only(left/right) 无 vertical，图标贴顶。
              padding: const EdgeInsets.only(left: 16, right: 8, top: 10, bottom: 10),
              child: Icon(Icons.search_outlined,
                  size: 20, color: colorScheme.onSurfaceVariant),
            ),
            suffixIcon: _searchController.text.isNotEmpty
                ? IconButton(
                    // v1.7.24 G1：默认 48dp 点击区同样会把 44dp 框撑高。
                    constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                    padding: EdgeInsets.zero,
                    icon: Icon(Icons.clear_outlined,
                        size: 20, color: colorScheme.onSurfaceVariant),
                    onPressed: () {
                      _searchDebounce?.cancel();
                      _searchController.clear();
                      itemProvider.setSearchQuery('');
                    },
                  )
                : null,
            border: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
            // v1.7.24 G1：图标区不再吃 M3 默认 minWidth/minHeight 48，
            // 与文字区同高（44 - 上下各 10 = 24 图标行）才垂直居中。
            prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
            isDense: true,
          ),
          onChanged: _applySearchDebounced,
        ),
      ),
        ),
        if (showHistory) _buildSearchHistory(context),
      ],
        );
        },
      );
  }

  /// v1.7.19 S2：搜索历史面板——聚焦且输入框为空时展示，点词条回填即搜。
  Widget _buildSearchHistory(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(left: 16, right: 16, top: 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: colorScheme.outlineVariant, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text('搜索历史',
                  style: AppText.bodySmall(context)
                      .copyWith(fontWeight: FontWeight.w500)),
              const Spacer(),
              InkWell(
                onTap: _clearSearchHistory,
                borderRadius: BorderRadius.circular(AppRadius.sm),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.delete_outline_outlined,
                          size: 14, color: colorScheme.onSurfaceVariant),
                      const SizedBox(width: 4),
                      Text('清空',
                          style: AppText.bodySmall(context)
                              .copyWith(color: colorScheme.onSurfaceVariant)),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final q in _searchHistory)
                InkWell(
                  onTap: () => _applyHistoryQuery(q),
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                      border: Border.all(
                          color: colorScheme.outlineVariant, width: 1),
                    ),
                    child: Text(
                      q,
                      style: AppText.bodySmall(context)
                          .copyWith(color: colorScheme.onSurface),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryFilter(BuildContext context) {
    return Consumer2<CategoryProvider, ItemProvider>(
      builder: (context, categoryProvider, itemProvider, _) {
    return SizedBox(
      // v1.8.4 H 组：容器 40→48，给 36dp 视觉 chip + 上下命中区留足高度
      //（此前 height:40 + vertical:4 把 chip 压到 32dp，是两页观感割裂根源）
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 0),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: _buildCategoryChip(
              '全部',
              itemProvider.selectedCategory == null,
              () => itemProvider.setSelectedCategory(null),
              context,
            ),
          ),
          ...categoryProvider.categories.map((category) {
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _buildCategoryChip(
                category.name,
                itemProvider.selectedCategory == category.name,
                () => itemProvider.setSelectedCategory(
                  itemProvider.selectedCategory == category.name ? null : category.name,
                ),
                context,
              ),
            );
          }),
        ],
      ),
        );
        },
      );
  }

  /// §4.3 筛选 Chip：v1.7.18 P5 起委托共享组件 AppFilterChip
  /// （widgets/filter_chip.dart），与统计页维度切换单一样式源。
  Widget _buildCategoryChip(
      String label, bool selected, VoidCallback onTap, BuildContext context) {
    return AppFilterChip(label: label, selected: selected, onTap: onTap);
  }

  Widget _buildTagFilter(BuildContext context) {
    return Consumer2<TagProvider, ItemProvider>(
      builder: (context, tagProvider, itemProvider, _) {
    if (tagProvider.tags.isEmpty) {
      return const SizedBox.shrink();
    }

    return SizedBox(
      // v1.8.4 H 组：与分类行同款 48dp 容器（36 视觉 + 12 命中区）
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 0),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: _buildCategoryChip(
              '全部',
              itemProvider.selectedTag == null,
              () => itemProvider.setSelectedTag(null),
              context,
            ),
          ),
          ...tagProvider.tags.map((tag) {
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _buildCategoryChip(
                tag.name,
                itemProvider.selectedTag == tag.name,
                () => itemProvider.setSelectedTag(
                  itemProvider.selectedTag == tag.name ? null : tag.name,
                ),
                context,
              ),
            );
          }),
        ],
      ),
        );
        },
      );
  }

  Widget _buildItemList(BuildContext context) {
    return Consumer2<ItemProvider, SpaceProvider>(
      builder: (context, itemProvider, spaceProvider, _) {
    final items = itemProvider.items;
    // v1.7.19 S1：搜索词非空时空间也进结果（按名称匹配），
    // 命中则在物品列表上方出「空间」分组卡；两组独立计数互不挤占。
    final query = _searchController.text.trim().toLowerCase();
    final spaceMatches =
        query.isEmpty ? <Space>[] : _matchingSpaces(query, spaceProvider);
    if (items.isEmpty && spaceMatches.isEmpty) {
      return _buildEmptyState(context, itemProvider);
    }

    Widget listWidget;
    if (context.select<SettingsProvider, bool>((s) => s.isGridView)) {
      listWidget = SlidableAutoCloseBehavior(
        child: GridView.builder(
          padding: const EdgeInsets.only(left: 16, right: 16, bottom: 16, top: 4),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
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
          padding: const EdgeInsets.only(left: 16, right: 16, bottom: 16, top: 4),
          itemCount: items.length,
          itemBuilder: (context, index) =>
              _buildItemCard(context, items[index], itemProvider, spaceProvider),
        ),
      );
    }
    if (spaceMatches.isEmpty) return listWidget;
    return Column(
      children: [
        _buildSpaceResults(context, spaceMatches),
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
  String _spacePathFor(Space space, List<Space> all) {
    final parts = <String>[space.name];
    var current = space;
    var guard = 0;
    while (current.parentId != null && guard++ < 8) {
      Space? parent;
      for (final s in all) {
        if (s.id == current.parentId) {
          parent = s;
          break;
        }
      }
      if (parent == null) break;
      parts.insert(0, parent.name);
      current = parent;
    }
    return parts.join(' > ');
  }

  /// v1.7.19 S1：空间结果分组卡——点词条直达空间页。
  Widget _buildSpaceResults(BuildContext context, List<Space> matches) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 16, top: 4),
      child: Card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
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
                        path != space.name ? Text(path, maxLines: 1) : null,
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
  Widget _buildEmptyState(BuildContext context, ItemProvider itemProvider) {
    final hasFilters = _searchController.text.isNotEmpty ||
        itemProvider.selectedCategory != null ||
        itemProvider.selectedTag != null;
    final scopeHasItems = itemProvider.allItems.isNotEmpty;
    if (scopeHasItems && hasFilters) {
      return _buildFilterEmptyState(context, itemProvider);
    }
    return _buildDataEmptyState(context);
  }

  /// 空态 A：真无数据
  Widget _buildDataEmptyState(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Semantics(
              excludeSemantics: true,
              child: Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.inventory_2_outlined,
                    size: 64, color: colorScheme.onPrimaryContainer),
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            Text('这里还没有物品',
                style: AppText.titleLarge(context).copyWith(color: colorScheme.onSurface)),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '点右上角 + 录入第一件物品',
              textAlign: TextAlign.center,
              style: AppText.bodyMedium(context).copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: AppSpacing.xl),
            FilledButton(
              onPressed: () => AppNavigation.goToTab(2),
              child: const Text('去录入'),
            ),
          ],
        ),
      ),
    );
  }

  /// 空态 B：筛选无结果——「清除筛选」是恢复首选，置于主操作之前。
  Widget _buildFilterEmptyState(BuildContext context, ItemProvider itemProvider) {
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Semantics(
              excludeSemantics: true,
              child: Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.search_off_outlined,
                    size: 64, color: colorScheme.onPrimaryContainer),
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            Text('没有找到匹配的物品',
                style: AppText.titleLarge(context).copyWith(color: colorScheme.onSurface)),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '换个关键词，或清除筛选条件再试试',
              textAlign: TextAlign.center,
              style: AppText.bodyMedium(context).copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: AppSpacing.xl),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                OutlinedButton(
                  onPressed: () => _clearFilters(itemProvider),
                  child: const Text('清除筛选'),
                ),
                const SizedBox(width: AppSpacing.sm),
                FilledButton(
                  onPressed: () => AppNavigation.goToTab(2),
                  child: const Text('去录入'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 清空关键词与全部筛选 Chip，保留空间层级不跳转；沿用现有 250ms 防抖。
  void _clearFilters(ItemProvider itemProvider) {
    _searchDebounce?.cancel();
    _searchController.clear();
    itemProvider.setSearchQuery('');
    itemProvider.setSelectedCategory(null);
    itemProvider.setSelectedTag(null);
  }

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
    // G2：网格卡主体下沉到 widgets/item_card.dart（home/space 共用）
    return itemGridCard(
      context: context,
      item: i,
      displayMode: _displayMode,
      metaText: '$spacePath  ×${i.quantity}',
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
    // G2：列表卡三态（选择/常规/价格）下沉到 widgets/item_card.dart
    return itemListCard(
      context: context,
      item: i,
      displayMode: _displayMode,
      isSelectionMode: _isSelectionMode,
      isSelected: _selectedItemIds.contains(i.id),
      isExpired: isExpired,
      subtitle: spacePath,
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
  ActionPane? _buildLeftSlideActions(BuildContext context, dynamic item, ItemProvider itemProvider, 
      SpaceProvider spaceProvider, bool isExpired) {
    if (isExpired) {
      return null;
    }
    // v6 5.4：查看角色无左滑写动作（服务端仍裁决）
    if (!context.read<HouseProvider>().canEdit) {
      return null;
    }
    final colorScheme = Theme.of(context).colorScheme;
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
              }, danger: true); // v1.8.4 J 组：回收站确认红色化（与「扔掉」同族）
            } else {
              await quickAdjustQuantity(ctx, item, itemProvider, delta: -1);
            }
          },
          backgroundColor: colorScheme.surfaceContainerHighest,
          foregroundColor: colorScheme.onSurfaceVariant,
          // 动态语义：数量 ≤1 时这个动作实际是「移至回收站」（见 onPressed 分支），
          // 语义标签必须与真实动作一致，不能照抄视觉文案「-1」。
          semanticsLabel: item.quantity <= 1 ? '移至回收站' : '减少数量',
          label: '-1',
          borderRadius: BorderRadius.circular(12),
        ),
        SlidableActionButton(
            onPressed: (context) async {
              await quickAdjustQuantity(context, item, itemProvider, delta: 1);
            },
          backgroundColor: colorScheme.primaryContainer,
          foregroundColor: colorScheme.onPrimaryContainer,
          semanticsLabel: '增加数量',
          label: '+1',
          borderRadius: BorderRadius.circular(12),
        ),
      ],
    );
  }

  ActionPane _buildRightSlideActions(BuildContext context, dynamic item, ItemProvider itemProvider, 
      SpaceProvider spaceProvider, bool isExpired) {
    final colorScheme = Theme.of(context).colorScheme;
    // v6 5.4：查看角色无右滑写动作——空 pane（无动作可滑）
    if (!context.read<HouseProvider>().canEdit) {
      return ActionPane(motion: const ScrollMotion(), extentRatio: 0, children: const []);
    }
    if (isExpired) {
      return ActionPane(
        motion: const ScrollMotion(),
        extentRatio: 0.32,
        children: [
          SlidableActionButton(
            onPressed: (context) => _navigateToRestockPage(context, item),
            backgroundColor: colorScheme.primaryContainer,
            foregroundColor: colorScheme.onPrimaryContainer,
            semanticsLabel: '补货',
            icon: Icons.refresh_outlined,
            label: '补货',
            borderRadius: BorderRadius.circular(12),
          ),
          SlidableActionButton(
            onPressed: (context) => _showConfirmDialog(context, '扔掉物品',
                '确定将物品移至垃圾桶吗？', () async {
              await _moveToTrashOrDelete(context, item, itemProvider, spaceProvider, true);
            }, danger: true), // v1.8.4 J 组：与「扔掉」按钮 error 红底同族
            // 危险操作保留固定位置 + 二次确认（§4.9 允许「若保留」路径）
            backgroundColor: colorScheme.error,
            foregroundColor: colorScheme.onError,
            semanticsLabel: '扔掉，移至垃圾桶，可在垃圾桶找回',
            icon: Icons.delete_outlined,
            label: '扔掉',
            borderRadius: BorderRadius.circular(12),
          ),
        ],
      );
    }

    return ActionPane(
      motion: const ScrollMotion(),
      // 恒定映射（§4.9）：右 = 复制/拆分，2 个动作固定 0.4，不随显示模式变化
      extentRatio: 0.32,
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
              final houseProvider = context.read<HouseProvider>();
              final currentHouse = houseProvider.currentHouse;
              if (currentHouse != null) {
                await context.read<ItemProvider>().loadItems(currentHouse.id);
              }
            }
          },
          backgroundColor: colorScheme.surfaceContainerHighest,
          foregroundColor: colorScheme.tertiary,
          semanticsLabel: '复制物品',
          icon: Icons.copy_outlined,
          label: '复制',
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
              final houseProvider = context.read<HouseProvider>();
              final currentHouse = houseProvider.currentHouse;
              if (currentHouse != null) {
                await context.read<ItemProvider>().loadItems(currentHouse.id);
              }
            }
          },
          backgroundColor: colorScheme.surfaceContainerHighest,
          foregroundColor: colorScheme.tertiary,
          semanticsLabel: '拆分物品',
          icon: Icons.cut_outlined,
          label: '拆分',
          borderRadius: BorderRadius.circular(12),
        ),
      ],
    );
  }

  void _showConfirmDialog(BuildContext context, String title, String message, Future<void> Function() onConfirm, {bool danger = false}) {
    // 统一走 danger_confirm_dialog：动词主按钮 + 取消默认焦点（§2.3）。
    // 标题本身即动词（移至回收站/扔掉物品），直接复用为主按钮文案。
    // v1.8.4 J 组：danger 模式附注「可在回收站/垃圾桶找回」，不用「无法撤销」。
    showActionConfirmDialog(
      context: context,
      title: title,
      message: message,
      confirmLabel: title,
      danger: danger,
      dangerNote: danger ? '可在回收站/垃圾桶找回' : null,
    ).then((confirmed) {
      if (confirmed == true) onConfirm();
    });
  }

  void _navigateToRestockPage(BuildContext context, dynamic item) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => RestockPage(item: item),
      ),
    );
  }

  Future<void> _moveToRecycleBin(BuildContext context, dynamic item, ItemProvider itemProvider,
      SpaceProvider spaceProvider) async {
    
    if (spaceProvider.spaces.isEmpty) {
      await spaceProvider.loadSpaces(item.houseId);
    }
    
    
    final recycleSpace = spaceProvider.getRecycleBinSpace(item.houseId);
    
    if (recycleSpace == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('未找到回收站')),
      );
      return;
    }

    
    // 服务端 DELETE 默认软删（移入回收站）
    await itemProvider.deleteItem(item);
    
    await itemProvider.loadItems(item.houseId);
    
    _setSpecialSpaceIds(spaceProvider, itemProvider, item.houseId);
    
  }



  Future<void> _moveToTrashOrDelete(BuildContext context, dynamic item, ItemProvider itemProvider, 
      SpaceProvider spaceProvider, bool isExpired) async {
    final trashSpace = spaceProvider.spaces.firstWhere(
      (s) => s.houseId == item.houseId && s.type == 'trash',
      orElse: () => Space(id: '', houseId: item.houseId, name: '垃圾桶', type: 'trash', createdAt: DateTime.now(), updatedAt: DateTime.now()),
    );
    
    if (trashSpace.id.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('未找到垃圾桶空间')),
      );
      return;
    }

    await itemProvider.moveItem(item, trashSpace.id);
    
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('物品已移至垃圾桶')),
      );
    }
  }

  String _getSpacePath(Space space, SpaceProvider spaceProvider) {
    List<String> path = [space.name];
    String? parentId = space.parentId;

    while (parentId != null) {
      final parent = spaceProvider.spaces.firstWhere(
        (s) => s.id == parentId,
        orElse: () => Space(id: '', houseId: '', name: '', type: 'room', createdAt: DateTime.now(), updatedAt: DateTime.now()),
      );
      if (parent.name.isEmpty) break;
      path.insert(0, parent.name);
      parentId = parent.parentId;
    }

    return path.join(' - ');
  }

  /// 过期文案单一出口：阈值从 settingsProvider 读，5 档判定/文案/色 token
  /// 全部来自 ExpiryInfo，页内不再有 isExpired 分支与 7/30 硬编码。
  Future<void> _batchMoveItems(BuildContext context, ItemProvider itemProvider, SpaceProvider spaceProvider) async {
    final allItems = itemProvider.allItems;
    final selectedItems = allItems.where((item) => _selectedItemIds.contains(item.id)).toList();
    
    if (selectedItems.isEmpty) return;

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
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已移动 ${selectedItems.length} 个物品')),
        );
      }
    }
  }

  /// 列出受影响对象与数量（每行「物品名 · 位置」，最多 5 行）。
  String _formatDeleteTargets(List<Item> items, SpaceProvider spaceProvider) {
    final lines = <String>[];
    for (final item in items.take(5)) {
      final space = spaceProvider.spaces.firstWhere(
        (s) => s.id == item.spaceId,
        orElse: () => Space(
          id: '', houseId: item.houseId, name: '未知位置', type: 'room',
          createdAt: DateTime.now(), updatedAt: DateTime.now(),
        ),
      );
      lines.add('· ${item.name} · ${_getSpacePath(space, spaceProvider)}');
    }
    if (items.length > 5) lines.add('· 等共 ${items.length} 件');
    return lines.join('\n');
  }

  /// 批量删除：按实际目标空间分组。混合批次拆成 2 个独立确认框（危险 → 可逆）。
  /// 两框可各自独立取消；dialog 的 ctx pop 后失效，第二框与后续 await 一律用
  /// await 前取好的页面 State.context，避免 use_build_context_synchronously fatal。
  Future<void> _showBatchDeleteDialog(
    BuildContext context,
    ItemProvider itemProvider,
    SpaceProvider spaceProvider,
  ) async {
    final pageContext = context;
    final allItems = itemProvider.allItems;
    final selectedItems = allItems.where((item) => _selectedItemIds.contains(item.id)).toList();

    if (selectedItems.isEmpty) return;

    final recycleSpace = spaceProvider.getRecycleBinSpace(selectedItems.first.houseId);
    // 回收站不存在时中止删除并提示，绝不降级为永久删除。
    if (recycleSpace == null) {
      ScaffoldMessenger.of(pageContext).showSnackBar(
        const SnackBar(content: Text('未找到回收站，已取消本次删除')),
      );
      return;
    }

    final inBinIds = selectedItems
        .where((item) => item.spaceId == recycleSpace.id)
        .map((item) => item.id)
        .toSet();
    final inBinItems = selectedItems.where((item) => inBinIds.contains(item.id)).toList();
    final normalItems = selectedItems.where((item) => !inBinIds.contains(item.id)).toList();
    final mixed = inBinItems.isNotEmpty && normalItems.isNotEmpty;

    if (mixed) {
      final dangerOk = await showActionConfirmDialog(
        context: pageContext,
        title: '彻底删除',
        message: '以下 ${inBinItems.length} 件已在回收站，将彻底删除：\n'
            '${_formatDeleteTargets(inBinItems, spaceProvider)}\n\n此操作无法撤销。',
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
        dangerOk == true ? inBinItems : const <Item>[],
        normalOk == true ? normalItems : const <Item>[],
      );
      return;
    }

    if (inBinItems.isNotEmpty) {
      final ok = await showActionConfirmDialog(
        context: pageContext,
        title: '彻底删除',
        message: '以下 ${inBinItems.length} 件将彻底删除：\n'
            '${_formatDeleteTargets(inBinItems, spaceProvider)}\n\n此操作无法撤销。',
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

  /// 混合批次删除：回收站物品彻底删除，其余移入回收站。
  /// 确认弹窗 pop 之后其 context 失效，句柄必须在 await 前取好。
  Future<void> _batchDeleteMixed(
    ItemProvider itemProvider,
    SpaceProvider spaceProvider,
    List<Item> inBinItems,
    List<Item> normalItems,
  ) async {
    final total = inBinItems.length + normalItems.length;
    if (total == 0) return;

    final messenger = ScaffoldMessenger.of(context);

    var movedOk = 0;
    var movedFail = 0;
    var deletedOk = 0;
    var deletedFail = 0;
    var done = 0;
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
        onProgress: (d, _) {
          done = d;
          progress.update(done);
        },
        shouldContinue: progress.shouldContinue,
      );
      movedOk = ok;
      movedFail = failed;
      cancelled = progress.isCancelled;
      progress.dismiss();
    }

    // 第一阶段被取消则跳过第二阶段（彻底删除），避免违背用户意图
    if (inBinItems.isNotEmpty && !cancelled) {
      final progress = showBatchProgress(context, label: '删除中', total: total);
      final (ok, failed) = await itemProvider.deleteItems(
        inBinItems,
        permanent: true,
        onProgress: (d, _) {
          progress.update(normalItems.length + d);
        },
        shouldContinue: progress.shouldContinue,
      );
      deletedOk = ok;
      deletedFail = failed;
      cancelled = cancelled || progress.isCancelled;
      progress.dismiss();
    }

    _clearSelection();
    _toggleSelectionMode();

    final msg = StringBuffer('已移入回收站 $movedOk 个，彻底删除 $deletedOk 个');
    final failCount = movedFail + deletedFail;
    if (failCount > 0) msg.write('，$failCount 个失败');
    if (cancelled) msg.write('（已取消剩余部分）');
    messenger.showSnackBar(SnackBar(content: Text(msg.toString())));
  }

  /// H3 批量物品跨家庭：多选 → 过滤回收站物品 → 选目标家庭 → 选目标空间 →
  /// 确认（N 件 → 家庭·路径）→ 带进度逐条走 /move（服务端 house_id 跟目标空间走）。
  Future<void> _batchMoveToHouse(
    BuildContext context,
    ItemProvider itemProvider,
    SpaceProvider spaceProvider,
    HouseProvider houseProvider,
  ) async {
    final pageContext = context;
    final selectedItems = itemProvider.allItems
        .where((item) => _selectedItemIds.contains(item.id))
        .toList();
    if (selectedItems.isEmpty) return;

    // 边界：回收站物品不支持跨家庭转移，过滤并提示
    final houseId = selectedItems.first.houseId;
    final recycleSpace = spaceProvider.getRecycleBinSpace(houseId);
    final movable = recycleSpace == null
        ? selectedItems
        : selectedItems.where((i) => i.spaceId != recycleSpace.id).toList();
    final skipped = selectedItems.length - movable.length;
    if (movable.isEmpty) {
      ScaffoldMessenger.of(pageContext).showSnackBar(
        const SnackBar(content: Text('选中的物品都在回收站，不支持跨家庭转移')),
      );
      return;
    }
    final otherHouses = houseProvider.houses
        .where((h) => h.id != houseId)
        .toList();
    if (otherHouses.isEmpty) {
      ScaffoldMessenger.of(pageContext).showSnackBar(
        const SnackBar(content: Text('当前只有一个家庭，无需转移')),
      );
      return;
    }

    final messenger = ScaffoldMessenger.of(pageContext);

    // 第一步：选目标家庭
    final targetHouse = await showDialog<House>(
      context: pageContext,
      builder: (dialogContext) => SimpleDialog(
        title: Text('将 ${movable.length} 件物品移到哪个家庭？'),
        children: [
          for (final h in otherHouses)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, h),
              child: Row(
                children: [
                  const Icon(Icons.home_outlined, size: 20),
                  const SizedBox(width: 8),
                  Text(h.name),
                ],
              ),
            ),
        ],
      ),
    );
    if (!mounted || targetHouse == null) return;

    // 第二步：选目标空间（先加载目标家庭空间列表，取消时恢复当前家庭列表）
    await spaceProvider.loadSpaces(targetHouse.id);
    if (!mounted) return;
    final targetSpaces = spaceProvider
        .getAllSpacesExceptSpecial(targetHouse.id);
    String? targetSpaceId;
    try {
      targetSpaceId = await showDialog<String>(
        context: pageContext,
        builder: (dialogContext) => SimpleDialog(
          title: Text('选择「${targetHouse.name}」中的位置'),
          children: [
            for (final s in targetSpaces)
              SimpleDialogOption(
                onPressed: () =>
                    Navigator.pop(dialogContext, s.id),
                child: Text(
                  spaceProvider.getSpacePath(s, includeSelf: true),
                ),
              ),
          ],
        ),
      );
    } finally {
      if (targetSpaceId == null && mounted) {
        await spaceProvider.loadSpaces(houseId);
      }
    }
    if (!mounted || targetSpaceId == null) return;

    // 第三步：确认（N 件物品 → 家庭·路径）
    final targetSpace = spaceProvider.spaces
        .firstWhere((s) => s.id == targetSpaceId, orElse: () => targetSpaces.first);
    final confirmMessage = StringBuffer(
      '${movable.length} 件物品将转移到「${targetHouse.name}」· '
      '${spaceProvider.getSpacePath(targetSpace, includeSelf: true)}',
    );
    if (skipped > 0) {
      confirmMessage.write('\n\n另有 $skipped 件在回收站，将保持不动。');
    }
    final ok = await showActionConfirmDialog(
      context: pageContext,
      title: '移到其他家庭',
      message: confirmMessage.toString(),
      confirmLabel: '确认转移',
    );
    if (!mounted || ok != true) {
      // 用户取消：把空间列表恢复回当前家庭（之前为选位置临时加载过目标家庭）
      await spaceProvider.loadSpaces(houseId);
      return;
    }

    // 第四步：带进度执行（复用 moveItems：逐条 /move，含进度与可中断）
    final progress = showBatchProgress(pageContext, label: '转移中', total: movable.length);
    final (okCount, failed) = await itemProvider.moveItems(
      movable,
      targetSpaceId,
      onProgress: (done, _) => progress.update(done),
      shouldContinue: progress.shouldContinue,
    );
    progress.dismiss();
    // 两家庭的物品列表都刷新，当前位置跳到目标家庭
    await itemProvider.loadItems(targetHouse.id);
    await spaceProvider.loadSpaces(targetHouse.id);
    await houseProvider.switchHouse(targetHouse);
    _clearSelection();
    _toggleSelectionMode();
    final msg = StringBuffer('已转移到「${targetHouse.name}」$okCount 件');
    if (failed > 0) msg.write('，$failed 件失败');
    if (progress.isCancelled) msg.write('（已取消剩余部分）');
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
      messenger.showSnackBar(
        SnackBar(content: Text(batchResultMessage(
          actionLabel: '已彻底删除', ok: ok, failed: failed,
          cancelled: progress.isCancelled,
        ))),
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
      messenger.showSnackBar(
        SnackBar(content: Text(batchResultMessage(
          actionLabel: '已移至回收站', ok: ok, failed: failed,
          cancelled: progress.isCancelled,
        ))),
      );
    }
  }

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

  Widget _buildNotificationButton(BuildContext context) {
    // G1：只订阅未读数，通知列表内部变化不再重建按钮
    final unreadCount = context.select<NotificationProvider, int>((n) => n.unreadCount);
    return GestureDetector(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (context) => const NotificationPage()),
        );
      },
      child: Container(
        decoration: BoxDecoration(
          // §1.3：L2 底替代白块，去掉手写阴影（层级靠色阶，不靠阴影）
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          shape: BoxShape.circle,
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            IconButton(
              icon: Icon(
                unreadCount > 0 ? Icons.notifications_outlined : Icons.notifications_none_outlined,
                size: 24,
              ),
              // U5：onPressed 接跳转（读屏可达），外层 GestureDetector 只保留
              // 视觉容器职责；tooltip 兼做语义标签，未读数并入语义描述。
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (context) => const NotificationPage()),
                );
              },
              tooltip: unreadCount > 0 ? '消息通知，$unreadCount 条未读' : '消息通知',
              padding: const EdgeInsets.all(12),
              constraints: const BoxConstraints(),
            ),
            if (unreadCount > 0)
              Positioned(
                right: 4,
                top: 4,
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.error,
                    shape: BoxShape.circle,
                  ),
                  constraints: const BoxConstraints(
                    minWidth: 16,
                    minHeight: 16,
                  ),
                  child: Text(
                    unreadCount > 99 ? '99+' : '$unreadCount',
                    style: AppText.labelSmall(context).copyWith(
                      color: Theme.of(context).colorScheme.onError,
                      fontWeight: FontWeight.w600,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHouseSelector(BuildContext context, HouseProvider houseProvider, dynamic currentHouse) {
    // G1 拆区：切家庭要联动刷新的四个 provider 在本区块内自取。
    return Consumer4<ItemProvider, CategoryProvider, SpaceProvider, TagProvider>(
      builder: (context, itemProvider, categoryProvider, spaceProvider, tagProvider, _) {
    return Container(
      decoration: BoxDecoration(
        // §1.3：L2 底替代白块，去掉手写阴影
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        shape: BoxShape.circle,
      ),
      child: PopupMenuButton<String>(
        icon: const Icon(Icons.home_outlined, size: 24),
        padding: const EdgeInsets.all(12),
        constraints: const BoxConstraints(),
        // v1.8.4 I 组：不再把当前家庭置顶——顺序 = 家庭管理页顺序
        //（服务端创建顺序 + 本地拖动排序），选中态只用高亮表达
        itemBuilder: (context) {
          return houseProvider.houses.map((house) {
            final selected = house.id == currentHouse.id;
          return PopupMenuItem<String>(
            value: house.id,
            child: Container(
              // 已选中家庭加深底色
              decoration: BoxDecoration(
                color: selected
                    ? Theme.of(context).colorScheme.surfaceContainerLow
                    : null,
                borderRadius: BorderRadius.circular(8),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Row(
                children: [
                  Icon(
                    Icons.home_outlined,
                    size: 18,
                    color: selected
                        ? Theme.of(context).colorScheme.primary
                        : null,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    house.name,
                    style: TextStyle(
                      fontWeight: selected ? FontWeight.w600 : null,
                    ),
                  ),
                ],
              ),
            ),
          );
          }).toList();
        },
        onSelected: (houseId) async {
          final house =
              houseProvider.houses.firstWhere((h) => h.id == houseId);
          houseProvider.switchHouse(house);
          try {
            await itemProvider.loadItems(houseId);
            if (!mounted) return;
            await categoryProvider.loadCategories();
            if (!mounted) return;
            await spaceProvider.loadSpaces(houseId);
            if (!mounted) return;
            await tagProvider.loadTags();
            if (!mounted) return;

            _setSpecialSpaceIds(spaceProvider, itemProvider, houseId);
          } catch (e) {
            // 弱网下切换家庭失败不能静默：提示并给重试
            if (!mounted) return;
            RetrySnackBar.show(
              context,
              '切换家庭失败，请稍后重试',
              onRetry: () => itemProvider.loadItems(houseId),
            );
          }
        },
      ),
        );
        },
    );
  }
}