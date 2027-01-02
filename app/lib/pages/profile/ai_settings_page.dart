import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models/models.dart';
import '../../providers/ai_provider.dart';
import '../../providers/family_ai_provider.dart';
import 'ai_provider_detail_page.dart';
import 'ai_provider_edit_page.dart';
import 'family_ai_card.dart';
import '../../theme/app_text.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_motion.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/model_dropdown_item.dart';
import '../../../theme/data_palette.dart';
import '../../theme/app_icon_size.dart';

/// AI 设置页（v1.11.2 改动二 / 改动五：三段重排 + 候选链显式化 + 整体美化）。
///
/// 顺序：**① 本机 AI（源）→ ② 家庭公用 AI（独立卡，无段头）→ ③ 启用线路
/// → ④ 候选链**——资源 → 约束 → 编排。
///
/// v1.11.4 B 批：移除家庭段头（② 家庭公用 AI）——家庭卡与本机卡/线路卡/候选链卡
/// 同级平铺，卡头自带「家庭」徽章与配置状态，不再需要外层页头；四段变三段，
/// 原 ③ 启用线路 → ②、原 ④ 候选链 → ③。
///
/// v1.11.6 批次一 · 改动 3：「从本机同步到家庭」按钮从本页两段之间移入家庭卡顶部
/// （见 FamilyAiCard._buildSyncButton），本页不再持有 GlobalKey，也不再订阅 HouseProvider。
///
/// v1.11.2 批次Bfix：移除 `_buildLocalSection` 中未使用的 `scheme` 局部变量
/// （CI `flutter analyze --no-fatal-infos` 把 warning 视为致命，故必须清零）。
class AiSettingsPage extends StatefulWidget {
  const AiSettingsPage({super.key});

  @override
  State<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends State<AiSettingsPage> {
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
              // v1.11.2 改动五 5.2：页头标题 + 副标题
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('AI 设置', style: AppText.titleLarge(context)),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      '配置本机与家庭公用 AI，按顺序自动回落',
                      style: AppText.bodySmall(context)
                          .copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              // ① 本机 AI（源）
              _buildLocalSection(context, aiProvider),
              // v1.14.2 R11：cardTheme.margin 归零后补页面级卡缝（不动全局主题）
              const SizedBox(height: AppSpacing.sm),
              // 家庭公用 AI（v1.11.4 B 批：段头已移除，卡片直接平铺，卡头自带徽章）
              const FamilyAiCard(),
              const SizedBox(height: AppSpacing.sm),
              // ② 启用线路
              _buildLineSection(context, aiProvider),
              const SizedBox(height: AppSpacing.sm),
              // ③ 候选链（含失败自动换源）
              _buildChainSection(context, aiProvider),
            ],
          );
        },
      ),
    );
  }

  // ===== v1.11.2 改动五 5.2：四段统一页头（序号圆点 + 图标 chip + 标题 + 副标题 + 徽章） =====

  Widget _sectionHeader({
    required String number,
    required IconData icon,
    required String title,
    required String subtitle,
    Widget? badge,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            // v1.11.8 N-P3-1：序号圆点改 surfaceContainerLow（原来 primary
            // withValues(alpha:0.1) 是派生色未走 token，且 0.1 与全库
            // 0.08/0.12/0.15 并存割裂；契约 §3 分层统一容器色）。
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: Text(
            number,
            style: AppText.labelSmall(context).copyWith(color: scheme.primary),
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          // v1.11.8 N-P3-1：图标 18→20（契约图标 {20,24,64}，18 是 off-grid）。
          child: Icon(icon, size: AppIconSize.md, color: scheme.primary),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: AppText.titleSmall(context)),
              // v1.11.8 N-P3-1：2dp 间距改 AppSpacing.xs（4pt 栅格）。
              const SizedBox(height: AppSpacing.xs),
              Text(
                subtitle,
                style: AppText.bodySmall(context)
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        ?badge,
      ],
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
        style: AppText.labelSmall(context).copyWith(
              color: scheme.onSurfaceVariant,
            ),
      ),
    );
  }

  // ===== ① 本机 AI（大模型提供商 + 默认模型） =====

  Widget _buildLocalSection(BuildContext context, AiProviderProvider aiProvider) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionHeader(
              number: '①',
              icon: Icons.computer_outlined,
              title: '本机 AI',
              subtitle: '大模型提供商与默认模型 · 仅本设备生效',
              badge: _localScopeBadge(context),
            ),
            const Divider(height: AppSpacing.xl),
            _buildDefaultModelSection(context, aiProvider),
            const Divider(height: AppSpacing.xl),
            // 大模型提供商列表（自填 Key / 启用模型 / 排序 / 添加自定义）
            _buildProviderList(context, aiProvider),
          ],
        ),
      ),
    );
  }

  Widget _buildDefaultModelSection(BuildContext context, AiProviderProvider aiProvider) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '默认模型（未填写候选链时作为首选）',
          style: AppText.titleSmall(context),
        ),
        const SizedBox(height: AppSpacing.xs),
        // v1.11.5 A 批：补默认模型与候选链的关系说明（二者是不同层，避免误解）。
        Text(
          '仅当下方 AI 候选链留空时生效；填了候选链则完全按候选链顺序执行',
          style: AppText.bodySmall(context)
              .copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: AppSpacing.md),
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
                // v1.11.6 批次一 · 改动 1：单行 `模型名 (提供商)` + 类型角标
                // （02:15 拍板：默认聊天/识图下拉也要挂聊天 / 识图角标）。
                child: ModelDropdownItem(
                  name: model.name,
                  provider: providerName,
                  trailing: _typeChip(model.type),
                  minWidth: 260,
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

  Widget _buildProviderList(BuildContext context, AiProviderProvider aiProvider) {
    final providers = aiProvider.providers;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('大模型提供商', style: AppText.titleSmall(context)),
        const SizedBox(height: AppSpacing.sm),
        if (providers.isEmpty)
          EmptyStateView(
            expand: false,
            compact: true,
            icon: Icons.smart_toy_outlined,
            title: '暂无提供商',
            // v1.16 V1-5 §4.1 #14：补指路 message。
            message: '点下方添加提供商并填入 Key',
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
                        borderRadius: BorderRadius.circular(AppRadius.xs),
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
        const SizedBox(height: AppSpacing.md),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () => _addCustomProvider(context),
            icon: const Icon(Icons.add_outlined),
            label: const Text('添加自定义提供商'),
          ),
        ),
      ],
    );
  }

  // ===== ② 启用线路（v1.11.1 线路总开关） =====

  /// v1.11.1 多源回落设置（决策 4）：两组线路勾选（聊天 / 识图，各 本机+家庭）
  /// + 家庭识图耗额度提示。「失败自动换源」开关已归入第 ③ 段候选链卡（v1.11.2）。
  Widget _buildLineSection(BuildContext context, AiProviderProvider aiProvider) {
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
            child: Text(groupTitle, style: AppText.titleSmall(context)),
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
            _sectionHeader(
              number: '②',
              icon: Icons.alt_route,
              title: '启用线路',
              subtitle: '勾选候选链可使用的来源；未勾选的线路不出现在候选链里',
            ),
            const Divider(height: AppSpacing.xl),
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
            lineCheck(
              groupTitle: '识图线路',
              groupSubtitle: '控制识图页 / 表单识图 / 订单截图抽取的候选来源（共用同一条链）',
              useLocal: aiProvider.visionUseLocal,
              useFamily: aiProvider.visionUseFamily,
              onLocal: (v) => aiProvider.setVisionUseLocal(v),
              onFamily: (v) => aiProvider.setVisionUseFamily(v),
              isVision: true,
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              '提示：家庭公用线路（含家庭识图）经 NAS 中转，会消耗屋主配置的模型额度',
              style: bodySmall.copyWith(fontStyle: FontStyle.italic),
            ),
          ],
        ),
      ),
    );
  }

  // ===== ③ 候选链（v1.11.2 改动二 / 改动四 / 改动五） =====

  Widget _buildChainSection(BuildContext context, AiProviderProvider aiProvider) {
    final scheme = Theme.of(context).colorScheme;
    final bodySmall = AppText.bodySmall(context).copyWith(color: scheme.onSurfaceVariant);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionHeader(
              number: '③',
              icon: Icons.route,
              title: 'AI 候选链',
              // v1.11.5 A 批：「命中即停」前置，保留「列表即完整候选链」语义（复核稿精确措辞）。
              subtitle: '非空时按顺序逐个尝试、命中即停；列表即完整候选链，最多 3 项；'
                  '只显示已启用线路',
            ),
            const Divider(height: AppSpacing.xl),
            _buildChainCard(context, aiProvider, isChat: true, title: 'AI 候选链 · 聊天'),
            const SizedBox(height: AppSpacing.xl),
            _buildChainCard(context, aiProvider, isChat: false, title: 'AI 候选链 · 识图'),
            const Divider(height: AppSpacing.xl),
            SwitchListTile(
              value: aiProvider.fallbackEnabled,
              onChanged: (v) => aiProvider.setFallbackEnabled(v),
              title: const Text('失败自动换源'),
              subtitle: Text(
                aiProvider.fallbackEnabled
                    ? '某来源失败（网络 / 限流 / 解析失败）时自动尝试下一候选。'
                        '上游已返回 HTTP 200 但解析失败的「软失败」也会换源——那次的上游调用'
                        '可能已被计费，故单次请求最多产生 3 次计费'
                    : '已关闭：只跑首选来源，失败直接报错',
                style: bodySmall,
              ),
              contentPadding: EdgeInsets.zero,
            ),
          ],
        ),
      ),
    );
  }

  /// 单条候选链编辑卡（聊天 / 识图各一张）。
  ///
  /// v1.11.2 第四轮：按第 ② 段已启用线路过滤——未勾选线路不出现在线路下拉里、
  /// 其模型一并隐藏；已填的禁用线路项整行隐藏（不占 3 项槽，数据保留）。
  Widget _buildChainCard(
    BuildContext context,
    AiProviderProvider aiProvider,
    {required bool isChat, required String title}) {
    final scheme = Theme.of(context).colorScheme;
    final bodySmall = AppText.bodySmall(context).copyWith(color: scheme.onSurfaceVariant);
    final family = context.read<FamilyAiProvider>();

    final items = isChat ? aiProvider.chatCandidates : aiProvider.visionCandidates;
    final localOn = isChat ? aiProvider.chatUseLocal : aiProvider.visionUseLocal;
    final familyOn = isChat ? aiProvider.chatUseFamily : aiProvider.visionUseFamily;
    final anyLine = localOn || familyOn;

    // 仅渲染线路已启用的项（禁用线路项整行隐藏、不占槽，数据层保留）。
    final visible = <MapEntry<int, AiChainItem>>[
      for (var i = 0; i < items.length; i++)
        if (items[i].useFamily ? familyOn : localOn) MapEntry(i, items[i]),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: AppText.titleSmall(context)),
        const SizedBox(height: AppSpacing.sm),
        if (!anyLine)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
            child: Text(
              '请先在上方的启用线路中至少勾选一条',
              style: bodySmall.copyWith(color: scheme.error),
            ),
          )
        else
          Column(
            children: [
              for (var vi = 0; vi < visible.length; vi++)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: _buildChainRow(
                    context,
                    aiProvider,
                    family,
                    index: visible[vi].key,
                    item: visible[vi].value,
                    isChat: isChat,
                    order: vi + 1,
                    localOn: localOn,
                    familyOn: familyOn,
                  ),
                ),
              TextButton.icon(
                onPressed: items.length >= 3
                    ? null
                    : () => _addChainItem(context, aiProvider, family,
                        isChat: isChat, localOn: localOn, familyOn: familyOn),
                icon: const Icon(Icons.add, size: AppIconSize.sm),
                label: const Text('添加一项'),
              ),
            ],
          ),
        if (isChat)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Text(
              '识图模型既能识图也能聊天；聊天模型仅文本，遇图片会自动换源',
              style: bodySmall.copyWith(fontStyle: FontStyle.italic),
            ),
          ),
      ],
    );
  }

  /// 候选链单行：独立描边小卡——序号 + 线路下拉 + 模型下拉（带类型角标）+ 删除。
  Widget _buildChainRow(
    BuildContext context,
    AiProviderProvider aiProvider,
    FamilyAiProvider family, {
    required int index,
    required AiChainItem item,
    required bool isChat,
    required int order,
    required bool localOn,
    required bool familyOn,
  }) {
    final scheme = Theme.of(context).colorScheme;

    // 线路下拉：只列已启用线路。
    final lineOptions = <String>[
      if (localOn) 'local',
      if (familyOn) 'family',
    ];

    List<_ChainModelOption> modelOptions;
    if (item.useFamily) {
      final pool = isChat ? family.allModelIds : family.visionModelIds;
      modelOptions = pool
          .where((e) => e.isEnabled && family.isProviderUsable(e.providerId))
          .map((e) {
            // v1.11.6 批次一 · 改动 1：家庭线路也显示真实提供商名（服务端 ai-config
            // 本就下发 provider name，只是客户端此前未存），取不到时回退「家庭公用」。
            final realName = family.providerNameOf(e.providerId);
            return _ChainModelOption(
              modelId: e.modelId,
              label: e.name.isNotEmpty ? e.name : e.modelId,
              providerName: realName.isNotEmpty ? realName : '家庭公用',
              type: e.type,
            );
          })
          .toList();
    } else {
      final pool = isChat ? aiProvider.enabledModels : aiProvider.visionModels;
      modelOptions = pool.map((m) {
        final provider = aiProvider.getProvider(m.providerId);
        return _ChainModelOption(
          modelId: m.modelId,
          label: m.name,
          providerName: (provider?.name.split(' / ').first ?? ''),
          type: m.type,
        );
      }).toList();
    }
    // 当前项模型可能已失效（被删 / 禁用）→ 下拉回退到空值。
    final currentModelValid =
        modelOptions.any((o) => o.modelId == item.modelId);

    void save(List<AiChainItem> next) => isChat
        ? aiProvider.setChatCandidates(next)
        : aiProvider.setVisionCandidates(next);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: scheme.outlineVariant),
      ),
      // v1.11.5 A 批：候选链单行改两行——第一行 = 序号 + 线路下拉 + 删除（右侧），
      // 第二行 = 模型下拉独占一行（全宽 isExpanded），菜单宽度随按钮撑开，
      // 修复此前被线路下拉 + 删除按钮挤窄的问题。外层描边小卡保留。
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Text(
                  '$order',
                  style: AppText.labelSmall(context).copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              SizedBox(
                width: 92,
                child: DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: lineOptions.contains('family') && item.useFamily
                      ? 'family'
                      : 'local',
                  decoration: InputDecoration(
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                    contentPadding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                  ),
                  items: [
                    for (final line in lineOptions)
                      DropdownMenuItem(
                        value: line,
                        child: Text(line == 'family' ? '家庭' : '本机'),
                      ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    final next = List<AiChainItem>.of(
                        isChat ? aiProvider.chatCandidates : aiProvider.visionCandidates);
                    if (index >= next.length) return;
                    final useFamily = value == 'family';
                    final fallback = useFamily
                        ? (modelOptions.firstOrNull?.modelId ?? '')
                        : (isChat
                            ? (aiProvider.enabledModels.firstOrNull?.modelId ?? '')
                            : (aiProvider.visionModels.firstOrNull?.modelId ?? ''));
                    next[index] = AiChainItem(useFamily: useFamily, modelId: fallback);
                    save(next);
                  },
                ),
              ),
              const Spacer(),
              IconButton(
                onPressed: () {
                  final next = List<AiChainItem>.of(
                      isChat ? aiProvider.chatCandidates : aiProvider.visionCandidates);
                  if (index < next.length) next.removeAt(index);
                  save(next);
                },
                icon: const Icon(Icons.close, size: AppIconSize.sm),
                tooltip: '删除此项',
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          // 模型下拉独占一行（全宽），菜单宽度随按钮宽度撑开。
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: currentModelValid ? item.modelId : null,
            decoration: InputDecoration(
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
              contentPadding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm, vertical: AppSpacing.sm),
              hintText: '选择模型',
            ),
            items: [
              for (final o in modelOptions)
                DropdownMenuItem(
                  value: o.modelId,
                  // v1.11.6 批次一 · 改动 1：单行 `模型名 (提供商)` + 类型角标，
                  // 删掉原副标题（模型名此前出现两遍）；公共组件见
                  // widgets/model_dropdown_item.dart。
                  child: ModelDropdownItem(
                    name: o.label,
                    provider: o.providerName,
                    trailing: _typeChip(o.type),
                    minWidth: 260,
                  ),
                ),
            ],
            onChanged: (value) {
              if (value == null) return;
              final next = List<AiChainItem>.of(
                  isChat ? aiProvider.chatCandidates : aiProvider.visionCandidates);
              if (index >= next.length) return;
              next[index] =
                  AiChainItem(useFamily: item.useFamily, modelId: value);
              save(next);
            },
          ),
        ],
      ),
    );
  }

  /// 「添加一项」：默认线路 = 已启用线路中的第一条（本机优先）。
  void _addChainItem(BuildContext context, AiProviderProvider aiProvider,
      FamilyAiProvider family,
      {required bool isChat, required bool localOn, required bool familyOn}) {
    final useFamily = !localOn && familyOn;
    String modelId;
    if (useFamily) {
      final pool = isChat ? family.allModelIds : family.visionModelIds;
      final first = pool
          .where((e) => e.isEnabled && family.isProviderUsable(e.providerId))
          .firstOrNull;
      modelId = first?.modelId ?? '';
    } else {
      final pool = isChat ? aiProvider.enabledModels : aiProvider.visionModels;
      modelId = pool.firstOrNull?.modelId ?? '';
    }
    final next = List<AiChainItem>.of(
        isChat ? aiProvider.chatCandidates : aiProvider.visionCandidates);
    next.add(AiChainItem(useFamily: useFamily, modelId: modelId));
    (isChat ? aiProvider.setChatCandidates(next) : aiProvider.setVisionCandidates(next));
  }

  /// v1.11.2 改动四：类型角标（复用 ai_provider_detail_page 761-773 样式）。
  /// `vision` = 识图+文本（超集，primary），`chat` = 仅文本（primary）。
  /// v1.11.8 N-P3-7：识图角标原用 tertiary 越界（契约 §1.2 tertiary 仅
  /// 复制/拆分图标与标签）——统一 primary，两类型以文字区分。
  Widget _typeChip(String type) {
    final scheme = Theme.of(context).colorScheme;
    final isVision = type == 'vision';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: AppDataPalette.tintSubtle),
        borderRadius: BorderRadius.circular(AppRadius.xs),
      ),
      child: Text(
        isVision ? '识图' : '聊天',
        style: AppText.labelSmall(context).copyWith(color: scheme.primary),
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

/// v1.11.2 改动二 / 改动四：候选链模型下拉选项（显示 friendly name + 类型角标，
/// 提交真实 modelId）。
class _ChainModelOption {
  final String modelId;
  final String label;
  final String providerName;
  final String type;

  const _ChainModelOption({
    required this.modelId,
    required this.label,
    required this.providerName,
    required this.type,
  });
}
