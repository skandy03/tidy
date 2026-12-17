import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models/models.dart';
import '../../providers/ai_provider.dart';
import '../../widgets/app_section_title.dart';
import 'ai_provider_detail_page.dart';
import 'ai_provider_edit_page.dart';
import 'family_ai_card.dart';
import '../../theme/app_text.dart';
import '../../theme/app_spacing.dart';

class AiSettingsPage extends StatelessWidget {
  const AiSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI 设置'),
      ),
      body: Consumer<AiProviderProvider>(
        builder: (context, aiProvider, _) {
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            children: [
              // v1.9.4 I8：两小节明确作用域——家庭公用（服务端）vs 仅本机（设备）
              const AppSectionTitle(
                '家庭公用 AI',
                subtitle: '配置存于服务器 · 全家共享 · 屋主维护',
                first: true,
              ),
              const FamilyAiCard(),
              const AppSectionTitle(
                '本机 AI',
                subtitle: '仅本设备生效 · 识图录入与默认模型走这里，与家人互不影响',
              ),
              _buildDefaultModelSection(context, aiProvider),
              const SizedBox(height: AppSpacing.lg),
              _buildFallbackSection(context, aiProvider),
              const SizedBox(height: AppSpacing.lg),
              _buildProviderSection(context, aiProvider),
            ],
          );
        },
      ),
    );
  }

  /// v1.9.4 I8：本机作用域徽章（灰描边，与家庭卡 teal 徽章区分）
  Widget _localScopeBadge(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: AppSpacing.xs),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Text(
        '仅本机',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
      ),
    );
  }

  Widget _buildDefaultModelSection(BuildContext context, AiProviderProvider aiProvider) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.star,
                  size: 20,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  '默认模型',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const Spacer(),
                _localScopeBadge(context),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            _buildModelSelector(
              context,
              label: '默认聊天模型',
              models: aiProvider.chatModels,
              selectedModelId: aiProvider.defaultChatModelId,
              onChanged: (modelId) {
                if (modelId != null) {
                  aiProvider.setDefaultChatModelId(modelId);
                }
              },
              providers: aiProvider.providers,
            ),
            const SizedBox(height: AppSpacing.md),
            _buildModelSelector(
              context,
              label: '默认识图模型',
              models: aiProvider.visionModels,
              selectedModelId: aiProvider.defaultVisionModelId,
              onChanged: (modelId) {
                if (modelId != null) {
                  aiProvider.setDefaultVisionModelId(modelId);
                }
              },
              providers: aiProvider.providers,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildModelSelector(
    BuildContext context, {
    required String label,
    required List<AiModel> models,
    required String selectedModelId,
    required ValueChanged<String?> onChanged,
    required List<AiProvider> providers,
  }) {
    final hasSelection = selectedModelId.isNotEmpty && models.any((m) => m.id == selectedModelId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: AppSpacing.sm),
        DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: hasSelection ? selectedModelId : null,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            contentPadding: EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
            hintText: '未选择',
          ),
          // v1.9.4 I5：首项「未配置」哨兵——选中即清空默认模型（此前选过无法回退）
          items: [
            const DropdownMenuItem(value: '__none__', child: Text('未配置')),
            ...models.map((model) {
              final provider = providers.where((p) => p.id == model.providerId).firstOrNull;
              final providerName = provider?.name.split(' / ').first ?? '';
              return DropdownMenuItem(
                value: model.id,
                child: Text(
                  providerName.isNotEmpty ? '${model.name} ($providerName)' : model.name,
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                  softWrap: false,
                ),
              );
            }),
          ],
          onChanged: (value) {
            if (value == '__none__') {
              onChanged(''); // 哨兵 → 清空默认（setDefaultXxxModelId('') 内部已有此用法）
            } else if (value != null) {
              onChanged(value);
            }
          },
        ),
        if (models.isEmpty) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            '暂无可用模型，请先启用提供商和模型',
            style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ],
      ],
    );
  }

    /// v1.11.1 多源回落设置（决策 4）：两组线路勾选（聊天 / 识图，各 本机+家庭）
  /// + 一个全局「失败自动换源」Switch + 家庭识图耗额度提示。
  ///
  /// 语义见计划文档 §2.1：双勾=自动回落、单勾=严格线路、都不勾=该线路关闭；
  /// Switch 控制「是否允许尝试下一候选」，勾选控制「允许哪些线路」。
  Widget _buildFallbackSection(BuildContext context, AiProviderProvider aiProvider) {
    final scheme = Theme.of(context).colorScheme;
    final bodySmall = AppText.bodySmall(context).copyWith(color: scheme.onSurfaceVariant);

    Widget lineCheck({
      required String groupTitle,
      required String groupSubtitle,
      required bool useLocal,
      required bool useFamily,
      required ValueChanged<bool> onLocal,
      required ValueChanged<bool> onFamily,
      required bool isVision,
    }) {
      final noneChecked = !useLocal && !useFamily;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(0, AppSpacing.md, 0, AppSpacing.xs),
            child: Text(groupTitle, style: Theme.of(context).textTheme.titleSmall),
          ),
          if (groupSubtitle.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Text(groupSubtitle, style: bodySmall),
            ),
          CheckboxListTile(
            value: useLocal,
            onChanged: (v) => onLocal(v ?? false),
            title: const Text('本机 AI'),
            subtitle: Text('本设备自填 Key，直连模型服务商', style: bodySmall),
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
          ),
          CheckboxListTile(
            value: useFamily,
            onChanged: (v) => onFamily(v ?? false),
            title: const Text('家庭公用 AI'),
            subtitle: Text('经 NAS 服务端中转 · 全家共享 · 消耗屋主模型额度', style: bodySmall),
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
          ),
          if (noneChecked)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                isVision
                    ? '识图线路已关闭：识图页 / 表单识图 / 订单截图抽取均不发 AI 请求'
                    : '聊天线路已关闭：AI 聊天录入不发 AI 请求',
                style: bodySmall.copyWith(color: scheme.error),
              ),
            ),
        ],
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.alt_route, size: 20, color: scheme.primary),
                const SizedBox(width: AppSpacing.sm),
                Text('AI 多源回落', style: Theme.of(context).textTheme.titleMedium),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: AppSpacing.xs),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: Text('本机 + 家庭', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '识图失败可自动切换到备用来源；勾选只影响对应线路，两条链互不交叉',
              style: bodySmall,
            ),
            // 聊天线路组
            lineCheck(
              groupTitle: '聊天线路',
              groupSubtitle: '控制 AI 聊天录入的候选来源（含书籍封面「AI 描述录入」）',
              useLocal: aiProvider.chatUseLocal,
              useFamily: aiProvider.chatUseFamily,
              onLocal: (v) => aiProvider.setChatUseLocal(v),
              onFamily: (v) => aiProvider.setChatUseFamily(v),
              isVision: false,
            ),
            const Divider(height: AppSpacing.xl),
            // 识图线路组
            lineCheck(
              groupTitle: '识图线路',
              groupSubtitle: '控制识图页 / 表单识图 / 订单截图抽取的候选来源（共用同一条链）',
              useLocal: aiProvider.visionUseLocal,
              useFamily: aiProvider.visionUseFamily,
              onLocal: (v) => aiProvider.setVisionUseLocal(v),
              onFamily: (v) => aiProvider.setVisionUseFamily(v),
              isVision: true,
            ),
            const Divider(height: AppSpacing.xl),
            SwitchListTile(
              value: aiProvider.fallbackEnabled,
              onChanged: (v) => aiProvider.setFallbackEnabled(v),
              title: const Text('失败自动换源'),
              subtitle: Text(
                aiProvider.fallbackEnabled
                    ? '某来源失败（网络 / 限流 / 解析失败）时自动尝试下一候选'
                    : '已关闭：只跑首选来源，失败直接报错',
                style: bodySmall,
              ),
              contentPadding: EdgeInsets.zero,
            ),
            // 额度提示（两组共用一条；识图/聊天家庭线路都耗屋主额度）
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Text(
                '提示：家庭公用线路（含家庭识图）经 NAS 中转，会消耗屋主配置的模型额度',
                style: bodySmall.copyWith(fontStyle: FontStyle.italic),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProviderSection(BuildContext context, AiProviderProvider aiProvider) {
    final providers = aiProvider.providers;
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Row(
              children: [
                Icon(
                  Icons.dns_outlined,
                  size: 20,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  '大模型提供商',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const Spacer(),
                _localScopeBadge(context),
              ],
            ),
          ),
          if (providers.isEmpty)
            const Padding(
              padding: EdgeInsets.all(AppSpacing.lg),
              child: Text('暂无提供商'),
            )
          else
            ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: providers.length,
              onReorder: (oldIndex, newIndex) {
                aiProvider.reorderProviders(oldIndex, newIndex);
              },
              // v1.9.10 A5：拖拽视觉与 reorderItemProxy 对齐——去 elevation/黑阴影，
              // 改 surfaceContainerLow + 1dp outline；保留 scale 抬升手感。
              proxyDecorator: (child, index, animation) {
                return AnimatedBuilder(
                  animation: animation,
                  builder: (context, _) {
                    final animValue = Curves.easeInOut.transform(animation.value);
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
                final provider = providers[index];
                final modelCount = aiProvider.getModelsForProvider(provider.id).length;
                final enabledModelCount = aiProvider.getModelsForProvider(provider.id).where((m) => m.isEnabled).length;
                return ListTile(
                  key: ValueKey(provider.id),
                  leading: Icon(
                    provider.isEnabled ? Icons.cloud_outlined : Icons.cloud_off_outlined,
                    color: provider.isEnabled ? null : Theme.of(context).colorScheme.outline,
                  ),
                  title: Text(provider.name),
                  subtitle: Text(
                    provider.isEnabled
                        ? '$enabledModelCount/$modelCount 个模型可用'
                        : '已禁用',
                    style: AppText.bodyMedium(context).copyWith(color: provider.isEnabled ? null : Theme.of(context).colorScheme.outline),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 2),
                        decoration: BoxDecoration(
                          color: provider.isEnabled && provider.apiKey.isNotEmpty
                              ? Theme.of(context).colorScheme.primaryContainer
                              : Theme.of(context).colorScheme.outlineVariant,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          provider.isEnabled && provider.apiKey.isNotEmpty ? '已配置' : '未配置',
                          style: AppText.bodySmall(context).copyWith(color: provider.isEnabled && provider.apiKey.isNotEmpty
                                ? Theme.of(context).colorScheme.onPrimaryContainer
                                : null),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      ReorderableDragStartListener(
                        index: index,
                        child: Icon(Icons.drag_handle_outlined, color: Theme.of(context).colorScheme.outline),
                      ),
                    ],
                  ),
                  onTap: () => _showProviderDetail(context, provider.id),
                );
              },
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.sm),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _addCustomProvider(context),
                icon: const Icon(Icons.add_outlined),
                label: const Text('添加自定义提供商'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showProviderDetail(BuildContext context, String providerId) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => AiProviderDetailPage(providerId: providerId),
      ),
    );
  }

  void _addCustomProvider(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const AiProviderEditPage(),
      ),
    );
  }
}
