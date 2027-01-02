// v1.9.12 P1-b：基础信息/名称/分类/位置分节。
// part of item_form_page.dart（同一 library）；方法体逐行原样搬移，逻辑零变化。
part of '../item_form_page.dart';

mixin ItemFormBasicFields on State<ItemFormPage> {
  // ==== 宿主 State 私有字段（同库字段满足抽象声明）====
  GlobalKey get _categoryFieldKey;
  Map<String, String> get _fieldErrors;
  TextEditingController get _nameController;
  GlobalKey get _nameFieldKey;
  String? get _selectedCategory;
  set _selectedCategory(String? v);
  String? get _selectedCategoryId;
  set _selectedCategoryId(String? v);
  String? get _selectedSpaceId;
  set _selectedSpaceId(String? v);
  String? get _selectedSubcategoryId;
  set _selectedSubcategoryId(String? v);
  GlobalKey get _spaceFieldKey;
  // ==== 宿主 State 私有字段（折叠分组状态，同库字段满足抽象声明）====
  bool get _moreDetailsExpanded;
  set _moreDetailsExpanded(bool v);
  int _filledOptionalCount();
  // ==== 跨分节 / 宿主方法（analyzer 不追踪 part 间调用，ignore unused）====
  // ignore: unused_element
  Widget _buildLowStockReminderSection();
  // ignore: unused_element
  Widget _buildNoteField();
  // ignore: unused_element
  Widget _buildPriceSection();
  // ignore: unused_element
  Widget _buildQuantitySection();
  // ignore: unused_element
  Widget _buildTrackingModeSection();
  // ignore: unused_element
  Widget _buildTagSection();
  // ignore: unused_element
  void _clearFieldError(String key);
  // ignore: unused_element
  void showSpacePickerBottomSheet(SpaceProvider spaceProvider, String houseId);
  /// v1.13.1 批次 2（E-4 录入渐进披露）：默认只露核心 4 项
  /// （名称 * + 位置 * + 分类（默认）+ 数量）；二级分类、追踪模式、
  /// 低库存提醒、价格、标签、备注收进「更多详情（选填，已填 N 项）」。
  /// v1.13.3：封面已提为独立卡（见 [cover_book] `_buildCoverCard`），不再计入折叠组。
  /// 不改字段顺序内的相对关系、不改校验规则、不改提交 payload。
  Widget _buildBasicInfoSection() {
    final filled = _filledOptionalCount();
    return Card(
      shape: AppShape.card(BorderRadius.circular(AppRadius.lg)),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '基本信息',
              // v1.11.8 N-P3-6：textTheme 绕过改 AppText.titleMedium。
              style: AppText.titleMedium(context),
            ),
            const SizedBox(height: AppSpacing.lg),
            _buildNameField(),
            // v1.11.3：扫码来源角标（如 来源 off / 来源 upcitemdb / 来源 apizero）。
            // 仅商品扫码命中带 source 时显示；书籍分支 / 未命中 / 异常保持隐藏。
            _buildBarcodeSourceBadge(),
            const SizedBox(height: AppSpacing.lg),
            _buildLocationSelector(),
            const SizedBox(height: AppSpacing.lg),
            _buildCategorySelector(),
            const SizedBox(height: AppSpacing.lg),
            _buildQuantitySection(),
            const SizedBox(height: AppSpacing.lg),
            _buildMoreDetailsToggle(context, filled),
            if (_moreDetailsExpanded) ...[
              const SizedBox(height: AppSpacing.md),
              _buildSubcategorySelector(),
              const SizedBox(height: AppSpacing.lg),
              _buildTrackingModeSection(),
              const SizedBox(height: AppSpacing.lg),
              _buildLowStockReminderSection(),
              const SizedBox(height: AppSpacing.lg),
              _buildPriceSection(),
              const SizedBox(height: AppSpacing.lg),
              _buildTagSection(),
              const SizedBox(height: AppSpacing.lg),
              _buildNoteField(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildMoreDetailsToggle(BuildContext context, int filled) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      expanded: _moreDetailsExpanded,
      label: _moreDetailsExpanded
          ? '收起更多详情'
          : '更多详情（选填，已填 $filled 项），点击展开全部',
      child: InkWell(
        onTap: () =>
            setState(() => _moreDetailsExpanded = !_moreDetailsExpanded),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: Row(
            children: [
              Icon(
                _moreDetailsExpanded
                    ? Icons.expand_less_outlined
                    : Icons.expand_more_outlined,
                size: AppIconSize.md,
                color: cs.onSurfaceVariant,
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  '更多详情（选填，已填 $filled 项）',
                  style: AppText.bodyMedium(context).copyWith(
                        color: cs.onSurfaceVariant,
                        fontWeight: FontWeight.w500,
                      ),
                ),
              ),
              Text(
                _moreDetailsExpanded ? '收起' : '展开全部',
                style: AppText.labelSmall(context)
                    .copyWith(color: cs.primary),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// v1.11.3：商品扫码来源角标（§4.5）。`BarcodeScanResult.source` 形如 `local:off`，
  /// `badgeText` 得「本机·OFF / 本机·美妆 / 本机·日用品 / 本机·宠物 / 本机·UPCitemdb / 本机·apizero…」。
  /// 书籍、未命中、异常一律 source=null → 不渲染。国际源只回英文原名，提示可编辑中文。
  Widget _buildBarcodeSourceBadge() {
    final source = widget.barcodeResult?.source;
    if (source == null) return const SizedBox.shrink();
    final label = BarcodeSources.badgeText(source);
    if (label == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              // v1.11.8 N-P3-3：vertical:3 off-grid → AppSpacing.xs。
              vertical: AppSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              // v1.11.8 N-P3-3：原误用 AppSpacing.sm 作圆角 token，改 AppRadius.sm（同值 8）。
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Text(
              label,
              // v1.11.8 N-P3-6：textTheme 绕过改 AppText.labelSmall。
              style: AppText.labelSmall(context),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              '国际源英文原名可修改',
              // v1.11.8 N-P3-6：textTheme 绕过改 AppText.labelSmall。
              style: AppText.labelSmall(context).copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNameField() {
    return TextFormField(
      key: _nameFieldKey,
      controller: _nameController,
      decoration: InputDecoration(
        hintText: '物品名称',
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        prefixIcon: const Icon(Icons.inventory_2_outlined),
        errorText: _fieldErrors['name'],
        // 契约 §6.1：错误文本 error 色 ≥14sp
        errorStyle: AppText.bodyMedium(context),
      ),
      onChanged: (_) => _clearFieldError('name'),
      validator: (value) {
        if (value == null || value.isEmpty) {
          return '请输入物品名称';
        }
        return null;
      },
    );
  }

  Widget _buildCategorySelector() {
    return Consumer2<CategoryProvider, HouseProvider>(
      builder: (context, categoryProvider, houseProvider, _) {
        final currentHouse = houseProvider.currentHouse;
        if (currentHouse == null) return const SizedBox();

        return Column(
          key: _categoryFieldKey,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('分类 *', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: categoryProvider.categories.map((category) {
                final isSelected = _selectedCategory == category.name;
                return AppFilterChip(
                  label: category.name,
                  selected: isSelected,
                  onTap: () {
                    setState(() {
                      if (!isSelected) {
                        if (category.name != _selectedCategory) {
                          _selectedSubcategoryId = null;
                        }
                        _selectedCategory = category.name;
                        _selectedCategoryId = category.id;
                        categoryProvider.loadSubcategories(category.id);
                      }
                    });
                    _clearFieldError('category');
                  },
                );
              }).toList(),
            ),
            if (_fieldErrors['category'] != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                _fieldErrors['category']!,
                style: AppText.bodyMedium(context).copyWith(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _buildSubcategorySelector() {
    return Consumer2<CategoryProvider, HouseProvider>(
      builder: (context, categoryProvider, houseProvider, _) {
        if (_selectedCategoryId == null || _selectedCategoryId!.isEmpty) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('二级分类（选填）', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
              const SizedBox(height: AppSpacing.sm),
              Text('请先选择分类', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ],
          );
        }

        final subcategories = categoryProvider.getSubcategoriesForCategory(_selectedCategoryId!);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('二级分类（选填）', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                const Spacer(),
                TextButton.icon(
                  onPressed: () async {
                    final newName = await _showAddSubcategoryDialog(context, categoryProvider, houseProvider.currentHouse);
                    if (newName != null && newName.isNotEmpty) {
                      // Auto-select the newly added subcategory
                      final subs = categoryProvider.getSubcategoriesForCategory(_selectedCategoryId!);
                      final newSub = subs.firstWhereOrNull((s) => s.name == newName);
                      setState(() {
                        _selectedSubcategoryId = newSub?.id;
                      });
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
            if (subcategories.isEmpty)
              Text('暂无二级分类', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant))
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: subcategories.map((subcategory) {
                  final isSelected = _selectedSubcategoryId == subcategory.id;
                  return AppFilterChip(
                    label: subcategory.name,
                    selected: isSelected,
                    onTap: () {
                      setState(() {
                        _selectedSubcategoryId = isSelected ? null : subcategory.id;
                      });
                    },
                  );
                }).toList(),
              ),
          ],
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
      builder: (context) => AlertDialog(
        title: const Text('添加二级分类'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            hintText: '请输入二级分类名称',
          ),
          autofocus: true,
          onSubmitted: (value) {
            if (value.trim().isNotEmpty) {
              Navigator.pop(context, value.trim());
            }
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              final name = controller.text.trim();
              if (name.isEmpty) return;

              if (currentHouse != null && _selectedCategoryId != null) {
                try {
                  await categoryProvider.addSubcategory(
                    categoryId: _selectedCategoryId!,
                    name: name,
                  );
                } catch (e) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: const Text('添加失败，请稍后重试'),
                      backgroundColor: Theme.of(context).colorScheme.error,
                    ),
                  );
                  return;
                }
              }
              if (context.mounted) Navigator.pop(context, name);
            },
            child: const Text('添加'),
          ),
        ],
      ),
    );
  }

  Widget _buildLocationSelector() {
    return Consumer2<SpaceProvider, HouseProvider>(
      builder: (context, spaceProvider, houseProvider, _) {
        final currentHouse = houseProvider.currentHouse;
        if (currentHouse == null) {
          return const SizedBox();
        }

        final spaces = spaceProvider.spaces
            .where((s) => s.houseId == currentHouse.id && s.type != 'trash')
            .toList();

        if (spaces.isEmpty) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('位置 *', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
              const SizedBox(height: AppSpacing.sm),
              Text('暂无可选空间，请先创建空间', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ],
          );
        }

        // Set default space if not selected
        if (_selectedSpaceId == null) {
          final pendingSpace = spaceProvider.getPendingSpace(currentHouse.id);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _selectedSpaceId == null) {
              setState(() {
                _selectedSpaceId = pendingSpace?.id ?? spaces.first.id;
              });
            }
          });
        }

        final selectedSpace = _selectedSpaceId != null
            ? spaceProvider.getSpaceById(_selectedSpaceId)
            : null;
        final spacePath = selectedSpace != null
            ? spaceProvider.getSpacePath(selectedSpace, includeSelf: true)
            : '请选择位置';

        return Column(
          key: _spaceFieldKey,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('位置 *', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: AppSpacing.sm),
            InkWell(
              onTap: () => showSpacePickerBottomSheet(spaceProvider, currentHouse.id),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 14),
                decoration: BoxDecoration(
                  border: Border.all(
                    color: _fieldErrors.containsKey('space')
                        ? Theme.of(context).colorScheme.error
                        : Theme.of(context).colorScheme.outlineVariant,
                  ),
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
            if (_fieldErrors['space'] != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                _fieldErrors['space']!,
                style: AppText.bodyMedium(context).copyWith(color: Theme.of(context).colorScheme.error),
              ),
            ],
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
}
