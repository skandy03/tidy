import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/house_provider.dart';
import '../../providers/category_provider.dart';
import '../../models/models.dart' as models;
import 'category_edit_page.dart';
import '../../theme/data_palette.dart';
import '../../widgets/category_icon.dart';
import '../../widgets/reorder_item_proxy.dart';
import '../../theme/app_text.dart';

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
                return Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.category_outlined, size: 64, color: Theme.of(context).colorScheme.outline),
                      const SizedBox(height: 16),
                      Text(
                        '暂无分类',
                        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        onPressed: () => _showAddCategoryDialog(context),
                        icon: const Icon(Icons.add_outlined),
                        label: const Text('添加分类'),
                      ),
                    ],
                  ),
                );
              }

              return ReorderableListView.builder(
                padding: const EdgeInsets.all(16),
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
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        margin: EdgeInsets.zero,
        child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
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
      backgroundColor: iconColor.withOpacity(0.15),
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

  void _confirmDeleteCategory(BuildContext context, CategoryProvider provider, models.Category category) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除分类'),
        content: Text('确定要删除"${category.name}"吗？\n\n删除后该分类下的物品将归类为"其他"。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              await provider.deleteCategory(category);
              await _refreshUsageCache(provider);
              Navigator.pop(context);
            },
            style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
            child: const Text('删除'),
          ),
        ],
      ),
    );
  }
}