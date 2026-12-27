import '../models/models.dart';
import '../providers/ai_provider.dart';
import '../providers/family_ai_provider.dart';
import 'ai_gateway.dart';

/// 回落候选链的任务类型（v1.11.1，决策 4）。
///
/// - [chat]：聊天线路（AI 聊天录入）——候选池含 vision 型模型（§3.2a）；
/// - [vision]：识图线路（识图页 + 表单内识图 + 订单截图抽取共用）。
enum AiCandidateTask { chat, vision }

/// 回落候选链组装器（v1.11.1）。
///
/// 职责：读「聊天线路 / 识图线路」勾选状态（[AiProviderProvider] 新增的
/// `chatAllowedSources` / `visionAllowedSources`）+ 本机模型池 + 家庭脱敏模型列表，
/// 产出 `(provider, modelId, type)` 候选（[AiCandidate]）。
///
/// 顺序固定为 **本机 → 家庭**（内置档当前无 Key、恒空；[includeBuiltIn] 为将来钩子）。
/// 段内默认模型排第一，其余按 provider/model `sort_order` 顺延、去重。
/// 两条链互不交叉：聊天勾选只影响 chat 链，识图勾选只影响 vision 链。
/// 结果按 §3.4 截断到最多 [_maxChain] 项（决策 3：主 + 2 备）。
///
/// **vision 链被三个消费方共用**：识图页、录入表单内识图、订单截图抽取拿到
/// 同一个候选列表（仅 prompt / max_tokens / 解析器不同，见 §3.0 / §3.3）。
class AiCandidateChain {
  AiCandidateChain._();

  /// 决策 3：候选链整体最多 3 项（主 + 2 备），按组装顺序截断。
  static const int _maxChain = 3;

  /// 候选链为空的提示原因（坑 D：单勾严格模式指明具体原因，不笼统报「请先配置 Key」）。
  ///
  /// 供四个调用点（识图页 / 表单识图 / 聊天页 / 订单抽取）在 `build()` 返回空时
  /// 弹提示复用，保证文案口径一致。
  static String emptyReason({
    required AiCandidateTask task,
    required AiProviderProvider ai,
    required FamilyAiProvider family,
  }) {
    final isChat = task == AiCandidateTask.chat;
    final lineName = isChat ? '聊天' : '识图';
    final sources = isChat ? ai.chatAllowedSources : ai.visionAllowedSources;
    if (sources.isEmpty) {
      return '未启用$lineName线路（请在 AI 设置中勾选至少一条线路）';
    }
    // v1.11.2 改动二 (b)：显式链非空但逐项被线路关闭 / 模型失效 → 不回落旧逻辑，
    // 指明用户已显式配置过（区别于旧逻辑的「池为空」判断）。
    final chain = isChat ? ai.chatCandidates : ai.visionCandidates;
    if (chain.isNotEmpty) {
      return '$lineName候选链已配置，但候选项均被线路关闭或模型失效，请在 AI 设置重新配置';
    }
    // 本机是否有可用模型（enabledModels / visionModels 已含「provider 有 Key」过滤）。
    final localPool = isChat ? ai.enabledModels : ai.visionModels;
    final localHas = localPool.isNotEmpty;
    // 家庭是否有可用模型（候选过滤：is_enabled + provider usable）。
    final familyPool = isChat ? family.allModelIds : family.visionModelIds;
    final familyHas = familyPool
        .any((e) => e.isEnabled && family.isProviderUsable(e.providerId));

    final onlyLocal = sources.contains('local') && !sources.contains('family');
    final onlyFamily = !sources.contains('local') && sources.contains('family');
    if (onlyLocal) {
      return localHas
          ? '本机线路暂无可用的候选'
          : '$lineName线路已启用本机，但本机未配置可用的模型（请到 AI 设置配置自填 Key）';
    }
    if (onlyFamily) {
      return familyHas
          ? '家庭线路暂无可用的候选'
          : '$lineName线路已启用家庭，但家庭公用 AI 暂不可用（请到 AI 设置检查家庭线路）';
    }
    if (localHas || familyHas) return '所选线路暂无可用的候选';
    return '本机与家庭均未配置可用的模型';
  }

  /// 组装候选链。
  ///
  /// 都不勾（对应线路集合为空）→ 返回空列表，调用方提示「未启用 AI 线路」。
  ///
  /// v1.11.2 改动二：显式链（[AiProviderProvider.chatCandidates] /
  /// [AiProviderProvider.visionCandidates]）**非空时逐项构造**（按用户填的顺序）；
  /// **空链回退旧逻辑**（默认模型打头 + 其余自动顺延），升级后 AI 不失效。
  static List<AiCandidate> build({
    required AiCandidateTask task,
    required AiProviderProvider aiProvider,
    required FamilyAiProvider family,
    bool includeBuiltIn = false,
  }) {
    final isChat = task == AiCandidateTask.chat;
    final sources =
        isChat ? aiProvider.chatAllowedSources : aiProvider.visionAllowedSources;
    if (sources.isEmpty) return const [];

    // v1.11.2 改动二：显式候选链（非空 = 用户已自填，顺序即优先级）。
    final explicit = isChat ? aiProvider.chatCandidates : aiProvider.visionCandidates;
    if (explicit.isNotEmpty) {
      return _buildExplicit(
        aiProvider: aiProvider,
        family: family,
        isChat: isChat,
        wantLocal: sources.contains('local'),
        wantFamily: sources.contains('family'),
        explicit: explicit,
      );
    }

    final wantLocal = sources.contains('local');
    final wantFamily = sources.contains('family');

    // 本机段：候选 provider 带自填 Key（enabledModels 已保证），AiGateway 走本机直连。
    final localCandidates =
        wantLocal ? _buildLocal(aiProvider, isChat) : const <AiCandidate>[];
    // 家庭段：轻量 proxy provider（apiKey 空）→ AiGateway 走 /api/ai/proxy。
    final familyCandidates =
        wantFamily ? _buildFamily(family, isChat) : const <AiCandidate>[];

    // 内置档：当前无内置 Key（§1.5），恒为空。includeBuiltIn 为将来钩子——
    // 真正恢复内置 Key 时，把「仅有内置 Key 的 provider 模型」在此追加
    // （候选 provider 带 builtInApiKey，postCompletion 内置分支天然兜底）。

    // 决策 3（§3.4）按组装顺序截断：`本机主 → 本机备 → 家庭主 → 家庭备 …` 取前 3 项。
    // 双勾时本机段只留「主 + 1 备」，把第 3 槽留给家庭主——否则本机模型 ≥3 时家庭段
    // 被整段挤出，跨线路回落不可达（§3.1「本机主 + 本机备 + 家庭主 = 3 项封顶」）。
    // 单勾时该线路独占 3 槽（仅本机最多 3 项本机候选；仅家庭同理）。
    final localPart = (wantLocal && wantFamily) ? localCandidates.take(2) : localCandidates;
    final candidates = <AiCandidate>[...localPart, ...familyCandidates];

    return candidates.take(_maxChain).toList();
  }

  /// v1.11.2 改动二：显式链逐项构造（按用户填的顺序；线路未勾 / 模型失效跳过；
  /// 同「线路 + modelId」去重；封顶 3 项）。
  static List<AiCandidate> _buildExplicit({
    required AiProviderProvider aiProvider,
    required FamilyAiProvider family,
    required bool isChat,
    required bool wantLocal,
    required bool wantFamily,
    required List<AiChainItem> explicit,
  }) {
    final candidates = <AiCandidate>[];
    final seen = <String>{};
    for (final item in explicit) {
      if (candidates.length >= _maxChain) break;
      if (item.useFamily) {
        if (!wantFamily) continue;
        if (!seen.add('family:${item.modelId}')) continue;
        final resolved = _resolveFamily(family, item.modelId, isChat);
        if (resolved != null) candidates.add(resolved);
      } else {
        if (!wantLocal) continue;
        if (!seen.add('local:${item.modelId}')) continue;
        final resolved = _resolveLocal(aiProvider, item.modelId, isChat);
        if (resolved != null) candidates.add(resolved);
      }
    }
    return candidates;
  }

  /// 显式链本机项解析：按 `modelId` 匹配本机模型，须模型启用 + provider 启用 +
  /// 有 Key；识图链还要求 `type == 'vision'`。解析失败（删除/禁用/不在池）→ null。
  static AiCandidate? _resolveLocal(AiProviderProvider ai, String modelId, bool isChat) {
    for (final m in ai.models) {
      if (m.modelId != modelId || !m.isEnabled) continue;
      if (!isChat && m.type != 'vision') continue;
      final provider = ai.getProvider(m.providerId);
      if (provider == null || !provider.isEnabled) continue;
      if (ai.getEffectiveApiKey(provider).isEmpty) continue;
      return AiCandidate(provider: provider, modelId: m.modelId, type: m.type);
    }
    return null;
  }

  /// 显式链家庭项解析：按 `modelId` 匹配家庭已下发条目，须条目启用 + provider 可用；
  /// 识图链还要求 `type == 'vision'`。解析失败 → null。
  static AiCandidate? _resolveFamily(FamilyAiProvider family, String modelId, bool isChat) {
    for (final e in family.allModelIds) {
      if (e.modelId != modelId || !e.isEnabled) continue;
      if (!isChat && e.type != 'vision') continue;
      if (!family.isProviderUsable(e.providerId)) continue;
      return AiCandidate(provider: _familyProxyProvider(), modelId: e.modelId, type: e.type);
    }
    return null;
  }

  /// 本机段候选：`enabledModels`（chat 链）/ `visionModels`（vision 链），
  /// 默认模型排第一，其余按原顺序（provider sort_order → model sort_order）去重。
  static List<AiCandidate> _buildLocal(AiProviderProvider ai, bool isChat) {
    final pool = isChat ? ai.enabledModels : ai.visionModels;
    final defaultId = isChat ? ai.defaultChatModelId : ai.defaultVisionModelId;

    final ordered = <AiModel>[];
    AiModel? def;
    for (final m in pool) {
      if (m.id == defaultId) {
        def = m;
        continue;
      }
      ordered.add(m);
    }
    final result = <AiModel>[];
    if (def != null) result.add(def);
    result.addAll(ordered);

    final seen = <String>{};
    return result
        .where((m) => seen.add(m.modelId) && ai.getProvider(m.providerId) != null)
        .map((m) => AiCandidate(
              provider: ai.getProvider(m.providerId)!,
              modelId: m.modelId,
              type: m.type,
            ))
        .toList();
  }

  /// 家庭段候选：`allModelIds`（chat 链，vision/chat 都纳入，§3.2a）/
  /// `visionModelIds`（vision 链）；过滤 `is_enabled` + provider 可用
  /// （has_key && is_enabled）；默认模型排第一，其余按 sort_order 去重。
  static List<AiCandidate> _buildFamily(FamilyAiProvider family, bool isChat) {
    final pool = isChat ? family.allModelIds : family.visionModelIds;
    final defaultId =
        isChat ? family.defaultChatModelId : family.defaultVisionModelId;

    final usable = pool
        .where((e) => e.isEnabled && family.isProviderUsable(e.providerId))
        .toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

    FamilyAiModelEntry? def;
    if (defaultId.isNotEmpty) {
      final idx = usable.indexWhere((e) => e.modelId == defaultId);
      if (idx >= 0) def = usable.removeAt(idx);
    }
    final result = <FamilyAiModelEntry>[];
    if (def != null) result.add(def);
    result.addAll(usable);

    final seen = <String>{};
    return result
        .where((e) => seen.add(e.modelId))
        .map((e) => AiCandidate(
              provider: _familyProxyProvider(),
              modelId: e.modelId,
              type: e.type,
            ))
        .toList();
  }

  /// v1.13.12 第 2 项：只读成员（viewer）在候选链含家庭公用线路时禁止使用。
  ///
  /// 家庭公用线路的 provider 由 [_familyProxyProvider] 构造（apiKey 为空，转发走
  /// `/api/ai/proxy`，服务端 403）；本机自填 Key 直连的候选 apiKey 非空，不受影响。
  static bool viewerBlockedByFamilyRoute(
    List<AiCandidate> candidates,
    String? role,
  ) {
    if (role != 'viewer') return false;
    return candidates.any((c) => c.provider.apiKey.isEmpty);
  }

  /// 家庭代理轻量 provider：apiKey 空 → [AiGateway] 走 `/api/ai/proxy`（Key 留服务端）。
  static AiProvider _familyProxyProvider() {
    final now = DateTime.now();
    return AiProvider(
      id: 'family-proxy',
      name: '家庭公用',
      apiBaseUrl: '',
      apiPath: '/chat/completions',
      apiKey: '',
      builtInApiKey: '',
      customHeaders: '{}',
      isBuiltIn: false,
      isEnabled: true,
      sortOrder: 0,
      createdAt: now,
      updatedAt: now,
    );
  }
}
