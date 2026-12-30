import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/item_provider.dart';
import '../../api/api_client.dart';
import '../../providers/house_provider.dart';
import '../../providers/category_provider.dart';
import '../../providers/attribute_provider.dart';
import '../../theme/data_palette.dart';
import '../../models/models.dart' as models;
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/error_state_view.dart';
import '../../theme/app_text.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_icon_size.dart';

class CategoryEditPage extends StatefulWidget {
  final models.Category category;

  const CategoryEditPage({super.key, required this.category});

  @override
  State<CategoryEditPage> createState() => _CategoryEditPageState();
}

class _CategoryEditPageState extends State<CategoryEditPage> {
  late TextEditingController _nameController;
  late TextEditingController _descriptionController;
  late Set<String> _selectedAttributeIds;

  // 必须给默认值：currentHouse 为空时不会赋值，late 变量在 build 里被读会崩。
  Future<List<models.Attribute>> _attributesFuture =
      Future.value(<models.Attribute>[]);
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.category.name);
    _descriptionController =
        TextEditingController(text: widget.category.description ?? '');
    _selectedAttributeIds = {};

    // postFrame 之后再 setState，避免 initState 期间 markNeedsBuild
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadData();
    });
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });

    final attributeProvider = context.read<AttributeProvider>();
    final categoryProvider = context.read<CategoryProvider>();
    final houseProvider = context.read<HouseProvider>();
    final currentHouse = houseProvider.currentHouse;

    if (currentHouse == null) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = '未能加载家庭信息，请检查网络后重试';
      });
      return;
    }

    try {
      final attributesFuture = Future.value(attributeProvider.attributes);
      final categoryAttributesFuture =
          attributeProvider.getAttributesForCategory(widget.category.id);
      final results = await Future.wait(
          [attributesFuture, categoryAttributesFuture]);
      if (!mounted) return;
      setState(() {
        _attributesFuture = attributesFuture;
        _selectedAttributeIds = results[1].map((a) => a.id).toSet();
      });
      await categoryProvider.loadSubcategories(widget.category.id);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isOther = widget.category.name == '其他';

    return Scaffold(
      appBar: AppBar(
        title: const Text('编辑分类'),
        actions: [
          TextButton(
            onPressed: isOther ? null : _saveChanges,
            child: const Text('保存'),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? ErrorStateView(
                  message: '未能加载分类信息',
                  detail: _error,
                  onRetry: _loadData,
                )
              : SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '基本信息',
                            style: AppText.titleMedium(context),
                          ),
                          const SizedBox(height: AppSpacing.lg),
                          TextField(
                            controller: _nameController,
                            enabled: !isOther,
                            decoration: InputDecoration(
                              labelText: '分类名称',
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(AppRadius.md),
                              ),
                              hintText: isOther ? '"其他"分类名称不可修改' : null,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '涵盖内容',
                            style: AppText.titleMedium(context),
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          Text(
                            '说明该分类下通常收纳哪些物品',
                            style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                          ),
                          const SizedBox(height: AppSpacing.lg),
                          TextField(
                            controller: _descriptionController,
                            maxLines: 4,
                            keyboardType: TextInputType.multiline,
                            decoration: InputDecoration(
                              labelText: '涵盖内容',
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(AppRadius.md),
                              ),
                              hintText: '例如：米面粮油、零食饮料、干货调料及保健品',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '二级分类',
                                style: AppText.titleMedium(context),
                              ),
                              TextButton.icon(
                                onPressed: () => _showAddSubcategoryDialog(),
                                icon: const Icon(Icons.add_outlined),
                                label: const Text('添加'),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          Text(
                            '添加该分类下的二级分类',
                            style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                          ),
                          const SizedBox(height: AppSpacing.lg),
                          Consumer<CategoryProvider>(
                            builder: (context, provider, child) {
                              final subcategories = provider.getSubcategoriesForCategory(widget.category.id);
                              if (subcategories.isEmpty) {
                                return EmptyStateView(
                                  expand: false,
                                  compact: true,
                                  icon: Icons.category_outlined,
                                  title: '暂无二级分类',
                                  message: '点击上方添加按钮创建',
                                );
                              }

                              return ReorderableListView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                itemCount: subcategories.length,
                                onReorder: (oldIndex, newIndex) {
                                  provider.reorderSubcategories(oldIndex, newIndex, widget.category.id);
                                },
                                itemBuilder: (context, index) {
                                  final subcategory = subcategories[index];
                                  return ListTile(
                                    key: ValueKey(subcategory.id),
                                    title: Text(subcategory.name),
                                    leading: ReorderableDragStartListener(
                                      index: index,
                                      child: const Icon(Icons.drag_handle_outlined),
                                    ),
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          tooltip: '编辑子分类',
                                          icon: const Icon(Icons.edit_outlined),
                                          onPressed: () => _showEditSubcategoryDialog(subcategory),
                                        ),
                                        IconButton(
                                          tooltip: '删除子分类',
                                          icon: const Icon(Icons.delete_outline),
                                          onPressed: () => _showDeleteSubcategoryDialog(subcategory),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '扩展属性',
                            style: AppText.titleMedium(context),
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          Text(
                            '选择该分类物品的扩展属性',
                            style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                          ),
                          const SizedBox(height: AppSpacing.lg),
                          FutureBuilder<List<models.Attribute>>(
                            future: _attributesFuture,
                            builder: (context, snapshot) {
                              if (snapshot.hasError) {
                                return ErrorStateView(
                                  message: '未能加载属性列表',
                                  detail: snapshot.error.toString(),
                                  compact: true,
                                  expand: false,
                                  onRetry: _loadData,
                                );
                              }
                              if (!snapshot.hasData) {
                                return const Center(child: CircularProgressIndicator());
                              }

                              final allAttributes = snapshot.data!;
                              if (allAttributes.isEmpty) {
                                return EmptyStateView(
                                  expand: false,
                                  compact: true,
                                  icon: Icons.settings_applications_outlined,
                                  title: '暂无属性',
                                  message: '请先添加属性',
                                );
                              }

                              return Column(
                                children: allAttributes.map((attr) {
                                  final isSelected = _selectedAttributeIds.contains(attr.id);
                                  return CheckboxListTile(
                                    title: Text(attr.name),
                                    subtitle: Text(_getAttributeTypeName(attr.type)),
                                    secondary: _buildAttributeIcon(attr.type),
                                    value: isSelected,
                                    onChanged: (value) {
                                      setState(() {
                                        if (value == true) {
                                          _selectedAttributeIds.add(attr.id);
                                        } else {
                                          _selectedAttributeIds.remove(attr.id);
                                        }
                                      });
                                    },
                                  );
                                }).toList(),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _saveChanges,
                      icon: const Icon(Icons.save_outlined),
                      label: const Text('保存修改'),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildAttributeIcon(String type) {
    final icons = {
      'text': Icons.text_fields_outlined,
      'number': Icons.numbers_outlined,
      'date': Icons.calendar_today_outlined,
      'select': Icons.radio_button_checked,
      'multi_select': Icons.check_box,
      'duration': Icons.timer_outlined,
    };
    final iconData = icons[type] ?? Icons.settings_outlined;
    final iconColor =
        AppDataPalette.attributeType[type] ?? AppDataPalette.attributeTypeFallback;

    return CircleAvatar(
      backgroundColor: iconColor.withValues(alpha: AppDataPalette.tintSoft), // alpha: 动态色淡填充
      radius: 20,
      child: Icon(iconData, color: iconColor, size: AppIconSize.md),
    );
  }

  String _getAttributeTypeName(String type) {
    switch (type) {
      case 'text':
        return '文本';
      case 'number':
        return '数字';
      case 'date':
        return '日期';
      case 'select':
        return '单选';
      case 'multi_select':
        return '多选';
      case 'duration':
        return '时长';
      case 'link':
        return '链接';
      default:
        return type;
    }
  }

  void _showAddSubcategoryDialog() {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('添加二级分类'),
        content: TextField(
          controller: controller,
          decoration: InputDecoration(
            labelText: '分类名称',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              final name = controller.text.trim();
              if (name.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('请输入分类名称')),
                );
                return;
              }
              final provider = context.read<CategoryProvider>();
              final messenger = ScaffoldMessenger.of(context);
              final errorColor = Theme.of(context).colorScheme.error;
              Navigator.pop(context);
              try {
                await provider.addSubcategory(
                  categoryId: widget.category.id,
                  name: name,
                );
              } catch (e) {
                messenger.showSnackBar(
                  SnackBar(
                    content: const Text('添加失败，请稍后重试'),
                    backgroundColor: errorColor,
                  ),
                );
              }
            },
            child: const Text('添加'),
          ),
        ],
      ),
    );
  }

  void _showEditSubcategoryDialog(models.Subcategory subcategory) {
    final controller = TextEditingController(text: subcategory.name);
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('编辑二级分类'),
        content: TextField(
          controller: controller,
          decoration: InputDecoration(
            labelText: '分类名称',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              final name = controller.text.trim();
              if (name.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('请输入分类名称')),
                );
                return;
              }
              Navigator.pop(context);
              final categoryProvider = context.read<CategoryProvider>();
              await categoryProvider.updateSubcategory(subcategory, name);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  void _showDeleteSubcategoryDialog(models.Subcategory subcategory) {
    // v1.14.0 F5：补删除影响数字（使用该二级分类的物品数）
    final affected = context.read<ItemProvider>().allItemsSnapshot
        .where((i) => i.subcategoryId == subcategory.id).length;
    showActionConfirmDialog(
      context: context,
      title: '删除二级分类',
      message: '确定要删除"${subcategory.name}"吗？\n\n'
          '当前有 $affected 件物品使用该二级分类，删除后其二级分类将清空。',
      confirmLabel: '删除',
      danger: true,
    ).then((confirmed) async {
      if (confirmed != true || !mounted) return;
      final categoryProvider = context.read<CategoryProvider>();
      await categoryProvider.deleteSubcategory(subcategory);
    });
  }

  Future<void> _saveChanges() async {
    final categoryProvider = context.read<CategoryProvider>();
    final attributeProvider = context.read<AttributeProvider>();

    final newName = _nameController.text.trim();
    final newDescription = _descriptionController.text.trim();
    final descriptionChanged = newDescription != (widget.category.description ?? '');
    // v1.13.9 第 6 项：保存链补容错——此前 bind 失败（403/409/400）无提示且
    // 部分成功（名称已改、绑定未改），页面停在原地不弹任何反馈
    try {
      if ((newName.isNotEmpty && newName != widget.category.name) || descriptionChanged) {
        await categoryProvider.updateCategory(
          widget.category,
          newName.isNotEmpty ? newName : widget.category.name,
          newDescription: newDescription,
        );
      }

      await attributeProvider.setCategoryAttributes(
        widget.category.id,
        _selectedAttributeIds.toList(),
      );
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('保存失败：${e.message}')),
        );
      }
      return;
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('分类已更新')),
      );
      Navigator.pop(context);
    }
  }
}