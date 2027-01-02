// v1.9.12 P1-b：空状态
// part of pages/home/home_tab.dart（同一 library）；方法体逐行原样搬移，逻辑零变化。
part of '../home_tab.dart';

mixin HomeEmptyStates on State<HomeTab> {
  // ==== 宿主 State 私有字段（同库字段满足抽象声明）====
  TextEditingController get _searchController;
  Timer? get _searchDebounce;
  // ignore: unused_element — 被其它分节 mixin/shell 调用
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

  Widget _buildDataEmptyState(BuildContext context) {
    // v1.16 V1-5 §4.2：手写空态迁 EmptyStateView（多一张卡底，与空间/通知
    // 空态统一，属有意收口）；motif jarCheck 与原手写一致。
    return EmptyStateView(
      icon: Icons.inventory_2_outlined,
      motif: BrandMotifVariant.jarCheck,
      title: '这里还没有物品',
      message: '点底部「录入」添加第一件物品',
      actionLabel: '去录入',
      onAction: () => AppNavigation.goToTab(2),
    );
  }

  Widget _buildFilterEmptyState(
      BuildContext context, ItemProvider itemProvider) {
    // v1.16 V1-5 §4.2：筛选空迁 EmptyStateView；「清除筛选」走次动作
    // （接现有 _clearFilters，口径不变），「去录入」仍是主动作。
    return EmptyStateView(
      icon: Icons.search_off_outlined,
      title: '没有找到匹配的物品',
      message: '换个关键词，或清除筛选条件再试试',
      actionLabel: '去录入',
      onAction: () => AppNavigation.goToTab(2),
      secondaryActionLabel: '清除筛选',
      onSecondaryAction: () => _clearFilters(itemProvider),
    );
  }

  void _clearFilters(ItemProvider itemProvider) {
    _searchDebounce?.cancel();
    _searchController.clear();
    itemProvider.setSearchQuery('');
    itemProvider.setSelectedCategory(null);
    itemProvider.setSelectedTag(null);
  }
}
