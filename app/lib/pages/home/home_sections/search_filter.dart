// v1.9.12 P1-b：搜索过滤
// part of pages/home/home_tab.dart（同一 library）；方法体逐行原样搬移，逻辑零变化。
part of '../home_tab.dart';

mixin HomeSearchFilter on State<HomeTab> {
  // ==== 宿主 State 私有字段（同库字段满足抽象声明）====
  TextEditingController get _searchController;
  Timer? get _searchDebounce;
  set _searchDebounce(Timer? v);
  FocusNode get _searchFocus;
  List<String> get _searchHistory;
  set _searchHistory(List<String> v);
  /// v1.15.0 A6（G16）：搜索历史按家庭隔离——键名带 houseId，经 NamespacedPrefs
  /// 落到 `house:` 作用域（`home_search_history_` 已在 houseKeyPrefixes 注册），
  /// 换家庭不再串历史。旧账号级键 `home_search_history` 无法归属到某个家庭，不迁移。
  String get _searchHistoryKey {
    final houseId = context.read<HouseProvider>().currentHouse?.id ?? '';
    return '${_HomeTabState._kSearchHistoryPref}_$houseId';
  }

  /// 已加载历史所属的家庭键：家庭切换后据此重读，避免界面残留上一家的历史。
  String? _searchHistoryScope;

  Future<void> _loadSearchHistory() async {
    final key = _searchHistoryKey;
    _searchHistoryScope = key;
    final prefs = await NamespacedPrefs.getInstance();
    if (!mounted) return;
    setState(() {
      _searchHistory = prefs.getStringList(key) ?? [];
    });
  }

  /// v1.15.0 A6：家庭变化后按新键重读历史（由 home_tab 的 post-frame 回调触发）。
  void _syncSearchHistoryScope() {
    final key = _searchHistoryKey;
    if (key == _searchHistoryScope) return;
    _loadSearchHistory();
  }

  Future<void> _addSearchHistory(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    _searchHistory
      ..remove(q)
      ..insert(0, q);
    while (_searchHistory.length > _HomeTabState._kSearchHistoryMax) {
      _searchHistory.removeLast();
    }
    if (!mounted) return;
    setState(() {});
    final key = _searchHistoryKey;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setStringList(key, _searchHistory);
  }

  Future<void> _clearSearchHistory() async {
    final key = _searchHistoryKey;
    setState(() => _searchHistory = []);
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.remove(key);
  }

  void _applyHistoryQuery(String q) {
    _searchDebounce?.cancel();
    _searchController.text = q;
    _addSearchHistory(q);
    if (!mounted) return;
    context.read<ItemProvider>().setSearchQuery(q);
    _searchFocus.unfocus();
  }

  void _applySearchDebounced(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      context.read<ItemProvider>().setSearchQuery(value);
      // v1.15.0 A6（G16）：防抖落定不再记历史——边打字边入库会把半截词也存进去。
      // 写入时机改为「提交 / 点历史项 / 失焦」三态（见 _submitSearch / _applyHistoryQuery /
      // _onSearchFocusLost）。
    });
  }

  /// v1.15.0 A6：键盘搜索键（提交）才记一条历史。
  void _submitSearch(String value) {
    _searchDebounce?.cancel();
    if (!mounted) return;
    context.read<ItemProvider>().setSearchQuery(value.trim());
    _addSearchHistory(value);
  }

  /// v1.15.0 A6：失焦（收起键盘 / 点空白）时把当前输入词记一条历史（空词不计）。
  void _onSearchFocusLost() {
    if (_searchFocus.hasFocus) return;
    final q = _searchController.text.trim();
    if (q.isEmpty) return;
    _addSearchHistory(q);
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
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: Container(
            // v1.13.2 批次 2：48dp 命中档（§4.4 / §10.3 #4）；显式固定框高
            // 避免 M3 prefixIcon 默认 minHeight 48 把图标区撑高、hint 视觉偏上。
            height: 48,
            // §4.4：搜索框底色按亮度取 L1 层级（浅色页面底是 surfaceContainerLow，
            // 同色会隐形；深色页面底是 surface，需用 surfaceContainerLow 提亮）
            // v1.16 V1-2：默认无描边，靠色阶与页面底区分（浅色 surface /
            // 深色 surfaceContainerLow，与页面底恒差一阶，不会隐形）；
            // 聚焦才出 1.5dp primary，底色不变（禁止变白）。
            decoration: BoxDecoration(
              color: Theme.of(context).brightness == Brightness.light
                  ? colorScheme.surface
                  : colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(AppRadius.pill),
              border: _searchFocus.hasFocus
                  ? Border.all(color: colorScheme.primary, width: 1.5)
                  : null,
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
              padding: const EdgeInsets.only(
                  left: AppSpacing.lg, right: AppSpacing.sm,
                  top: AppSpacing.md, bottom: AppSpacing.md),
              child: Icon(Icons.search_outlined,
                  size: AppIconSize.md, color: colorScheme.onSurfaceVariant),
            ),
            suffixIcon: _searchController.text.isNotEmpty
                ? OverflowBox(
                    // v1.13.5 方案 B：OverflowBox 扩 48×48 命中区，
                    // 保 24dp 视觉高度（redesign-vision.md:239 闭环），
                    // 不参与父布局高度计算，仅扩触控目标。
                    maxWidth: 48,
                    maxHeight: 48,
                    alignment: Alignment.center,
                    child: IconButton(
                      tooltip: '清除搜索',
                      constraints: const BoxConstraints(
                          minWidth: 24, minHeight: 24),
                      padding: EdgeInsets.zero,
                      icon: Icon(Icons.clear_outlined,
                          size: AppIconSize.md,
                          color: colorScheme.onSurfaceVariant),
                      onPressed: () {
                        _searchDebounce?.cancel();
                        _searchController.clear();
                        itemProvider.setSearchQuery('');
                      },
                    ),
                  )
                : null,
            border: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(vertical: AppSpacing.md, horizontal: AppSpacing.sm),
            // v1.13.2：图标区不再吃 M3 默认 minWidth/minHeight 48，
            // 与文字区同高（48 - 上下各 12 = 24 图标行）才垂直居中。
            prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
            isDense: true,
          ),
          onChanged: _applySearchDebounced,
          onSubmitted: _submitSearch,
        ),
      ),
        ),
        if (showHistory) _buildSearchHistory(context),
      ],
        );
        },
      );
  }

  Widget _buildSearchHistory(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(left: AppSpacing.lg, right: AppSpacing.lg, top: AppSpacing.sm),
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
                      const EdgeInsets.symmetric(horizontal: 6, vertical: AppSpacing.xs),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.delete_outline_outlined,
                          size: AppIconSize.badge, color: colorScheme.onSurfaceVariant),
                      const SizedBox(width: AppSpacing.xs),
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
                        const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 6),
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

  // v1.15.0 V4（R25②）：分类/标签筛选区收纳折叠——默认收起，省出约两行高度。
  bool _filterPanelExpanded = false;

  /// 折叠头 + 已选条件行 + 展开后的分类/标签筛选行。
  Widget _buildFilterPanel(BuildContext context) {
    return Consumer3<CategoryProvider, TagProvider, ItemProvider>(
      builder: (context, categoryProvider, tagProvider, itemProvider, _) {
        final selectedCategory = itemProvider.selectedCategory;
        final selectedTag = itemProvider.selectedTag;
        final activeCount = (selectedCategory == null ? 0 : 1) +
            (selectedTag == null ? 0 : 1);
        final cs = Theme.of(context).colorScheme;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (activeCount > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.xs),
                child: Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (selectedCategory != null)
                      _activeFilterChip(
                        context,
                        '分类：$selectedCategory',
                        () => itemProvider.setSelectedCategory(null),
                      ),
                    if (selectedTag != null)
                      _activeFilterChip(
                        context,
                        '标签：$selectedTag',
                        () => itemProvider.setSelectedTag(null),
                      ),
                    InkWell(
                      onTap: () => _clearAllFilters(itemProvider),
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.xs, vertical: AppSpacing.xs),
                        child: Text(
                          '清除全部',
                          style: AppText.bodySmall(context)
                              .copyWith(color: cs.primary),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadius.sm),
                onTap: () =>
                    setState(() => _filterPanelExpanded = !_filterPanelExpanded),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                  child: Row(
                    children: [
                      Icon(Icons.filter_list_outlined,
                          size: AppIconSize.sm, color: cs.onSurfaceVariant),
                      const SizedBox(width: AppSpacing.xs),
                      Text(
                        activeCount > 0 ? '筛选 · 已选 $activeCount 项' : '筛选',
                        style: AppText.bodySmall(context)
                            .copyWith(color: cs.onSurfaceVariant),
                      ),
                      const Spacer(),
                      Text(
                        _filterPanelExpanded ? '收起' : '展开',
                        style: AppText.bodySmall(context)
                            .copyWith(color: cs.onSurfaceVariant),
                      ),
                      Icon(
                        _filterPanelExpanded
                            ? Icons.expand_less
                            : Icons.expand_more,
                        size: AppIconSize.sm,
                        color: cs.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_filterPanelExpanded) ...[
              _buildCategoryFilter(context),
              if (tagProvider.tags.isNotEmpty) _buildTagFilter(context),
            ],
          ],
        );
      },
    );
  }

  // v1.16 V1-4 第 1 步（§2.2）：筛选抽屉——只加函数暂不接入口，第 2 步
  // 工具条合并创建过滤按钮时接线（playbook 第 1 步验收顺延到第 2 步兑现）。
  // ignore: unused_element
  Future<void> _showFilterSheet(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      // shape 不写：走 bottomSheetTheme 顶圆角 16；drag handle 走 M3 默认。
      builder: (sheetContext) => Padding(
        // 水平 0 防双重缩进：分类/标签横滑行自带 lg padding（§2.2 点检修订）。
        padding: const EdgeInsets.fromLTRB(0, AppSpacing.md, 0, AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Consumer<ItemProvider>(
              builder: (sheetTitleContext, itemProvider, _) {
                final activeCount =
                    (itemProvider.selectedCategory == null ? 0 : 1) +
                        (itemProvider.selectedTag == null ? 0 : 1);
                final cs = Theme.of(sheetTitleContext).colorScheme;
                return Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                  child: Row(
                    children: [
                      Text(
                        activeCount > 0 ? '筛选 · 已选 $activeCount 项' : '筛选',
                        style: AppText.titleMedium(sheetTitleContext),
                      ),
                      const Spacer(),
                      InkWell(
                        onTap: () => _clearAllFilters(itemProvider),
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.xs,
                              vertical: AppSpacing.xs),
                          child: Text(
                            '清除全部（含搜索词）',
                            style: AppText.bodySmall(sheetTitleContext)
                                .copyWith(color: cs.primary),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: AppSpacing.sm),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              child: Text(
                '分类',
                style: AppText.bodySmall(context).copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ),
            _buildCategoryFilter(sheetContext),
            Consumer<TagProvider>(
              builder: (sheetTagContext, tagProvider, _) {
                if (tagProvider.tags.isEmpty) {
                  return const SizedBox.shrink();
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: AppSpacing.sm),
                    Padding(
                      padding:
                          const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                      child: Text(
                        '标签',
                        style: AppText.bodySmall(sheetTagContext).copyWith(
                            color: Theme.of(sheetTagContext)
                                .colorScheme
                                .onSurfaceVariant),
                      ),
                    ),
                    _buildTagFilter(sheetContext),
                  ],
                );
              },
            ),
            const SizedBox(height: AppSpacing.md),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              child: SizedBox(
                width: double.infinity,
                child: Consumer<ItemProvider>(
                  builder:
                      (sheetButtonContext, itemProvider, _) => FilledButton(
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    child: Text('查看 ${itemProvider.items.length} 件结果'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// v1.15.0 V4：已选条件 Chip——点整颗即移除该条件。
  Widget _activeFilterChip(
      BuildContext context, String label, VoidCallback onRemove) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: '移除筛选：$label',
      child: InkWell(
        onTap: onRemove,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: Container(
          padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
          decoration: BoxDecoration(
            color: cs.primaryContainer,
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: AppText.labelSmall(context)
                    .copyWith(color: cs.onPrimaryContainer),
              ),
              const SizedBox(width: 4),
              Icon(Icons.close_outlined,
                  size: AppIconSize.badge, color: cs.onPrimaryContainer),
            ],
          ),
        ),
      ),
    );
  }

  /// v1.15.0 V4：清除全部条件（与空态页 `_clearFilters` 同口径：关键词 + 分类 + 标签）。
  void _clearAllFilters(ItemProvider itemProvider) {
    _searchDebounce?.cancel();
    _searchController.clear();
    itemProvider.setSearchQuery('');
    itemProvider.setSelectedCategory(null);
    itemProvider.setSelectedTag(null);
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
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: 0),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.sm),
            child: _buildCategoryChip(
              '全部',
              itemProvider.selectedCategory == null,
              () => itemProvider.setSelectedCategory(null),
              context,
            ),
          ),
          ...categoryProvider.categories.map((category) {
            return Padding(
              padding: const EdgeInsets.only(right: AppSpacing.sm),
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
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: 0),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.sm),
            child: _buildCategoryChip(
              '全部',
              itemProvider.selectedTag == null,
              () => itemProvider.setSelectedTag(null),
              context,
            ),
          ),
          ...tagProvider.tags.map((tag) {
            return Padding(
              padding: const EdgeInsets.only(right: AppSpacing.sm),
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
}
