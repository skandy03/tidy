import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/house_provider.dart';
import '../../providers/attribute_provider.dart';
import '../../models/models.dart';
import '../../theme/data_palette.dart';
import '../../theme/app_text.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/reorder_item_proxy.dart';
import '../../widgets/empty_state_view.dart';
import '../../theme/app_spacing.dart';

class AttributeManagerPage extends StatefulWidget {
  const AttributeManagerPage({super.key});

  @override
  State<AttributeManagerPage> createState() => _AttributeManagerPageState();
}

class _AttributeManagerPageState extends State<AttributeManagerPage> {
  // v1.13.15 G14：属性加载从 build 里触发改为生命周期一次性触发 + _loading 防重入
  // （此前空属性家庭每次重建都 addPostFrameCallback(loadAttributes)，形成请求风暴）。
  bool _loading = false;
  String? _requestedHouseId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final houseId = context.read<HouseProvider>().currentHouse?.id;
      if (houseId != null) _ensureLoadedOnce(houseId);
    });
  }

  void _ensureLoadedOnce(String houseId) {
    if (_requestedHouseId == houseId || _loading) return;
    _requestedHouseId = houseId;
    _loadIfEmpty(houseId);
  }

  Future<void> _loadIfEmpty(String houseId) async {
    if (!mounted) return;
    final provider = context.read<AttributeProvider>();
    if (provider.attributes.isNotEmpty) return;
    _loading = true;
    try {
      await provider.loadAttributes();
    } finally {
      _loading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('属性管理'),
      ),
      body: Consumer2<AttributeProvider, HouseProvider>(
        builder: (context, attributeProvider, houseProvider, _) {
          final currentHouse = houseProvider.currentHouse;
          if (currentHouse == null) return const SizedBox();

          // 兜底：进入页面时家庭尚未加载完，家庭就绪后的首帧补一次（每个家庭仍只一次）
          _ensureLoadedOnce(currentHouse.id);

          if (attributeProvider.attributes.isEmpty) {
            return EmptyStateView(
              icon: Icons.settings_applications_outlined,
              title: '暂无属性',
              actionLabel: '添加属性',
              onAction: () => _showAddAttributeDialog(context),
            );
          }

          return ReorderableListView.builder(
            padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.lg,
                AppSpacing.lg, AppSpacing.fabClearance),
            itemCount: attributeProvider.attributes.length,
            proxyDecorator: reorderItemProxy,
            itemBuilder: (context, index) {
              final attribute = attributeProvider.attributes[index];
              return _buildAttributeCard(context, attributeProvider, attribute);
            },
            onReorder: (oldIndex, newIndex) {
              attributeProvider.reorderAttributes(oldIndex, newIndex);
            },
          );
        },
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: '添加属性',
        onPressed: () => _showAddAttributeDialog(context),
        child: const Icon(Icons.add_outlined),
      ),
    );
  }

  Widget _buildAttributeCard(BuildContext context, AttributeProvider provider, Attribute attribute) {
    final options = provider.getAttributeOptions(attribute);
    final typeName = _getAttributeTypeName(attribute.type);
    // v1.9.2 F6（B 计数化）：选项 >3 个时只展示类型 + 前 3 项 +「等多项」，
    // 卡片高度稳定在两行；完整选项进编辑弹窗查看。
    String subtitle;
    if (options.isEmpty) {
      subtitle = typeName;
    } else if (options.length > 3) {
      subtitle = '$typeName · ${options.take(3).join('、')} 等多项';
    } else {
      subtitle = '$typeName（${options.join('、')}）';
    }

    return Card(
      key: ValueKey(attribute.id),
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.sm),
        leading: _buildAttributeIcon(attribute.type),
        title: Text(
          attribute.name,
          style: AppText.titleMedium(context).copyWith(fontWeight: FontWeight.w500),
        ),
        // v1.9.2 F6（A 兜底）：副标题一律不超两行，长文案省略截断
        subtitle: Text(
          subtitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: AppText.bodyMedium(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => _showEditAttributeDialog(context, provider, attribute),
              tooltip: '编辑',
            ),
            IconButton(
              icon: Icon(Icons.delete_outlined, color: Theme.of(context).colorScheme.error),
              onPressed: () => _confirmDeleteAttribute(context, provider, attribute),
              tooltip: '删除',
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
      child: Icon(
        iconData,
        color: iconColor,
      ),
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

  Widget _buildOptionsEditor({
    required BuildContext context,
    required List<String> options,
    required String label,
    required void Function(List<String>) onChanged,
  }) {
    final controller = TextEditingController();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w500)),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: options.asMap().entries.map((entry) {
            final index = entry.key;
            final option = entry.value;
            return Chip(
              label: Text(option),
              onDeleted: () {
                final newOptions = List<String>.from(options);
                newOptions.removeAt(index);
                onChanged(newOptions);
              },
            );
          }).toList(),
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                decoration: InputDecoration(
                  labelText: '添加${label.replaceAll('（必填）', '').replaceAll('（至少1个）', '')}',
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                ),
                onSubmitted: (value) {
                  final trimmed = value.trim();
                  if (trimmed.isNotEmpty && !options.contains(trimmed)) {
                    onChanged([...options, trimmed]);
                    controller.clear();
                  }
                },
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            IconButton.filled(
              tooltip: '添加选项',
              onPressed: () {
                final trimmed = controller.text.trim();
                if (trimmed.isNotEmpty && !options.contains(trimmed)) {
                  onChanged([...options, trimmed]);
                  controller.clear();
                }
              },
              icon: const Icon(Icons.add_outlined),
            ),
          ],
        ),
      ],
    );
  }

  void _showAddAttributeDialog(BuildContext context) {
    final nameController = TextEditingController();
    String selectedType = 'text';
    final hintController = TextEditingController();
    List<String> options = [];
    String? nameError;
    String? optionsError;

    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('添加属性'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  decoration: InputDecoration(
                    labelText: '属性名称',
                    errorText: nameError,
                  ),
                  autofocus: true,
                  onChanged: (value) {
                    if (nameError != null) {
                      setState(() {
                        nameError = null;
                      });
                    }
                  },
                ),
                const SizedBox(height: AppSpacing.lg),
                DropdownButtonFormField<String>(
                  value: selectedType,
                  decoration: const InputDecoration(labelText: '类型'),
                  items: const [
                    DropdownMenuItem(value: 'text', child: Text('文本')),
                    DropdownMenuItem(value: 'number', child: Text('数字')),
                    DropdownMenuItem(value: 'date', child: Text('日期')),
                    DropdownMenuItem(value: 'select', child: Text('单选')),
                    DropdownMenuItem(value: 'multi_select', child: Text('多选')),
                    DropdownMenuItem(value: 'duration', child: Text('时长')),
                    DropdownMenuItem(value: 'link', child: Text('链接')),
                  ],
                  onChanged: (value) {
                    setState(() {
                      selectedType = value!;
                      if (selectedType != 'select' && selectedType != 'multi_select' && selectedType != 'duration') {
                        options = [];
                        optionsError = null;
                      }
                    });
                  },
                ),
                const SizedBox(height: AppSpacing.lg),
                TextField(
                  controller: hintController,
                  decoration: const InputDecoration(labelText: '提示文字（选填）'),
                ),
                if (selectedType == 'select' || selectedType == 'multi_select') ...[
                  const SizedBox(height: AppSpacing.lg),
                  _buildOptionsEditor(
                    context: context,
                    options: options,
                    label: '选项（至少1个）',
                    onChanged: (newOptions) {
                      setState(() {
                        options = newOptions;
                        optionsError = null;
                      });
                    },
                  ),
                  if (optionsError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.sm),
                      child: Text(optionsError!, style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.error)),
                    ),
                ],
                if (selectedType == 'duration') ...[
                  const SizedBox(height: AppSpacing.lg),
                  _buildOptionsEditor(
                    context: context,
                    options: options,
                    label: '单位（至少1个）',
                    onChanged: (newOptions) {
                      setState(() {
                        options = newOptions;
                        optionsError = null;
                      });
                    },
                  ),
                  if (optionsError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.sm),
                      child: Text(optionsError!, style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.error)),
                    ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () async {
                final name = nameController.text.trim();
                final houseProvider = context.read<HouseProvider>();
                final attributeProvider = context.read<AttributeProvider>();
                final currentHouse = houseProvider.currentHouse;

                if (currentHouse == null) return;

                if (name.isEmpty) {
                  setState(() {
                    nameError = '请输入属性名称';
                  });
                  return;
                }

                if (await attributeProvider.isAttributeNameExists(name)) {
                  setState(() {
                    nameError = '该属性名称已存在';
                  });
                  return;
                }

                if ((selectedType == 'select' || selectedType == 'multi_select' || selectedType == 'duration') && options.isEmpty) {
                  setState(() {
                    optionsError = selectedType == 'duration' ? '请至少添加1个单位' : '请至少添加1个选项';
                  });
                  return;
                }

                await attributeProvider.addAttribute(
                  houseId: currentHouse.id,
                  name: name,
                  type: selectedType,
                  hint: hintController.text.isNotEmpty ? hintController.text : null,
                  options: (selectedType == 'select' || selectedType == 'multi_select' || selectedType == 'duration') && options.isNotEmpty ? options : null,
                  required: false,
                );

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

  void _showEditAttributeDialog(BuildContext context, AttributeProvider provider, Attribute attribute) {
    final nameController = TextEditingController(text: attribute.name);
    String selectedType = attribute.type;
    final hintController = TextEditingController(text: attribute.hint ?? '');
    List<String> options = provider.getAttributeOptions(attribute);
    String? nameError;
    String? optionsError;

    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) {
          return AlertDialog(
            title: const Text('编辑属性'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameController,
                    decoration: InputDecoration(
                      labelText: '属性名称',
                      errorText: nameError,
                    ),
                    autofocus: true,
                    onChanged: (value) {
                      if (nameError != null) {
                        setState(() {
                          nameError = null;
                        });
                      }
                    },
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  DropdownButtonFormField<String>(
                    value: selectedType,
                    decoration: const InputDecoration(labelText: '类型'),
                    items: const [
                      DropdownMenuItem(value: 'text', child: Text('文本')),
                      DropdownMenuItem(value: 'number', child: Text('数字')),
                      DropdownMenuItem(value: 'date', child: Text('日期')),
                      DropdownMenuItem(value: 'select', child: Text('单选')),
                      DropdownMenuItem(value: 'multi_select', child: Text('多选')),
                      DropdownMenuItem(value: 'duration', child: Text('时长')),
                      DropdownMenuItem(value: 'link', child: Text('链接')),
                    ],
                    onChanged: (value) {
                      setState(() {
                        selectedType = value!;
                        if (selectedType != 'select' && selectedType != 'multi_select' && selectedType != 'duration') {
                          options = [];
                          optionsError = null;
                        }
                      });
                    },
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  TextField(
                    controller: hintController,
                    decoration: const InputDecoration(labelText: '提示文字'),
                  ),
                  if (selectedType == 'select' || selectedType == 'multi_select') ...[
                    const SizedBox(height: AppSpacing.lg),
                    _buildOptionsEditor(
                      context: context,
                      options: options,
                      label: '选项（至少1个）',
                      onChanged: (newOptions) {
                        setState(() {
                          options = newOptions;
                          optionsError = null;
                        });
                      },
                    ),
                    if (optionsError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.sm),
                        child: Text(optionsError!, style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.error)),
                      ),
                  ],
                  if (selectedType == 'duration') ...[
                    const SizedBox(height: AppSpacing.lg),
                    _buildOptionsEditor(
                      context: context,
                      options: options,
                      label: '单位（至少1个）',
                      onChanged: (newOptions) {
                        setState(() {
                          options = newOptions;
                          optionsError = null;
                        });
                      },
                    ),
                    if (optionsError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.sm),
                        child: Text(optionsError!, style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.error)),
                      ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () async {
                  final name = nameController.text.trim();
                  if (name.isEmpty) {
                    setState(() {
                      nameError = '请输入属性名称';
                    });
                    return;
                  }

                  if (name != attribute.name && await provider.isAttributeNameExists(name, excludeId: attribute.id)) {
                    setState(() {
                      nameError = '该属性名称已存在';
                    });
                    return;
                  }

                  if ((selectedType == 'select' || selectedType == 'multi_select' || selectedType == 'duration') && options.isEmpty) {
                    setState(() {
                      optionsError = selectedType == 'duration' ? '请至少添加1个单位' : '请至少添加1个选项';
                    });
                    return;
                  }

                  await provider.updateAttribute(
                    attribute,
                    name: name,
                    type: selectedType,
                    hint: hintController.text.isNotEmpty ? hintController.text : null,
                    options: (selectedType == 'select' || selectedType == 'multi_select' || selectedType == 'duration') ? options : null,
                    required: false,
                  );

                  if (dialogContext.mounted) {
                    Navigator.pop(dialogContext);
                  }
                },
                child: const Text('保存'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _confirmDeleteAttribute(BuildContext context, AttributeProvider provider, Attribute attribute) {
    // v1.15.0 S4：属性影响数改服务端权威 count（item_attributes 表 distinct 物品数）。
    // v1.14.0 F5 曾用 (i.customAttributes ?? '').contains(attribute.name)——但该字段存
    // NestBack 'warranty' 标记/模板 JSON（key=attribute_id），不是属性值，恒为 0 是错的。
    final affected = attribute.usedCount;
    showActionConfirmDialog(
      context: context,
      title: '删除属性',
      message: '确定要删除"${attribute.name}"吗？\n\n'
          '当前有 $affected 件物品带有此属性记录，删除后这些记录将一并移除；'
          '属性定义删除不可撤销。',
      confirmLabel: '删除',
      danger: true,
    ).then((confirmed) {
      if (confirmed == true) provider.deleteAttribute(attribute);
    });
  }
}
