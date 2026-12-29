import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:provider/provider.dart';
import '../../utils/external_link.dart';
import '../../models/models.dart';
import '../../providers/ai_provider.dart';
import 'ai_model_edit_page.dart';
import '../../theme/app_text.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/slidable_action_button.dart';
import '../../widgets/empty_state_view.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_motion.dart';
import '../../../theme/data_palette.dart';
import '../../theme/app_icon_size.dart';

class AiProviderDetailPage extends StatefulWidget {
  final String providerId;

  const AiProviderDetailPage({super.key, required this.providerId});

  @override
  State<AiProviderDetailPage> createState() => _AiProviderDetailPageState();
}

class _AiProviderDetailPageState extends State<AiProviderDetailPage> {
  late TextEditingController _apiBaseUrlController;
  late TextEditingController _apiPathController;
  late TextEditingController _apiKeyController;
  bool _obscureApiKey = true;

  @override
  void initState() {
    super.initState();
    _apiBaseUrlController = TextEditingController();
    _apiPathController = TextEditingController();
    _apiKeyController = TextEditingController();
    // 延迟初始化 controller 的值
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final aiProvider = context.read<AiProviderProvider>();
      final provider = aiProvider.getProvider(widget.providerId);
      if (provider != null) {
        _apiBaseUrlController.text = provider.apiBaseUrl;
        _apiPathController.text = provider.apiPath;
        _apiKeyController.text = provider.apiKey;
        _obscureApiKey = provider.apiKey.isNotEmpty;
      }
    });
  }

  @override
  void dispose() {
    _apiBaseUrlController.dispose();
    _apiPathController.dispose();
    _apiKeyController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<AiProviderProvider>(
      builder: (context, aiProvider, _) {
        final provider = aiProvider.getProvider(widget.providerId);
        if (provider == null) {
          return const Scaffold(
            body: Center(child: Text('提供商不存在')),
          );
        }
        final models = aiProvider.getModelsForProvider(widget.providerId);

        return Scaffold(
          appBar: AppBar(
            title: Text(provider.name),
          ),
          body: ListView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            children: [
              _buildApiConfigCard(context, aiProvider, provider),
              const SizedBox(height: AppSpacing.md),
              _buildTestConnectionButton(context, aiProvider, provider, models),
              const SizedBox(height: AppSpacing.lg),
              _buildProviderInfoCard(context, provider),
              const SizedBox(height: AppSpacing.lg),
              _buildModelsCard(context, aiProvider, provider, models),
              if (!provider.isBuiltIn) ...[
                const SizedBox(height: AppSpacing.xl),
                _buildDeleteButton(context, aiProvider, provider),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildTestConnectionButton(BuildContext context, AiProviderProvider aiProvider, AiProvider provider, List<AiModel> models) {
    final canTest = provider.apiKey.isNotEmpty && models.isNotEmpty;
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: canTest ? () => _showTestConnectionDialog(context, aiProvider, provider, models) : null,
        icon: const Icon(Icons.wifi_tethering),
        label: const Text('测试连接'),
      ),
    );
  }

  void _showTestConnectionDialog(BuildContext context, AiProviderProvider aiProvider, AiProvider provider, List<AiModel> models) {
    AiModel? selectedModel;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('测试连接'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('选择一个模型进行测试：'),
              const SizedBox(height: AppSpacing.md),
              DropdownButtonFormField<String>(
                isExpanded: true,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  hintText: '选择模型',
                  contentPadding: EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
                ),
                items: models.map((m) => DropdownMenuItem(
                  value: m.id,
                  child: Text(
                    m.name,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    softWrap: false,
                  ),
                )).toList(),
                onChanged: (value) {
                  setDialogState(() {
                    selectedModel = models.firstWhere((m) => m.id == value);
                  });
                },
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: selectedModel == null ? null : () async {
                Navigator.pop(ctx);
                _runTestConnection(context, aiProvider, provider, selectedModel!);
              },
              child: const Text('测试'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _runTestConnection(BuildContext context, AiProviderProvider aiProvider, AiProvider provider, AiModel model) async {
    // 显示加载弹窗
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => const PopScope(
        canPop: false,
        child: Center(child: CircularProgressIndicator()),
      ),
    );

    final (success, message) = await aiProvider.testConnection(provider.id, model.modelId);

    // 关闭加载弹窗
    if (context.mounted) Navigator.pop(context);

    // 显示结果
    if (context.mounted) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Row(
            children: [
              Icon(
                success ? Icons.check_circle_outline : Icons.error_outline,
                color: success ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.error,
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(success ? '连接成功' : '连接失败'),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('模型：${model.name}'),
              const SizedBox(height: AppSpacing.xs),
              Text(message),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('确定')),
          ],
        ),
      );
    }
  }

  Widget _buildApiConfigCard(BuildContext context, AiProviderProvider aiProvider, AiProvider provider) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.api_outlined,
                  size: AppIconSize.md,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  'API 配置',
                  style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w600),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            TextField(
              controller: _apiBaseUrlController,
              decoration: const InputDecoration(
                labelText: 'API 地址',
                hintText: '如：https://api.siliconflow.cn/v1',
                border: OutlineInputBorder(),
              ),
              onChanged: (value) {
                aiProvider.updateProvider(provider.copyWith(
                  apiBaseUrl: value.trim(),
                  updatedAt: DateTime.now(),
                ));
              },
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _apiPathController,
              decoration: const InputDecoration(
                labelText: 'API 路径',
                hintText: '/chat/completions',
                border: OutlineInputBorder(),
                helperText: '拼接到 API 地址后的路径',
              ),
              onChanged: (value) {
                aiProvider.updateProvider(provider.copyWith(
                  apiPath: value.trim(),
                  updatedAt: DateTime.now(),
                ));
              },
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _apiKeyController,
              obscureText: _obscureApiKey,
              decoration: InputDecoration(
                labelText: 'API Key',
                hintText: aiProvider.hasBuiltInApiKey(provider)
                    ? '已内置 API Key，填写后将覆盖内置 Key'
                    : '输入 API Key',
                border: const OutlineInputBorder(),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: '显示或隐藏 API Key',
                      icon: Icon(_obscureApiKey ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: AppIconSize.md),
                      onPressed: () => setState(() => _obscureApiKey = !_obscureApiKey),
                    ),
                    if (_apiKeyController.text.isNotEmpty)
                      IconButton(
                        tooltip: '清空 API Key',
                        icon: const Icon(Icons.clear_outlined, size: AppIconSize.md),
                        onPressed: () {
                          _apiKeyController.clear();
                          aiProvider.updateProviderApiKey(provider.id, '');
                          setState(() {});
                        },
                      ),
                  ],
                ),
              ),
              onChanged: (value) {
                aiProvider.updateProviderApiKey(provider.id, value);
                setState(() {});
              },
            ),
            const SizedBox(height: AppSpacing.sm),
            if (aiProvider.hasBuiltInApiKey(provider))
              Row(
                children: [
                  Icon(Icons.verified, size: AppIconSize.badge, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(width: AppSpacing.xs),
                  Text(
                    '已内置 API Key',
                    style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.primary),
                  ),
                ],
              )
            else
              Text(
                'API Key 仅存储在本地，不会上传至任何服务器',
                style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            const SizedBox(height: AppSpacing.lg),
            _buildCustomHeadersSection(context, aiProvider, provider),
          ],
        ),
      ),
    );
  }

  Widget _buildCustomHeadersSection(BuildContext context, AiProviderProvider aiProvider, AiProvider provider) {
    Map<String, String> headers = {};
    try {
      final decoded = jsonDecode(provider.customHeaders) as Map<String, dynamic>;
      headers = decoded.map((k, v) => MapEntry(k, v.toString()));
    } catch (_) {}

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '自定义 Headers',
              style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            const Spacer(),
            TextButton.icon(
              onPressed: () => _addHeader(context, aiProvider, provider, headers),
              icon: const Icon(Icons.add_outlined, size: AppIconSize.xs),
              label: Text('添加', style: AppText.bodySmall(context)),
            ),
          ],
        ),
        if (headers.isEmpty)
          Text(
            '无自定义 Headers',
            style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
          )
        else
          ...headers.entries.map((entry) => Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.tertiaryContainer,
                    borderRadius: BorderRadius.circular(AppRadius.xs),
                  ),
                  child: Text(
                    entry.key,
                    style: AppText.labelSmall(context).copyWith(color: Theme.of(context).colorScheme.onTertiaryContainer),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    entry.value,
                    style: AppText.bodySmall(context),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                // v1.13.11 第 12 项（a11y）：视觉仍 28dp，命中区扩到 48×48
                // （沿用 search_filter / space_hierarchy 的 OverflowBox 方案）
                SizedBox(
                  width: 28,
                  height: 28,
                  child: OverflowBox(
                    minWidth: 48,
                    maxWidth: 48,
                    minHeight: 48,
                    maxHeight: 48,
                    child: IconButton(
                      tooltip: '编辑请求头',
                      icon: const Icon(Icons.edit_outlined, size: AppIconSize.xs),
                      onPressed: () => _editHeader(context, aiProvider, provider, headers, entry.key),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                    ),
                  ),
                ),
                SizedBox(
                  width: 28,
                  height: 28,
                  child: OverflowBox(
                    minWidth: 48,
                    maxWidth: 48,
                    minHeight: 48,
                    maxHeight: 48,
                    child: IconButton(
                      tooltip: '删除请求头',
                      icon: const Icon(Icons.close_outlined, size: AppIconSize.xs),
                      onPressed: () {
                        final newHeaders = Map<String, String>.from(headers);
                        newHeaders.remove(entry.key);
                        aiProvider.updateProvider(provider.copyWith(
                          customHeaders: jsonEncode(newHeaders),
                          updatedAt: DateTime.now(),
                        ));
                      },
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                    ),
                  ),
                ),
              ],
            ),
          )),
      ],
    );
  }

  void _addHeader(BuildContext context, AiProviderProvider aiProvider, AiProvider provider, Map<String, String> headers) {
    final keyController = TextEditingController();
    final valueController = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('添加 Header'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: keyController,
              decoration: const InputDecoration(
                labelText: 'Header 名称',
                hintText: '如：APP-Code',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: valueController,
              decoration: const InputDecoration(
                labelText: 'Header 值',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          TextButton(
            onPressed: () {
              if (keyController.text.trim().isEmpty) return;
              final newHeaders = Map<String, String>.from(headers);
              newHeaders[keyController.text.trim()] = valueController.text.trim();
              aiProvider.updateProvider(provider.copyWith(
                customHeaders: jsonEncode(newHeaders),
                updatedAt: DateTime.now(),
              ));
              Navigator.pop(ctx);
            },
            child: const Text('添加'),
          ),
        ],
      ),
    );
  }

  void _editHeader(BuildContext context, AiProviderProvider aiProvider, AiProvider provider, Map<String, String> headers, String key) {
    final keyController = TextEditingController(text: key);
    final valueController = TextEditingController(text: headers[key] ?? '');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('编辑 Header'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: keyController,
              decoration: const InputDecoration(
                labelText: 'Header 名称',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: valueController,
              decoration: const InputDecoration(
                labelText: 'Header 值',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          TextButton(
            onPressed: () {
              if (keyController.text.trim().isEmpty) return;
              final newHeaders = Map<String, String>.from(headers);
              newHeaders.remove(key);
              newHeaders[keyController.text.trim()] = valueController.text.trim();
              aiProvider.updateProvider(provider.copyWith(
                customHeaders: jsonEncode(newHeaders),
                updatedAt: DateTime.now(),
              ));
              Navigator.pop(ctx);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  Widget _buildProviderInfoCard(BuildContext context, AiProvider provider) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.info_outline,
                  size: AppIconSize.md,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  '提供商信息',
                  style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w600),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            _buildInfoRow(context, '调用地址', '${provider.apiBaseUrl.replaceAll(RegExp(r'/+$'), '')}${provider.apiPath}'),
            if (provider.rateLimit != null) ...[
              const SizedBox(height: AppSpacing.sm),
              _buildInfoRow(context, '速率限制', provider.rateLimit!),
            ],
            if (provider.freeQuota != null) ...[
              const SizedBox(height: AppSpacing.sm),
              _buildInfoRow(context, '免费额度', provider.freeQuota!),
            ],
            if (provider.registerUrl != null) ...[
              const SizedBox(height: AppSpacing.md),
              _buildRegisterUrlRow(context, provider.registerUrl!),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildInfoRow(BuildContext context, String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 72,
          child: Text(
            label,
            style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: AppText.bodySmall(context),
          ),
        ),
      ],
    );
  }

  Widget _buildRegisterUrlRow(BuildContext context, String url) {
    return InkWell(
      onTap: () async {
        // v1.13.13 第 5 项：统一走外链闸（协议白名单 + 公网禁明文）
        final reason = await openExternalUrl(url);
        if (reason != null && context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(reason)));
        }
      },
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 10),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.3), // alpha: 徽标浅底（设计值）
          borderRadius: BorderRadius.circular(AppRadius.sm),
          border: Border.all(
            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.3), // alpha: 徽标描边（设计值）
          ),
        ),
        child: Row(
          children: [
            Icon(
              Icons.open_in_new_outlined,
              size: AppIconSize.sm,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                '前往注册获取 API Key',
                style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w500),
              ),
            ),
            Icon(
              Icons.arrow_forward_ios_outlined,
              size: AppIconSize.badge,
              color: Theme.of(context).colorScheme.primary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildModelsCard(BuildContext context, AiProviderProvider aiProvider, AiProvider provider, List<AiModel> models) {
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Row(
              children: [
                Icon(
                  Icons.model_training_outlined,
                  size: AppIconSize.md,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  '模型列表',
                  style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                Text(
                  '${models.where((m) => m.isEnabled).length}/${models.length}',
                  style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          SwitchListTile(
            title: const Text('启用此提供商'),
            subtitle: Text(
              aiProvider.getEffectiveApiKey(provider).isEmpty
                  ? '请先填写 API Key 以启用'
                  : (provider.isEnabled ? '已启用' : '已禁用'),
            ),
            value: provider.isEnabled,
            onChanged: aiProvider.getEffectiveApiKey(provider).isEmpty
                ? null
                : (value) {
                    aiProvider.toggleProviderEnabled(provider.id, value);
                  },
          ),
          const Divider(height: 1),
          if (models.isEmpty)
            // v1.7.25 P2-14：expand:false 卡片在 start 对齐的 Column 里贴左，
            // 包 Center 让其水平居中（不动 EmptyStateView 共享组件默认行为）。
            Center(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: EmptyStateView(
                  expand: false,
                  compact: true,
                  icon: Icons.smart_toy_outlined,
                  title: '暂无模型',
                  message: '点击下方按钮添加该提供商的模型',
                ),
              ),
            )
          else
            SlidableAutoCloseBehavior(
              child: ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: models.length,
              onReorder: (oldIndex, newIndex) {
                aiProvider.reorderModels(provider.id, oldIndex, newIndex);
              },
              // v1.9.10 A5：拖拽视觉与 reorderItemProxy 对齐——去 elevation/黑阴影，
              // 改 surfaceContainerLow + 1dp outline；保留 scale 抬升手感。
              proxyDecorator: (child, index, animation) {
                return AnimatedBuilder(
                  animation: animation,
                  builder: (context, _) {
                    final animValue = AppMotion.curve(context).transform(animation.value);
                    final scheme = Theme.of(context).colorScheme;
                    return Transform.scale(
                      scale: 1.0 + animValue * 0.02,
                      child: Material(
                        elevation: 0,
                        shadowColor: Colors.transparent,
                        color: scheme.surfaceContainerLow,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                          side: BorderSide(color: scheme.outline, width: 1),
                        ),
                        child: child,
                      ),
                    );
                  },
                );
              },
              itemBuilder: (context, index) {
                final model = models[index];
                return _buildModelTile(context, aiProvider, model, index);
              },
            ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.sm),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _addModel(context, provider.id),
                icon: const Icon(Icons.add_outlined),
                label: const Text('添加模型'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModelTile(BuildContext context, AiProviderProvider aiProvider, AiModel model, int index) {
    final colorScheme = Theme.of(context).colorScheme;
    // §4.9 规范化：动作按钮与首页物品卡同一套（SlidableActionButton，圆角 12，
    // 编辑 = primaryContainer / 删除 = error + onError），ClipRRect 裁掉色块
    // 溢出卡片圆角的部分。
    // key 必须在 ReorderableListView 条目的根节点上（v1.6.0 包 ClipRRect 时
    // 把 key 留在了内层 Slidable，根节点缺 key → release 下列表渲染成灰块）
    return ClipRRect(
      key: ValueKey(model.id),
      borderRadius: BorderRadius.circular(AppRadius.md),
      // 左滑互斥：划开任一条目时自动关闭其他条目（列表外层的
      // SlidableAutoCloseBehavior + 同 groupTag 分组调度）。
      // 条目根节点保持 ClipRRect 持有 key，避免 ReorderableListView 灰块复发
      child: Slidable(
        key: ValueKey('slidable_${model.id}'),
        groupTag: 'ai_model_list',
        endActionPane: ActionPane(
          motion: const ScrollMotion(),
          // 恒定映射（§4.9）：2 个动作固定 0.32
          extentRatio: 0.32,
          children: [
            SlidableActionButton(
              onPressed: (ctx) => _editModel(ctx, model),
              backgroundColor: colorScheme.primaryContainer,
              foregroundColor: colorScheme.onPrimaryContainer,
              semanticsLabel: '编辑模型',
              icon: Icons.edit_outlined,
              label: '编辑',
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            SlidableActionButton(
              onPressed: (ctx) =>
                  _confirmDeleteModel(ctx, aiProvider, model),
              backgroundColor: colorScheme.error,
              foregroundColor: colorScheme.onError,
              semanticsLabel: '删除模型，需要二次确认',
              icon: Icons.delete_outline,
              label: '删除',
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
          ],
        ),
        child: ListTile(
          dense: true,
        title: Text(
          model.name,
          style: AppText.bodySmall(context).copyWith(color: model.isEnabled ? null : Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: model.type == 'vision'
                    ? Theme.of(context).colorScheme.tertiary.withValues(alpha: AppDataPalette.tintSubtle) // alpha: 动态色淡填充
                    : Theme.of(context).colorScheme.primary.withValues(alpha: AppDataPalette.tintSubtle), // alpha: 动态色淡填充
                borderRadius: BorderRadius.circular(AppRadius.xs),
              ),
              child: Text(
                model.type == 'vision' ? '识图' : '聊天',
                style: AppText.labelSmall(context).copyWith(color: model.type == 'vision' ? Theme.of(context).colorScheme.tertiary : Theme.of(context).colorScheme.primary),
              ),
            ),
            Switch(
              value: model.isEnabled,
              onChanged: (value) {
                aiProvider.toggleModelEnabled(model.id, value);
              },
            ),
            ReorderableDragStartListener(
              index: index,
              child: Icon(Icons.drag_handle_outlined, size: AppIconSize.sm, color: Theme.of(context).colorScheme.outline),
            ),
          ],
        ),
        ),
      ),
    );
  }

  Widget _buildDeleteButton(BuildContext context, AiProviderProvider aiProvider, AiProvider provider) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: () => _confirmDeleteProvider(context, aiProvider, provider),
        icon: Icon(Icons.delete_outline, color: Theme.of(context).colorScheme.error),
        label: Text('删除此提供商', style: AppText.bodyMedium(context).copyWith(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.w500)),
        style: OutlinedButton.styleFrom(
          side: BorderSide(color: Theme.of(context).colorScheme.error),
        ),
      ),
    );
  }

  void _addModel(BuildContext context, String providerId) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => AiModelEditPage(providerId: providerId),
      ),
    );
  }

  void _editModel(BuildContext context, AiModel model) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => AiModelEditPage(providerId: model.providerId, model: model),
      ),
    );
  }

  void _confirmDeleteModel(BuildContext context, AiProviderProvider aiProvider, AiModel model) {
    // v1.8.2 D：收敛共享危险确认
    showActionConfirmDialog(
      context: context,
      title: '删除模型',
      message: '确定要删除模型「${model.name}」吗？',
      confirmLabel: '删除',
      danger: true,
    ).then((confirmed) {
      if (confirmed == true) aiProvider.deleteModel(model.id);
    });
  }

  void _confirmDeleteProvider(BuildContext context, AiProviderProvider aiProvider, AiProvider provider) {
    // v1.8.2 D：收敛共享危险确认
    showActionConfirmDialog(
      context: context,
      title: '删除提供商',
      message: '确定要删除提供商「${provider.name}」及其所有模型吗？此操作不可撤销。',
      confirmLabel: '删除',
      danger: true,
    ).then((confirmed) {
      if (confirmed != true) return;
      aiProvider.deleteProvider(provider.id);
      if (!mounted) return;
      Navigator.pop(this.context); // 返回上一页
    });
  }
}
