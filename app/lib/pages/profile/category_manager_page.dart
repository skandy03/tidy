import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/item_provider.dart';
import '../../api/api_client.dart';
import '../../providers/house_provider.dart';
import '../../providers/category_provider.dart';
import '../../models/models.dart' as models;
import 'category_edit_page.dart';
import '../../theme/data_palette.dart';
import '../../widgets/category_icon.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/reorder_item_proxy.dart';
import '../../theme/app_text.dart';
import '../../widgets/empty_state_view.dart';
import '../../theme/app_spacing.dart';

class CategoryManagerPage extends StatefulWidget {
  const CategoryManagerPage({super.key});

  @override
  State<CategoryManagerPage> createState() => _CategoryManagerPageState();
}

class _CategoryManagerPageState extends State<CategoryManagerPage> {
  late Future<void> _loadFuture;
  final Map<String, bool> _categoryUsageCache = {};

  @override
  void initState() {
    super.initState();
    _loadFuture = _loadData();
  }

  Future<void> _loadData() async {
    final houseProvider = context.read<HouseProvider>();
    final categoryProvider = context.read<CategoryProvider>();
    final currentHouse = houseProvider.currentHouse;
    if (currentHouse != null) {
      await categoryProvider.loadCategories();
      await _refreshUsageCache(categoryProvider);
    }
  }

  Future<void> _refreshUsageCache(CategoryProvider provider) async {
    _categoryUsageCache.clear();
    for (final category in provider.categories) {
      _categoryUsageCache[category.id] = await provider.isCategoryUsedByItems(category.id);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('分类管理'),
        actions: [
          // v1.13.14 第 5 项：默认分类只在首次初始化（分类字典为空）时补一次，
          // 之后用户的删改一律作数；需要补回时由这里手动触发。
          IconButton(
            tooltip: '恢复默认分类',
            icon: const Icon(Icons.restore),
            onPressed: _confirmRestoreDefaults,
          ),
        ],
      ),
      body: FutureBuilder(
        future: _loadFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }

          return Consumer<CategoryProvider>(
            builder: (context, provider, _) {
              // Refresh usage cache when categories change
              if (_categoryUsageCache.length != provider.categories.length) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  _refreshUsageCache(provider);
                });
              }

              final categories = provider.categories;

              if (categories.isEmpty) {
                return EmptyStateView(
                  icon: Icons.category_outlined,
                  title: '暂无分类',
                  actionLabel: '添加分类',
                  onAction: () => _showAddCategoryDialog(context),
                );
              }

              return ReorderableListView.builder(
                padding: const EdgeInsets.all(AppSpacing.lg),
                itemCount: categories.length,
                proxyDecorator: reorderItemProxy,
                itemBuilder: (context, index) {
                  final category = categories[index];
                  return _buildCategoryCard(context, provider, category);
                },
                onReorder: (oldIndex, newIndex) {
                  provider.reorderCategories(oldIndex, newIndex);
                },
              );
            },
          );
        },
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: '添加分类',
        onPressed: () => _showAddCategoryDialog(context),
        child: const Icon(Icons.add_outlined),
      ),
    );
  }

  Widget _buildCategoryCard(BuildContext context, CategoryProvider provider, models.Category category) {
    final isOther = category.name == '其他';

    // 间距用 Padding 包在子项内部而不是 Card margin：ReorderableListView
    // 测量子项占位不含 margin，margin 方案在拖拽时会累积错位、列表尾部
    // 露出一块空白（真机实测），padding 方案占位与视觉完全一致。
    return Padding(
      key: ValueKey(category.id),
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Card(
        margin: EdgeInsets.zero,
        child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.sm),
        leading: _buildCategoryIcon(category.name, category.icon),
        title: Text(
          category.name,
          style: AppText.titleMedium(context).copyWith(fontWeight: FontWeight.w500),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.edit_outlined),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => CategoryEditPage(category: category),
                  ),
                );
              },
              tooltip: '编辑',
            ),
            if (!isOther)
              IconButton(
                icon: Icon(
                  Icons.delete_outlined,
                  color: (_categoryUsageCache[category.id] ?? false) ? Theme.of(context).colorScheme.outline : Theme.of(context).colorScheme.error,
                ),
                onPressed: (_categoryUsageCache[category.id] ?? false)
                    ? () {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('分类"${category.name}"已被物品使用，无法删除'),
                            duration: const Duration(seconds: 2),
                          ),
                        );
                      }
                    : () => _confirmDeleteCategory(context, provider, category),
                tooltip: (_categoryUsageCache[category.id] ?? false) ? '该分类已被使用，无法删除' : '删除',
              ),
          ],
        ),
        ),
      ),
    );
  }

  Widget _buildCategoryIcon(String? categoryName, [String? categoryIcon]) {
    final icons = {
      '食品': Icons.local_dining_outlined,
      '药品': Icons.medication_outlined,
      '日用品': Icons.cleaning_services_outlined,
      '数码': Icons.devices_outlined,
      '美妆': Icons.spa_outlined,
      '书籍': Icons.menu_book_outlined,
      '衣物鞋包': Icons.checkroom_outlined,
      '玩具文具': Icons.toys_outlined,
      '家居工具': Icons.handyman_outlined,
      '户外出行': Icons.hiking_outlined,
      '证件票据': Icons.receipt_long_outlined,
      '其他': Icons.inventory_2_outlined,
    };
    final iconData = icons[categoryName] ?? Icons.category_outlined;
    final iconColor = AppDataPalette.category[categoryName] ??
        AppDataPalette.categoryFallback;

    return CircleAvatar(
      backgroundColor: iconColor.withValues(alpha: AppDataPalette.tintSoft), // alpha: 动态色淡填充
      child: CategoryIcon(
        category: categoryName,
        fallback: iconData,
        color: iconColor,
      ),
    );
  }

  void _showAddCategoryDialog(BuildContext context) {
    final provider = context.read<CategoryProvider>();
    final houseProvider = context.read<HouseProvider>();
    final currentHouse = houseProvider.currentHouse;
    if (currentHouse == null) return;

    final controller = TextEditingController();
    String? errorText;
    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('添加分类'),
          content: TextField(
            controller: controller,
            decoration: InputDecoration(
              labelText: '分类名称',
              hintText: '例如：食品、日用品',
              errorText: errorText,
            ),
            autofocus: true,
            onChanged: (value) {
              if (errorText != null) {
                setState(() {
                  errorText = null;
                });
              }
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () async {
                final name = controller.text.trim();
                if (name.isEmpty) {
                  setState(() {
                    errorText = '请输入分类名称';
                  });
                  return;
                }

                if (await provider.isCategoryNameExists(name)) {
                  setState(() {
                    errorText = '该分类名称已存在';
                  });
                  return;
                }

                await provider.addCategory(houseId: currentHouse.id, name: name);
                if (dialogContext.mounted) {
                  Navigator.pop(dialogContext);
                }
              },
              child: const Text('添加'),
            ),
          ],
        ),
      ),
    );
  }

  /// v1.13.14 第 5 项：手动恢复默认分类——只补回缺失的默认分类与默认属性绑定，
  /// 不删除用户自建分类，也不覆盖已编辑的「涵盖内容」说明。
  Future<void> _confirmRestoreDefaults() async {
    final confirmed = await showActionConfirmDialog(
      context: context,
      title: '恢复默认分类',
      message: '将补回缺失的默认分类（食品、药品、日用品等）及其默认属性绑定。\n\n'
          '已存在的分类与自定义分类不受影响，不会删除任何内容。',
      confirmLabel: '恢复',
    );
    if (confirmed != true || !mounted) return;
    final houseProvider = context.read<HouseProvider>();
    final categoryProvider = context.read<CategoryProvider>();
    try {
      await houseProvider.restoreDefaultCategories();
      await categoryProvider.loadCategories();
      await _refreshUsageCache(categoryProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已补回缺失的默认分类')),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('恢复失败：${e.message}')),
      );
    }
  }

  void _confirmDeleteCategory(BuildContext context, CategoryProvider provider, models.Category category) {
    // v1.14.0 F5：与「已被物品使用，无法删除」拦截统一文案，并明示当前影响数
    final affected = context.read<ItemProvider>().allItemsSnapshot
        .where((i) => i.category == category.name).length;
    showActionConfirmDialog(
      context: context,
      title: '删除分类',
      message: '确定要删除"${category.name}"吗？\n\n'
          '当前有 $affected 件物品使用该分类；含物品的分类不可删除，'
          '仅当影响为 0 时可删除此分类定义。',
      confirmLabel: '删除',
      danger: true,
    ).then((confirmed) async {
      if (confirmed != true) return;
      await provider.deleteCategory(category);
      await _refreshUsageCache(provider);
    });
  }
}