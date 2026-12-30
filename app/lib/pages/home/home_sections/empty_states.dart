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
                child: BrandMotif(
                  variant: BrandMotifVariant.jarCheck,
                  size: AppIconSize.display,
                  color: colorScheme.onPrimaryContainer,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            Text('这里还没有物品',
                style: AppText.titleLarge(context).copyWith(color: colorScheme.onSurface)),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '点底部「录入」添加第一件物品',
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
                    size: AppIconSize.display, color: colorScheme.onPrimaryContainer),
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

  void _clearFilters(ItemProvider itemProvider) {
    _searchDebounce?.cancel();
    _searchController.clear();
    itemProvider.setSearchQuery('');
    itemProvider.setSelectedCategory(null);
    itemProvider.setSelectedTag(null);
  }
}
