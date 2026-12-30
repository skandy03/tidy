// v1.9.12 P1-b：位置选择与移动确认分节。。
// part of item_detail_page.dart（同一 library）；方法体逐行原样搬移，逻辑零变化。
part of '../item_detail_page.dart';

mixin DetailLocationFields on State<ItemDetailPage> {
  // ==== 宿主 State 私有字段（同库字段满足以下抽象声明）====
  String? get _selectedCategory;
  set _selectedCategory(String? v);
  set _selectedCategoryId(String? v);
  String? get _selectedSpaceId;
  set _selectedSubcategoryId(String? v);
  // ItemEditShared 提供的 public 方法（宿主 with ItemEditShared）
  void showSpacePickerBottomSheet(SpaceProvider spaceProvider, String houseId);
  // ignore: unused_element — 被其它分节 mixin 调用
  Widget _buildLocationSelector() {
    return Consumer2<SpaceProvider, HouseProvider>(
      builder: (context, spaceProvider, houseProvider, _) {
        final currentHouse = houseProvider.currentHouse;
        if (currentHouse == null) {
          return const SizedBox();
        }

        final selectedSpace = _selectedSpaceId != null
            ? spaceProvider.getSpaceById(_selectedSpaceId)
            : null;
        final spacePath = selectedSpace != null
            ? spaceProvider.getSpacePath(selectedSpace, includeSelf: true)
            : '请选择位置';

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('位置 *', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: AppSpacing.sm),
            InkWell(
              onTap: () => showSpacePickerBottomSheet(spaceProvider, currentHouse.id),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 14),
                decoration: BoxDecoration(
                  // v1.15.3 C4：位置选择器风险项描边用 outline（不依赖高对比度开关）
                  border: Border.all(color: Theme.of(context).colorScheme.outline),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.place_outlined, size: AppIconSize.md),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        spacePath,
                        style: AppText.bodyMedium(context).copyWith(color: selectedSpace != null ? null : Theme.of(context).colorScheme.outline),
                      ),
                    ),
                    const Icon(Icons.arrow_drop_down_outlined),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  void _onSpaceChanged(models.Space space) {
    // Auto-fill category from space's default category
    if (space.defaultCategoryId != null && space.defaultCategoryId!.isNotEmpty) {
      final categoryProvider = context.read<CategoryProvider>();
      final currentCategory = _selectedCategory;
      // Only auto-fill if current category is "其他"
      if (currentCategory == '其他' || currentCategory == null) {
        final defaultCategory = categoryProvider.categories
            .where((c) => c.id == space.defaultCategoryId)
            .firstOrNull;
        if (defaultCategory != null) {
          setState(() {
            _selectedCategory = defaultCategory.name;
            _selectedCategoryId = defaultCategory.id;
            _selectedSubcategoryId = null;
          });
          categoryProvider.loadSubcategories(defaultCategory.id);
        }
      }
    }
  }

  Future<bool> _showMoveConfirmDialog(String targetSpaceName) async {
    return await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('移动物品'),
        content: Text('确定将物品移动到 "$targetSpaceName" 吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确定'),
          ),
        ],
      ),
    ) ?? false;
  }
}
