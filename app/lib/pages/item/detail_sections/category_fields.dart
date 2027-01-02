// v1.9.12 P1-b：名称与分类选择分节（含分类/子分类弹窗）。。
// part of item_detail_page.dart（同一 library）；方法体逐行原样搬移，逻辑零变化。
part of '../item_detail_page.dart';

mixin DetailCategoryFields on State<ItemDetailPage> {
  // ==== 宿主 State 私有字段（同库字段满足以下抽象声明）====
  TextEditingController get _nameController;
  String? get _selectedCategory;
  set _selectedCategory(String? v);
  String? get _selectedCategoryId;
  set _selectedCategoryId(String? v);
  String? get _selectedSubcategoryId;
  set _selectedSubcategoryId(String? v);
  // ignore: unused_element — 被其它分节 mixin 调用
  Widget _buildNameField() {
    return TextFormField(
      controller: _nameController,
      // 真机反馈：长标题单行截断看不到全名，放开到 3 行自动换行展示完整。
      // F10：只设 maxLines 会固定 3 行高（单行名下方 ~44px 空白）——
      // minLines:1 让单行紧凑、长名照旧最多 3 行。
      minLines: 1,
      maxLines: 3,
      decoration: const InputDecoration(
        hintText: '物品名称',
        filled: false,
        border: InputBorder.none,
        isCollapsed: true,
        contentPadding: EdgeInsets.zero,
      ),
      style: AppText.titleMedium(context).copyWith(
            fontSize: 18, // 详情页标题中间档，字阶无 18sp 档，保留覆盖
            fontWeight: FontWeight.w600,
          ),
      validator: (value) {
        if (value == null || value.isEmpty) {
          return '请输入物品名称';
        }
        return null;
      },
    );
  }

  // ignore: unused_element — 被其它分节 mixin 调用
  Widget _buildCategoryRow() {
    return Consumer2<CategoryProvider, HouseProvider>(
      builder: (context, categoryProvider, houseProvider, _) {
        final currentHouse = houseProvider.currentHouse;
        if (currentHouse == null) return const SizedBox();

        // Ensure _selectedCategory exists in current categories and sync _selectedCategoryId
        final categoryNames = categoryProvider.categories.map((c) => c.name).toList();
        if (_selectedCategory != null && !categoryNames.contains(_selectedCategory)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              setState(() {
                _selectedCategory = categoryNames.isNotEmpty ? categoryNames.first : null;
                _selectedCategoryId = categoryNames.isNotEmpty
                    ? categoryProvider.categories.first.id
                    : null;
              });
              if (_selectedCategoryId != null) {
                categoryProvider.loadSubcategories(_selectedCategoryId!);
              }
            }
          });
        } else if (_selectedCategory != null && (_selectedCategoryId == null || _selectedCategoryId!.isEmpty)) {
          // models.Category name exists but ID is not set, look it up
          final matchedCategory = categoryProvider.categories.firstWhereOrNull((c) => c.name == _selectedCategory);
          if (matchedCategory != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                setState(() {
                  _selectedCategoryId = matchedCategory.id;
                });
                categoryProvider.loadSubcategories(matchedCategory.id);
              }
            });
          }
        }

        final catName = categoryProvider.categories
                .firstWhereOrNull((c) => c.id == _selectedCategoryId)
                ?.name ??
            _selectedCategory;
        final subName = _selectedSubcategoryId != null
            ? categoryProvider.subcategories
                .firstWhereOrNull((s) => s.id == _selectedSubcategoryId)
                ?.name
            : null;
        final display = catName != null
            ? (subName != null ? '$catName / $subName' : catName)
            : '请选择分类';

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('分类 *', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: AppSpacing.sm),
            InkWell(
              onTap: () => _showCategorySheet(categoryProvider),
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 14),
                decoration: BoxDecoration(
                  // v1.15.3 C4：分类风险项描边加深至 outline
                  border: Border.all(color: Theme.of(context).colorScheme.outline),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.label_outline, size: AppIconSize.md),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        display,
                        style: AppText.bodyMedium(context).copyWith(color: catName != null ? null : Theme.of(context).colorScheme.outline),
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

  void _showCategorySheet(CategoryProvider categoryProvider) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, sheetSetState) {
            return Consumer2<CategoryProvider, HouseProvider>(
              builder: (context, sheetCategoryProvider, sheetHouseProvider, _) {
                final subs = (_selectedCategoryId?.isNotEmpty ?? false)
                    ? sheetCategoryProvider.getSubcategoriesForCategory(_selectedCategoryId!)
                    : const [];
                return SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Center(
                          child: Container(
                            width: 36,
                            height: 4,
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.outlineVariant,
                              borderRadius: BorderRadius.circular(AppRadius.xxs),
                            ),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        Text('选择分类', style: AppText.titleMedium(context)),
                        const SizedBox(height: AppSpacing.lg),
                        Flexible(
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('一级分类', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                                const SizedBox(height: AppSpacing.sm),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: sheetCategoryProvider.categories.map((category) {
                                    final isSelected = _selectedCategory == category.name;
                                    return AppFilterChip(
                                      label: category.name,
                                      selected: isSelected,
                                      onTap: () {
                                        if (isSelected) return;
                                        setState(() {
                                          if (category.name != _selectedCategory) {
                                            _selectedSubcategoryId = null;
                                          }
                                          _selectedCategory = category.name;
                                          _selectedCategoryId = category.id;
                                        });
                                        sheetSetState(() {});
                                        // 异步加载完成后由 Consumer 自动刷新弹层里的二级分类
                                        sheetCategoryProvider.loadSubcategories(category.id);
                                      },
                                    );
                                  }).toList(),
                                ),
                                if (subs.isNotEmpty) ...[
                                  const SizedBox(height: AppSpacing.lg),
                                  Row(
                                    children: [
                                      Text('二级分类（选填）', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                                      const Spacer(),
                                      TextButton.icon(
                                        onPressed: () async {
                                          final newName = await _showAddSubcategoryDialog(sheetContext, sheetCategoryProvider, sheetHouseProvider.currentHouse);
                                          if (newName != null && newName.isNotEmpty) {
                                            final subsAfter = sheetCategoryProvider.getSubcategoriesForCategory(_selectedCategoryId!);
                                            final newSub = subsAfter.firstWhereOrNull((s) => s.name == newName);
                                            setState(() {
                                              _selectedSubcategoryId = newSub?.id;
                                            });
                                            sheetSetState(() {});
                                          }
                                        },
                                        icon: const Icon(Icons.add_outlined, size: AppIconSize.xs),
                                        label: const Text('添加'),
                                        // v1.16 V1-1c：compact 扣 8px，写 44 实际落 36。
                                        style: TextButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                          minimumSize: const Size(0, 44),
                                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: AppSpacing.sm),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: subs.map((subcategory) {
                                      final isSelected = _selectedSubcategoryId == subcategory.id;
                                      return AppFilterChip(
                                        label: subcategory.name,
                                        selected: isSelected,
                                        onTap: () {
                                          setState(() {
                                            _selectedSubcategoryId = isSelected ? null : subcategory.id;
                                          });
                                          sheetSetState(() {});
                                        },
                                      );
                                    }).toList(),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            onPressed: () => Navigator.pop(sheetContext),
                            child: const Text('完成'),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  Future<String?> _showAddSubcategoryDialog(
    BuildContext context,
    CategoryProvider categoryProvider,
    models.House? currentHouse,
  ) async {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (dialogContext) {
        // v1.13.15 G12：回车与「添加」按钮共用同一提交——先 addSubcategory 落库再 pop，
        // 此前 onSubmitted 直接 pop(value) 导致回车提交静默不落库。
        Future<void> submit() async {
          final name = controller.text.trim();
          if (name.isEmpty) return;

          if (currentHouse != null && _selectedCategoryId != null) {
            try {
              await categoryProvider.addSubcategory(
                categoryId: _selectedCategoryId!,
                name: name,
              );
            } catch (e) {
              if (!dialogContext.mounted) return;
              ScaffoldMessenger.of(dialogContext).showSnackBar(
                SnackBar(
                  content: const Text('添加失败，请稍后重试'),
                  backgroundColor: Theme.of(dialogContext).colorScheme.error,
                ),
              );
              return;
            }
          }
          if (dialogContext.mounted) Navigator.pop(dialogContext, name);
        }

        return AlertDialog(
          title: const Text('添加二级分类'),
          content: TextField(
            controller: controller,
            decoration: const InputDecoration(
              hintText: '请输入二级分类名称',
            ),
            autofocus: true,
            onSubmitted: (_) => submit(),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => submit(),
              child: const Text('添加'),
            ),
          ],
        );
      },
    );
  }
}
