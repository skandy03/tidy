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
import '../item/item_detail_page.dart';
import '../notification/notification_page.dart';
import '../stats/total_value_items_page.dart';
import 'expired_items_page.dart';
import 'restock_page.dart';
import '../../widgets/space_target_selector.dart';
import '../../widgets/batch_progress.dart';
import '../../widgets/remote_image.dart';
import '../../widgets/item_thumbnail.dart';
import '../../widgets/slidable_action_button.dart';
import '../../widgets/photo_preview.dart';
import '../../widgets/list_layout_toggle.dart';
import '../../widgets/error_state_view.dart';

class HomeTab extends StatefulWidget {
  const HomeTab({super.key});

  @override
  State<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<HomeTab> {
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;

  /// 连续输入时只在停顿 250ms 后过滤，避免每敲一个字符重建整列表+图片卡片。
  void _applySearchDebounced(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) context.read<ItemProvider>().setSearchQuery(value);
    });
  }
  String _sortBy = 'createdAt';
  String _displayMode = 'default'; // default, expire, price
  String? _lastHouseId;
  int _lastSpaceCount = 0;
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

  @override
  void initState() {
    super.initState();
    _loadDisplayMode();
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
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Consumer6<HouseProvider, ItemProvider, CategoryProvider, SpaceProvider, TagProvider, SettingsProvider>(
      builder: (context, houseProvider, itemProvider, categoryProvider, spaceProvider, tagProvider, settingsProvider, _) {
        final currentHouse = houseProvider.currentHouse;

        if (currentHouse == null) {
          // 不再永久转圈：说清原因 + 重试（houseProvider.init 会重建列表）
          return ErrorStateView(
            message: '未能加载家庭信息',
            detail: houseProvider.loadError ??
                '请检查服务器连接后重试，或到「我的 → 服务器设置」确认地址。',
            onRetry: () => houseProvider.init(),
          );
        }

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

        final expiredItems = itemProvider.getExpiredItems(currentHouse.id);
        final expiringItems =
            itemProvider.getExpiringItems(currentHouse.id, settingsProvider.expiringThresholdDays);

        // 过滤掉回收站和垃圾桶空间的物品
        final excludedSpaceTypes = {'recycle', 'trash'};
        final excludedSpaceIds = spaceProvider.spaces
            .where((s) => excludedSpaceTypes.contains(s.type))
            .map((s) => s.id)
            .toSet();
        final filteredExpiredItems = expiredItems.where((item) => !excludedSpaceIds.contains(item.spaceId)).toList();
        final filteredExpiringItems = expiringItems.where((item) => !excludedSpaceIds.contains(item.spaceId)).toList();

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
                    icon: const Icon(Icons.close),
                    onPressed: _toggleSelectionMode,
                  ),
                  title: Text('已选择 ${_selectedItemIds.length} 个物品'),
                  actions: [
                    IconButton(
                      icon: const Icon(Icons.select_all),
                      onPressed: () => _selectAll(itemProvider.items),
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
              : null,
          body: SafeArea(
            child: Column(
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
                                fontWeight: FontWeight.bold,
                              ),
                        ),
                        Row(
                          children: <Widget>[
                            _buildNotificationButton(context),
                            const SizedBox(width: 8),
                            _buildHouseSelector(context, houseProvider, currentHouse, itemProvider, categoryProvider, spaceProvider, tagProvider),
                          ],
                        ),
                      ],
                    ),
                  ),
                _buildStatisticsBanner(
                  context, filteredExpiredItems.length, filteredExpiringItems.length, itemProvider.items),
                _buildSearchBar(context, itemProvider),
                const SizedBox(height: 8),
                _buildCategoryFilter(context, categoryProvider, itemProvider),
                const SizedBox(height: 8),
                _buildTagFilter(context, tagProvider, itemProvider),
                _buildSortAndPropertyBar(context, itemProvider),
                Expanded(
                  child: _buildItemList(context, itemProvider, spaceProvider),
                ),
              ],
            ),
          )
        ),
        );
      },
    );
  }

  Widget _buildSortAndPropertyBar(BuildContext context, ItemProvider itemProvider) {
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
  }

  Widget _buildModeButton(BuildContext context, ItemProvider itemProvider) {
    final modeOptions = {
      'default': '默认模式',
      'expire': '过期模式',
      'price': '价格模式',
    };
    return PopupMenuButton<String>(
      icon: const Icon(Icons.view_module_outlined),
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

  Widget _buildSortButton(BuildContext context, ItemProvider itemProvider) {
    final sortOptions = {
      'createdAt': '最近添加',
      'updatedAt': '最近修改',
      'expireDate': '最近过期',
      'price': '最高价格',
    };
    return PopupMenuButton<String>(
      icon: const Icon(Icons.sort),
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

  Widget _buildStatisticsBanner(
      BuildContext context, int expiredCount, int expiringCount, List<dynamic> items) {
    if (_displayMode == 'default') {
      return const SizedBox(height: 16);
    }

    if (_displayMode == 'expire') {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Expanded(
              child: _buildStatCard(
                context,
                '已经过期',
                '$expiredCount件',
                const LinearGradient(
                  colors: [Color(0xFFFF6B6B), Color(0xFFFF8E53)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                Colors.white,
                () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const ExpiredItemsPage(isExpiring: false),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildStatCard(
                context,
                '即将过期',
                '$expiringCount件',
                const LinearGradient(
                  colors: [Color(0xFFFFB347), Color(0xFFFF8C00)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                Colors.white,
                () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const ExpiredItemsPage(isExpiring: true),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      );
    }

    // price mode
    final totalPrice = items.fold(0.0, (sum, item) => sum + (item.price ?? 0) * item.quantity);
    return FutureBuilder<double>(
      future: _calculateTotalDailyCost(items),
      builder: (context, snapshot) {
        final dailyCost = snapshot.data ?? 0.0;
        final value1 = '¥${totalPrice >= 10000 ? totalPrice.toInt() : totalPrice.toStringAsFixed(2)}';
        final value2 = dailyCost > 0 ? '¥${dailyCost.toStringAsFixed(2)}' : '¥--';
        final screenWidth = MediaQuery.of(context).size.width;
        final cardWidth = (screenWidth - 32 - 12) / 2 - 32; // padding 16*2 + gap 12 + card padding 16*2
        final fontSize = _calculateUniformFontSize([value1, value2], cardWidth);
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: _buildStatCard(
                  context,
                  '物品总价',
                  value1,
                  const LinearGradient(
                    colors: [Color(0xFF2196F3), Color(0xFF64B5F6)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  Colors.white,
                  () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const TotalValueItemsPage(),
                      ),
                    );
                  },
                  fontSize: fontSize,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildStatCard(
                  context,
                  '日均成本',
                  value2,
                  const LinearGradient(
                    colors: [Color(0xFF4CAF50), Color(0xFF81C784)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  Colors.white,
                  () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const TotalValueItemsPage(),
                      ),
                    );
                  },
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

  double _calculateUniformFontSize(List<String> values, double maxWidth, {double baseFontSize = 32}) {
    final maxTextWidth = values.map((value) {
      final textPainter = TextPainter(
        text: TextSpan(
          text: value,
          style: TextStyle(fontSize: baseFontSize, fontWeight: FontWeight.bold),
        ),
        textDirection: TextDirection.ltr,
      );
      textPainter.layout();
      return textPainter.width;
    }).reduce(math.max);

    if (maxTextWidth <= maxWidth) return baseFontSize;
    return baseFontSize * (maxWidth / maxTextWidth);
  }

  Widget _buildStatCard(BuildContext context, String title, String value,
      LinearGradient gradient, Color textColor, VoidCallback onTap, {double? fontSize}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        decoration: BoxDecoration(
          gradient: gradient,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black12,
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                color: textColor,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: TextStyle(
                  color: textColor,
                  fontSize: fontSize ?? 32,
                  fontWeight: FontWeight.bold,
                ),
                maxLines: 1,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchBar(BuildContext context, ItemProvider itemProvider) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        // 语义色容器底，替代硬编码白色（深色模式此前是一块刺眼白条）
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainer,
          borderRadius: BorderRadius.circular(28),
        ),
        child: TextField(
          controller: _searchController,
          decoration: InputDecoration(
            hintText: '搜索名称、分类、位置、标签、备注、品牌等...',
            hintStyle: TextStyle(
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.6)),
            prefixIcon: Padding(
              padding: const EdgeInsets.only(left: 16, right: 8),
              child: Icon(Icons.search, color: colorScheme.onSurfaceVariant),
            ),
            suffixIcon: _searchController.text.isNotEmpty
                ? IconButton(
                    icon: Icon(Icons.clear,
                        color: colorScheme.onSurfaceVariant),
                    onPressed: () {
                      _searchDebounce?.cancel();
                      _searchController.clear();
                      itemProvider.setSearchQuery('');
                    },
                  )
                : null,
            border: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
          ),
          onChanged: _applySearchDebounced,
        ),
      ),
    );
  }

  Widget _buildCategoryFilter(BuildContext context,
      CategoryProvider categoryProvider, ItemProvider itemProvider) {
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: _buildCategoryChip(
              '全部',
              itemProvider.selectedCategory == null,
              () => itemProvider.setSelectedCategory(null),
              context,
            ),
          ),
          ...categoryProvider.categories.map((category) {
            return Padding(
              padding: const EdgeInsets.only(right: 10),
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
  }

  Widget _buildCategoryChip(
      String label, bool selected, VoidCallback onTap, BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        decoration: BoxDecoration(
          // 未选中走 surfaceContainer，不再硬编码白底（深色模式白块）
          color: selected ? colorScheme.primary : colorScheme.surfaceContainer,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? colorScheme.onPrimary : colorScheme.onSurfaceVariant,
            fontWeight: selected ? FontWeight.bold : FontWeight.normal,
            fontSize: 14,
          ),
        ),
      ),
    );
  }

  Widget _buildTagFilter(BuildContext context, TagProvider tagProvider,
      ItemProvider itemProvider) {
    if (tagProvider.tags.isEmpty) {
      return const SizedBox.shrink();
    }

    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: _buildCategoryChip(
              '全部',
              itemProvider.selectedTag == null,
              () => itemProvider.setSelectedTag(null),
              context,
            ),
          ),
          ...tagProvider.tags.map((tag) {
            return Padding(
              padding: const EdgeInsets.only(right: 10),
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
  }

  Widget _buildItemList(BuildContext context, ItemProvider itemProvider, SpaceProvider spaceProvider) {
    final items = itemProvider.items;
    if (items.isEmpty) return _buildEmptyState();

    if (context.watch<SettingsProvider>().isGridView) {
      return GridView.builder(
        padding: const EdgeInsets.only(left: 16, right: 16, bottom: 16, top: 4),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          childAspectRatio: 0.68,
        ),
        itemCount: items.length,
        itemBuilder: (context, index) =>
            _buildGridItemCard(context, items[index], itemProvider, spaceProvider),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.only(left: 16, right: 16, bottom: 16, top: 4),
      itemCount: items.length,
      itemBuilder: (context, index) =>
          _buildItemCard(context, items[index], itemProvider, spaceProvider),
    );
  }

  Widget _buildEmptyState() {
    // 用 Center 包裹：外层 Column 是 crossAxisAlignment.start，Container 无宽度
    // 会收缩到内容宽并贴左；Center 让空状态在剩余区域内水平、垂直都居中
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 48),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.inventory_2_outlined, size: 64, color: Colors.grey[400]),
            const SizedBox(height: 16),
            Text(
              '暂无物品',
              style: TextStyle(color: Colors.grey[600], fontSize: 16),
            ),
            const SizedBox(height: 8),
            Text(
              '点击录入"+"添加物品\n支持滑动和长按操作',
              style: TextStyle(color: Colors.grey[400], fontSize: 14),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGridItemCard(BuildContext context, dynamic item,
      ItemProvider itemProvider, SpaceProvider spaceProvider) {
    final space = spaceProvider.spaces.firstWhere(
      (s) => s.id == item.spaceId,
      orElse: () => Space(
        id: '', houseId: item.houseId, name: '未知位置', type: 'room',
        createdAt: DateTime.now(), updatedAt: DateTime.now(),
      ),
    );
    final spacePath = _getSpacePath(space, spaceProvider);
    final isExpired = item.expireDate != null && item.expireDate!.isBefore(DateTime.now());
    final isSelected = _selectedItemIds.contains(item.id);
    final itemDisplayMode = _getItemDisplayMode(item);

    if (itemDisplayMode == 'price') {
      final totalPrice = (item.price ?? 0) * item.quantity;
      return FutureBuilder<Map<String, dynamic>>(
        future: _getPriceItemCardData(item, context.read<AttributeProvider>(), itemProvider),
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
          return _buildGridItemCardBody(
            context, item, spacePath, isSelected, lines, priceText, isExpired,
            itemProvider, spaceProvider,
          );
        },
      );
    }

    return _buildGridItemCardBody(
      context, item, spacePath, isSelected, <String>[], null, isExpired,
      itemProvider, spaceProvider,
    );
  }

  Widget _buildGridItemCardBody(
    BuildContext context,
    dynamic item,
    String spacePath,
    bool isSelected,
    List<String> subtitleLines,
    String? priceText,
    bool isExpired,
    ItemProvider itemProvider,
    SpaceProvider spaceProvider,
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
              if (mounted) {
                final houseProvider = context.read<HouseProvider>();
                final currentHouse = houseProvider.currentHouse;
                if (currentHouse != null) {
                  await context.read<ItemProvider>().loadItems(currentHouse.id);
                }
              }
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
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$spacePath  ×${item.quantity}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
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
                      style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                    ),
                  ),
                  if (priceText != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      priceText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.primary,
                      ),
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
                    color: isSelected ? Colors.white : Colors.grey,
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
      startActionPane:
          _buildLeftSlideActions(context, item, itemProvider, spaceProvider, isExpired),
      endActionPane:
          _buildRightSlideActions(context, item, itemProvider, spaceProvider, isExpired),
      child: card,
    );
  }

  String _getItemDisplayMode(dynamic item) {
    if (_displayMode != 'default') return _displayMode;
    if (item.expireDate != null) return 'expire';
    if (item.price != null && item.price! > 0) return 'price';
    return 'expire';
  }

  Widget _buildItemCard(
      BuildContext context, dynamic item, ItemProvider itemProvider, SpaceProvider spaceProvider) {
    final space = spaceProvider.spaces.firstWhere(
      (s) => s.id == item.spaceId,
      orElse: () => Space(id: '', houseId: item.houseId, name: '未知位置', type: 'room', createdAt: DateTime.now(), updatedAt: DateTime.now()),
    );
    final spacePath = _getSpacePath(space, spaceProvider);
    final isExpired = item.expireDate != null && item.expireDate!.isBefore(DateTime.now());
    final isSelected = _selectedItemIds.contains(item.id);
    final itemDisplayMode = _getItemDisplayMode(item);

    if (_isSelectionMode) {
      return Card(
        margin: const EdgeInsets.only(bottom: 12),
        color: isSelected ? Theme.of(context).colorScheme.primaryContainer : null,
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
                  spacePath,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '×${item.quantity}',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.secondary,
                  fontWeight: FontWeight.w500,
                  fontSize: 12,
                ),
              ),
            ],
          ),
          trailing: _buildPropertyValue(context, item),
          onTap: () => _toggleItemSelection(item.id),
        ),
      );
    }

    if (itemDisplayMode == 'price') {
      return _buildPriceItemCard(context, item, itemProvider, spaceProvider, isExpired);
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Slidable(
        startActionPane: _buildLeftSlideActions(context, item, itemProvider, spaceProvider, isExpired),
        endActionPane: _buildRightSlideActions(context, item, itemProvider, spaceProvider, isExpired),
        child: ListTile(
          leading: _buildItemImage(context, item),
          title: Text(item.name),
          subtitle: Row(
            children: [
              Flexible(
                child: Text(
                  spacePath,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '×${item.quantity}',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.secondary,
                  fontWeight: FontWeight.w500,
                  fontSize: 12,
                ),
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
              final houseProvider = context.read<HouseProvider>();
              final currentHouse = houseProvider.currentHouse;
              if (currentHouse != null) {
                await context.read<ItemProvider>().loadItems(currentHouse.id);
              }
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

  Widget _buildPriceItemCard(BuildContext context, dynamic item, ItemProvider itemProvider,
      SpaceProvider spaceProvider, bool isExpired) {
    final totalPrice = (item.price ?? 0) * item.quantity;
    final attributeProvider = context.read<AttributeProvider>();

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
          subtitleLines.add('¥${item.price?.toStringAsFixed(2) ?? "0.00"} × ${item.quantity}件');
        }

        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: Slidable(
            startActionPane: _buildLeftSlideActions(context, item, itemProvider, spaceProvider, isExpired),
            endActionPane: _buildRightSlideActions(context, item, itemProvider, spaceProvider, isExpired),
            child: InkWell(
              onTap: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => ItemDetailPage(item: item),
                  ),
                );
                if (mounted) {
                  final houseProvider = context.read<HouseProvider>();
                  final currentHouse = houseProvider.currentHouse;
                  if (currentHouse != null) {
                    await context.read<ItemProvider>().loadItems(currentHouse.id);
                  }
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
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 4),
                          ...subtitleLines.map((line) => Text(
                            line,
                            style: TextStyle(color: Colors.grey[600], fontSize: 13),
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
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: Theme.of(context).colorScheme.primary,
                          ),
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

  Future<Map<String, dynamic>> _getPriceItemCardData(dynamic item,
      AttributeProvider attributeProvider, ItemProvider itemProvider) async {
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
          final purchaseDay = DateTime(purchaseDate.year, purchaseDate.month, purchaseDate.day);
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

  ActionPane? _buildLeftSlideActions(BuildContext context, dynamic item, ItemProvider itemProvider, 
      SpaceProvider spaceProvider, bool isExpired) {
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
                await _moveToRecycleBin(ctx, item, itemProvider, spaceProvider);
              });
            } else {
              await _decrementQuantityWithoutPop(item, itemProvider);
            }
          },
          backgroundColor: Colors.orange,
          foregroundColor: Colors.white,
          label: '-1',
          borderRadius: BorderRadius.circular(12),
        ),
        SlidableActionButton(
          onPressed: (context) async {
            await _incrementQuantityWithoutPop(item, itemProvider);
          },
          backgroundColor: Colors.green,
          foregroundColor: Colors.white,
          label: '+1',
          borderRadius: BorderRadius.circular(12),
        ),
      ],
    );
  }

  ActionPane _buildRightSlideActions(BuildContext context, dynamic item, ItemProvider itemProvider, 
      SpaceProvider spaceProvider, bool isExpired) {
    if (isExpired) {
      return ActionPane(
        motion: const ScrollMotion(),
        extentRatio: 0.55,
        children: [
          SlidableActionButton(
            onPressed: (context) => _navigateToRestockPage(context, item),
            backgroundColor: Colors.green,
            foregroundColor: Colors.white,
            icon: Icons.refresh,
            label: '补货',
            borderRadius: BorderRadius.circular(12),
          ),
          SlidableActionButton(
            onPressed: (context) => _showConfirmDialog(context, '扔掉物品', 
                '确定将物品移至垃圾桶吗？', () async {
              await _moveToTrashOrDelete(context, item, itemProvider, spaceProvider, true);
            }),
            backgroundColor: Colors.red,
            foregroundColor: Colors.white,
            icon: Icons.delete,
            label: '扔掉',
            borderRadius: BorderRadius.circular(12),
          ),
        ],
      );
    }

    // 价格模式下右侧滑动改为使用+1
    if (_displayMode == 'price') {
      return ActionPane(
        motion: const ScrollMotion(),
        children: [
          SlidableActionButton(
            onPressed: (ctx) async {
              await _handleIncrementUsage(ctx, item);
            },
            backgroundColor: Colors.blue,
            foregroundColor: Colors.white,
            // icon: Icons.add,
            label: '使用+1',
            borderRadius: BorderRadius.circular(12),
          ),
        ],
      );
    }

    return ActionPane(
      motion: const ScrollMotion(),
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
          backgroundColor: Colors.purple,
          foregroundColor: Colors.white,
          icon: Icons.copy,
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
          backgroundColor: Colors.blue,
          foregroundColor: Colors.white,
          icon: Icons.cut,
          label: '拆分',
          borderRadius: BorderRadius.circular(12),
        ),
      ],
    );
  }

  Future<void> _handleIncrementUsage(BuildContext context, dynamic item) async {
    final attributeProvider = context.read<AttributeProvider>();
    final itemProvider = context.read<ItemProvider>();

    if (attributeProvider.attributes.isEmpty) {
      await attributeProvider.loadAttributes();
    }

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
    bool hasUsageCount = false;
    if (usageCountAttr.id.isNotEmpty && item.categoryId != null) {
      final boundAttrs =
          await attributeProvider.getAttributesForCategory(item.categoryId!);
      hasUsageCount = boundAttrs.any((a) => a.id == usageCountAttr.id);
    }

    if (!hasUsageCount) {
      if (!context.mounted) return;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('提示'),
          content: const Text('该物品没有"使用次数"属性，无法记录使用次数。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('确定'),
            ),
          ],
        ),
      );
      return;
    }

    final currentValueStr = attrs[usageCountAttr.id];
    final currentValue = int.tryParse(currentValueStr ?? '') ?? 0;
    final newValue = currentValue + 1;

    await itemProvider.setItemAttributeValue(item.id, usageCountAttr.id, newValue.toString());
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

  void _navigateToRestockPage(BuildContext context, dynamic item) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => RestockPage(item: item),
      ),
    );
  }

  Future<void> _decrementQuantityWithoutPop(dynamic item, ItemProvider itemProvider) async {
    await itemProvider.decrementQuantity(item);
  }

  Future<void> _incrementQuantityWithoutPop(dynamic item, ItemProvider itemProvider) async {
    await itemProvider.incrementQuantity(item);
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

  Widget _buildItemImage(BuildContext context, dynamic item) {
    final hasImage = item.imagePath != null && item.imagePath!.isNotEmpty;
    return ItemThumbnail(
      imagePath: item.imagePath,
      category: item.category,
      onTap: hasImage ? () => showPhotoPreview(context, item.imagePath!) : null,
    );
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

  Widget _buildPropertyValue(BuildContext context, dynamic item) {
    if (item.expireDate == null) {
      return const SizedBox();
    }
    final isWarrantyDate = _isWarrantyExpireDate(item);
    final text = _getExpireText(item.expireDate, isWarrantyDate);
    final color = _getExpireColor(item.expireDate);
    return Text(
      text,
      style: TextStyle(
        color: color,
        fontSize: 14,
        fontWeight: FontWeight.w500,
      ),
    );
  }

  bool _isWarrantyExpireDate(dynamic item) {
    return item.customAttributes == 'warranty';
  }

  String _getExpireText(DateTime? expireDate, bool isWarrantyDate) {
    if (expireDate == null) return '';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final expireDay = DateTime(expireDate.year, expireDate.month, expireDate.day);
    final diff = expireDay.difference(today).inDays;

    final suffix = isWarrantyDate ? '过保' : '过期';
    if (diff < 0) {
      return '已$suffix${-diff}天';
    } else if (diff == 0) {
      return '今日$suffix';
    } else if (diff <= 7) {
      return '${diff}天后$suffix';
    } else {
      return '${diff}天后$suffix';
    }
  }

  Color _getExpireColor(DateTime? expireDate) {
    if (expireDate == null) return Colors.grey;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final expireDay = DateTime(expireDate.year, expireDate.month, expireDate.day);
    final diff = expireDay.difference(today).inDays;

    if (diff < 0) {
      return Colors.red;
    } else if (diff == 0) {
      return Colors.red;
    } else if (diff <= 7) {
      return Colors.orange;
    } else if (diff <= 30) {
      return Colors.amber;
    } else {
      return Colors.green;
    }
  }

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

  void _showBatchDeleteDialog(BuildContext context, ItemProvider itemProvider, SpaceProvider spaceProvider) {
    final allItems = itemProvider.allItems;
    final selectedItems = allItems.where((item) => _selectedItemIds.contains(item.id)).toList();

    if (selectedItems.isEmpty) return;

    final recycleSpace = spaceProvider.getRecycleBinSpace(selectedItems.first.houseId);
    // ⚠️ 数据安全：此前这里用 any() 判断「批里有 1 件回收站物品」就把整批
    // 升级为永久删除，其余正常物品会被连累且确认文案不列明。
    // 现在分组处理：已在回收站的 → 彻底删除；其余 → 只移入回收站。
    final inBinIds = recycleSpace == null
        ? <String>{}
        : selectedItems.where((item) => item.spaceId == recycleSpace.id).map((item) => item.id).toSet();
    final inBinItems = selectedItems.where((item) => inBinIds.contains(item.id)).toList();
    final normalItems = selectedItems.where((item) => !inBinIds.contains(item.id)).toList();

    final mixed = inBinItems.isNotEmpty && normalItems.isNotEmpty;

    String title;
    String message;

    if (mixed) {
      title = '删除物品';
      message = '选中的 ${selectedItems.length} 个物品中：\n\n'
          '· ${inBinItems.length} 个已在回收站，将彻底删除（无法撤销）\n'
          '· ${normalItems.length} 个将移入回收站';
    } else if (inBinItems.isNotEmpty) {
      title = '彻底删除';
      message = '确定要彻底删除选中的 ${selectedItems.length} 个物品吗？此操作无法撤销。';
    } else {
      title = '删除物品';
      message = '确定将选中的 ${selectedItems.length} 个物品移至回收站吗？';
    }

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
              if (mixed) {
                await _batchDeleteMixed(itemProvider, spaceProvider, inBinItems, normalItems);
              } else {
                await _batchDeleteItems(itemProvider, spaceProvider, inBinItems.isNotEmpty);
              }
            },
            style: FilledButton.styleFrom(
              backgroundColor:
                  (inBinItems.isNotEmpty) ? Theme.of(context).colorScheme.error : null,
            ),
            child: Text(mixed
                ? '删除'
                : (inBinItems.isNotEmpty ? '彻底删除' : '移至回收站')),
          ),
        ],
      ),
    );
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

    if (normalItems.isNotEmpty) {
      final recycleSpace = spaceProvider.getRecycleBinSpace(normalItems.first.houseId);
      if (recycleSpace == null) {
        messenger.showSnackBar(
          const SnackBar(content: Text('未找到回收站，已取消本次删除')),
        );
        return;
      }
      final progress = showBatchProgress(messenger, label: '删除中', total: total);
      final (ok, failed) = await itemProvider.moveItems(
        normalItems,
        recycleSpace.id,
        onProgress: (d, _) {
          done = d;
          progress.value = done;
        },
      );
      movedOk = ok;
      movedFail = failed;
      hideBatchProgress(messenger, progress);
    }

    if (inBinItems.isNotEmpty) {
      final progress = showBatchProgress(messenger, label: '删除中', total: total);
      final (ok, failed) = await itemProvider.deleteItems(
        inBinItems,
        permanent: true,
        onProgress: (d, _) {
          progress.value = normalItems.length + d;
        },
      );
      deletedOk = ok;
      deletedFail = failed;
      hideBatchProgress(messenger, progress);
    }

    _clearSelection();
    _toggleSelectionMode();

    final msg = StringBuffer('已移入回收站 $movedOk 个，彻底删除 $deletedOk 个');
    final failCount = movedFail + deletedFail;
    if (failCount > 0) msg.write('，$failCount 个失败');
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
      final progress = showBatchProgress(messenger, label: '删除中', total: selectedItems.length);
      final (ok, failed) = await itemProvider.deleteItems(
        selectedItems,
        permanent: true,
        onProgress: (done, _) => progress.value = done,
      );
      hideBatchProgress(messenger, progress);
      _clearSelection();
      _toggleSelectionMode();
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

      final progress = showBatchProgress(messenger, label: '移至回收站', total: selectedItems.length);
      final (ok, failed) = await itemProvider.moveItems(
        selectedItems,
        recycleSpace.id,
        onProgress: (done, _) => progress.value = done,
      );
      hideBatchProgress(messenger, progress);
      _clearSelection();
      _toggleSelectionMode();
      messenger.showSnackBar(
        SnackBar(content: Text(failed == 0
            ? '已移至回收站 ${selectedItems.length} 个物品'
            : '已移至回收站 $ok 个，$failed 个失败')),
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
    final notificationProvider = context.watch<NotificationProvider>();
    final unreadCount = notificationProvider.unreadCount;
    return GestureDetector(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (context) => const NotificationPage()),
        );
      },
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: Colors.grey.withOpacity(0.1),
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            IconButton(
              icon: Icon(
                unreadCount > 0 ? Icons.notifications : Icons.notifications_none,
                size: 24,
              ),
              onPressed: null,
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
                    color: Colors.red,
                    shape: BoxShape.circle,
                  ),
                  constraints: const BoxConstraints(
                    minWidth: 16,
                    minHeight: 16,
                  ),
                  child: Text(
                    unreadCount > 99 ? '99+' : '$unreadCount',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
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

  Widget _buildHouseSelector(BuildContext context, HouseProvider houseProvider, dynamic currentHouse,
      ItemProvider itemProvider, CategoryProvider categoryProvider, 
      SpaceProvider spaceProvider, TagProvider tagProvider) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Colors.grey.withOpacity(0.1),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: PopupMenuButton<String>(
        icon: const Icon(Icons.home, size: 24),
        padding: const EdgeInsets.all(12),
        constraints: const BoxConstraints(),
        // 当前选中的家庭排在最上面（其余保持原有顺序）
        itemBuilder: (context) {
          final houses = [...houseProvider.houses]..sort((a, b) =>
              (a.id == currentHouse.id ? 0 : 1)
                  .compareTo(b.id == currentHouse.id ? 0 : 1));
          return houses.map((house) {
            final selected = house.id == currentHouse.id;
          return PopupMenuItem<String>(
            value: house.id,
            child: Container(
              // 已选中家庭加深底色
              decoration: BoxDecoration(
                color: selected
                    ? Theme.of(context).colorScheme.primary.withOpacity(0.10)
                    : null,
                borderRadius: BorderRadius.circular(8),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Row(
                children: [
                  Icon(
                    Icons.home,
                    size: 18,
                    color: selected
                        ? Theme.of(context).colorScheme.primary
                        : null,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    house.name,
                    style: TextStyle(
                      fontWeight: selected ? FontWeight.bold : null,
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
              '切换家庭失败：$e',
              onRetry: () => itemProvider.loadItems(houseId),
            );
          }
        },
      ),
    );
  }
}