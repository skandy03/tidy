import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/item_provider.dart';
import '../../providers/house_provider.dart';
import '../../providers/tag_provider.dart';
import '../../models/models.dart';
import '../../theme/app_text.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/reorder_item_proxy.dart';
import '../../widgets/empty_state_view.dart';
import '../../theme/app_spacing.dart';
import '../../../theme/data_palette.dart';

class TagManagerPage extends StatefulWidget {
  const TagManagerPage({super.key});

  @override
  State<TagManagerPage> createState() => _TagManagerPageState();
}

class _TagManagerPageState extends State<TagManagerPage> {
  late Future<void> _loadFuture;

  @override
  void initState() {
    super.initState();
    _loadFuture = _loadData();
  }

  Future<void> _loadData() async {
    final houseProvider = context.read<HouseProvider>();
    final tagProvider = context.read<TagProvider>();
    final currentHouse = houseProvider.currentHouse;
    if (currentHouse != null) {
      await tagProvider.loadTags();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('标签管理'),
      ),
      body: FutureBuilder(
        future: _loadFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }

          return Consumer<TagProvider>(
            builder: (context, provider, _) {
              final tags = provider.tags;

              if (tags.isEmpty) {
                return EmptyStateView(
                  icon: Icons.label_outline,
                  title: '暂无标签',
                  actionLabel: '添加标签',
                  onAction: () => _showAddTagDialog(context),
                );
              }

              return ReorderableListView.builder(
                padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.lg,
                    AppSpacing.lg, AppSpacing.fabClearance),
                itemCount: tags.length,
                proxyDecorator: reorderItemProxy,
                itemBuilder: (context, index) {
                  final tag = tags[index];
                  return _buildTagCard(context, provider, tag);
                },
                onReorder: (oldIndex, newIndex) {
                  provider.reorderTags(oldIndex, newIndex);
                },
              );
            },
          );
        },
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: '添加标签',
        onPressed: () => _showAddTagDialog(context),
        child: const Icon(Icons.add_outlined),
      ),
    );
  }

  Widget _buildTagCard(BuildContext context, TagProvider provider, Tag tag) {
    return Card(
      key: ValueKey(tag.id),
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.sm),
        leading: _buildTagIcon(),
        title: Text(
          tag.name,
          style: AppText.titleMedium(context).copyWith(fontWeight: FontWeight.w500),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => _showEditTagDialog(context, provider, tag),
              tooltip: '编辑',
            ),
            IconButton(
              icon: Icon(Icons.delete_outlined, color: Theme.of(context).colorScheme.error),
              onPressed: () => _confirmDeleteTag(context, provider, tag),
              tooltip: '删除',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTagIcon() {
    return CircleAvatar(
      backgroundColor: Theme.of(context).colorScheme.primary.withValues(alpha: AppDataPalette.tintSoft), // alpha: 品牌色淡填充
      child: Icon(
        Icons.label_outlined,
        color: Theme.of(context).colorScheme.primary,
      ),
    );
  }

  void _showAddTagDialog(BuildContext context) {
    final provider = context.read<TagProvider>();
    final houseProvider = context.read<HouseProvider>();
    final currentHouse = houseProvider.currentHouse;
    if (currentHouse == null) return;

    final controller = TextEditingController();
    String? errorText;
    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('添加标签'),
          content: TextField(
            controller: controller,
            decoration: InputDecoration(
              labelText: '标签名称',
              hintText: '例如：易碎、常用',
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
                    errorText = '请输入标签名称';
                  });
                  return;
                }

                if (await provider.isTagNameExists(name)) {
                  setState(() {
                    errorText = '该标签名称已存在';
                  });
                  return;
                }

                await provider.addTag(houseId: currentHouse.id, name: name);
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

  void _showEditTagDialog(BuildContext context, TagProvider provider, Tag tag) {
    final controller = TextEditingController(text: tag.name);
    String? errorText;
    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('编辑标签'),
          content: TextField(
            controller: controller,
            decoration: InputDecoration(
              labelText: '标签名称',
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
                    errorText = '请输入标签名称';
                  });
                  return;
                }

                if (name != tag.name && await provider.isTagNameExists(name, excludeId: tag.id)) {
                  setState(() {
                    errorText = '该标签名称已存在';
                  });
                  return;
                }

                await provider.updateTag(tag, name);
                if (dialogContext.mounted) {
                  Navigator.pop(dialogContext);
                }
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDeleteTag(BuildContext context, TagProvider provider, Tag tag) {
    // v1.15.0 S4：影响数改按逗号拆分精确匹配（v1.14.0 F5 的 .contains 是子串匹配，
    // 「菜」会把「菜单」误计入；服务端 delete_tag 已按同口径精确清洗，此处对齐）。
    final affected = context.read<ItemProvider>().allItemsSnapshot
        .where((i) =>
            (i.tags ?? '')
                .split(',')
                .map((t) => t.trim())
                .any((t) => t == tag.name))
        .length;
    showActionConfirmDialog(
      context: context,
      title: '删除标签',
      message: '确定要删除"${tag.name}"吗？\n\n'
          '当前有 $affected 件物品带有此标签，删除后将从这些物品上移除；'
          '标签定义删除不可撤销。',
      confirmLabel: '删除',
      danger: true,
    ).then((confirmed) {
      if (confirmed == true) provider.deleteTag(tag);
    });
  }
}
