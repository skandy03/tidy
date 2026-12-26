import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../services/ai_gateway.dart';

/// 家庭脱敏模型条目（v1.11.1）。
///
/// 来自服务端 `/api/houses/{id}/ai-config` 的 `models[]`——该数组**原样下发**，
/// `model_id` / `provider_id` / `type` / `sort_order` / `is_enabled` 均为真实值
/// （只有 provider 的 `api_key` 会脱敏成占位串，`routers/ai.py:86-93`）。
/// 客户端据此即可拼出回落候选：`body.model` 用真实 [modelId]，服务端代理自动
/// 按 `provider_id` 注入对应 Key，Key 始终不下发。
class FamilyAiModelEntry {
  final String modelId;
  final String providerId;
  final String type; // 'vision' | 'chat'（服务端透传真实值）
  final int sortOrder;
  final bool isEnabled;

  /// v1.11.2 改动二：服务端本就下发的显示名（原客户端解析时丢弃）。
  /// 候选链下拉显示 friendly name 用；缺省为空串（回退显示 [modelId]）。
  final String name;

  const FamilyAiModelEntry({
    required this.modelId,
    required this.providerId,
    required this.type,
    required this.sortOrder,
    required this.isEnabled,
    this.name = '',
  });
}

/// 家庭公用 AI 的全局只读概览（v1.9.5 K1）。
///
/// 只保存脱敏字段——默认聊天/识图模型 ID、提供商与模型数量、是否有 Key。
/// **Key 只留服务端，永不下发，本 provider 也不触碰 Key。**
///
/// 与 [FamilyAiCard] 职责分离：FamilyAiCard 管「写」（编辑家庭配置），
/// 本 provider 管「全局只读概览」（供录入页 / 我的页 / 识图页等判断来源）。
/// 家庭配置保存后由 FamilyAiCard 调 [load] 刷新（K6）。
class FamilyAiProvider extends ChangeNotifier {
  final ApiClient _api;

  FamilyAiProvider(this._api);

  String _defaultChatModelId = '';
  String _defaultVisionModelId = '';
  int _providerCount = 0;
  int _modelCount = 0;
  bool _hasKey = false;
  bool _loaded = false;
  String? _error;
  // v1.13.7 第 8 项：家庭切换代次保护
  int _generation = 0;
  String? _loadedHouseId;
  int get loadGeneration => _generation;
  String? get loadedHouseId => _loadedHouseId;

  // v1.11.1：模型条目列表（含真实 type）+ 可用 provider id 集合（has_key && is_enabled）。
  List<FamilyAiModelEntry> _allModelIds = [];
  Set<String> _usableProviderIds = {};
  // v1.11.6 批次一 · 改动 1：provider id → 显示名（服务端 ai-config 已下发 name，
  // 脱敏只删 api_key 不删 name）。供 AI 候选链下拉显示真实提供商名用。
  Map<String, String> _providerNames = {};

  String get defaultChatModelId => _defaultChatModelId;
  String get defaultVisionModelId => _defaultVisionModelId;
  int get providerCount => _providerCount;
  int get modelCount => _modelCount;
  bool get hasKey => _hasKey;
  bool get loaded => _loaded;
  String? get error => _error;

  /// 全部可用模型条目（vision + chat 都含）——聊天候选链用（§3.2a：家庭 vision 也能看图）。
  List<FamilyAiModelEntry> get allModelIds => _allModelIds;

  /// 仅识图型模型条目——vision 候选链用。
  List<FamilyAiModelEntry> get visionModelIds =>
      _allModelIds.where((m) => m.type == 'vision').toList();

  /// 该家庭 provider 是否可用（有 Key 且启用）——候选过滤用。
  bool isProviderUsable(String providerId) => _usableProviderIds.contains(providerId);

  /// 家庭 provider 的真实显示名（v1.11.6 批次一 · 改动 1）；缺省回空串，由调用方回退。
  String providerNameOf(String providerId) => _providerNames[providerId] ?? '';

  /// 家庭聊天 AI 是否可用：服务端有 Key + 设了默认聊天模型。
  bool get chatConfigured => _hasKey && _defaultChatModelId.isNotEmpty;

  /// 家庭识图 AI 是否可用：服务端有 Key + 设了默认识图模型。
  bool get visionConfigured => _hasKey && _defaultVisionModelId.isNotEmpty;

  /// 拉取当前家庭的 AI 配置概览（复用 FamilyAiCard 的端点）。
  /// 无家庭 / 未登录 / 网络失败：清空为「未配置」并 quietly 失败，不抛给调用方。
  Future<void> load(String? houseId) async {
    final gen = ++_generation;
    _loadedHouseId = houseId;
    if (houseId == null || houseId.isEmpty || !_api.hasToken) {
      _reset();
      notifyListeners();
      return;
    }
    try {
      final data = await _api.get(
            '/api/houses/$houseId/ai-config', AiGateway.tzQuery)
          as Map<String, dynamic>;
      // v1.13.7 第 8 项：旧家庭响应晚到 → 丢弃
      if (gen != _generation || houseId != _loadedHouseId) return;
      final providers = (data['providers'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .toList();
      final models = data['models'] as List<dynamic>? ?? [];
      _defaultChatModelId = data['default_chat_model_id']?.toString() ?? '';
      _defaultVisionModelId = data['default_vision_model_id']?.toString() ?? '';
      _providerCount = providers.length;
      _modelCount = models.length;
      _hasKey = providers.any((p) => p['has_key'] == true);
      // v1.11.1：可用 provider（has_key && is_enabled）集合 + 模型条目列表。
      _usableProviderIds = providers
          .where((p) => p['has_key'] == true && p['is_enabled'] != false)
          .map((p) => p['id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet();
      // v1.11.6 批次一 · 改动 1：同批存 provider 显示名（拆分口径与本机一致：
      // `a / b` 取第一段并 trim），候选链下拉据此显示真实提供商名。
      _providerNames = {};
      for (final p in providers) {
        final pid = p['id']?.toString() ?? '';
        if (pid.isEmpty) continue;
        _providerNames[pid] =
            ((p['name']?.toString() ?? '').split(' / ').first).trim();
      }
      _allModelIds = models
          .whereType<Map<String, dynamic>>()
          .map((m) => FamilyAiModelEntry(
                modelId: m['model_id']?.toString() ?? '',
                providerId: m['provider_id']?.toString() ?? '',
                type: m['type']?.toString() ?? 'chat',
                sortOrder: (m['sort_order'] as num?)?.toInt() ?? 0,
                isEnabled: m['is_enabled'] != false,
                // v1.11.2 改动二：补读服务端下发但原客户端丢弃的显示名。
                name: m['name']?.toString() ?? '',
              ))
          .where((m) => m.modelId.isNotEmpty)
          .toList();
      _loaded = true;
      _error = null;
    } on ApiException catch (e) {
      if (gen != _generation || houseId != _loadedHouseId) return;
      _reset(error: e.message);
    } catch (_) {
      if (gen != _generation || houseId != _loadedHouseId) return;
      _reset(error: '读取家庭 AI 配置失败');
    }
    if (gen != _generation || houseId != _loadedHouseId) return;
    notifyListeners();
  }

  void _reset({String? error}) {
    _defaultChatModelId = '';
    _defaultVisionModelId = '';
    _providerCount = 0;
    _modelCount = 0;
    _hasKey = false;
    _loaded = true;
    _error = error;
    _allModelIds = [];
    _usableProviderIds = {};
    _providerNames = {};
  }

  /// 仅测试注入：绕过网络 load() 直接填充脱敏数据（家庭候选链组装单测用）。
  @visibleForTesting
  void debugSetFamilyData({
    List<FamilyAiModelEntry>? models,
    Set<String>? usableProviderIds,
    Map<String, String>? providerNames,
    String? defaultChatModelId,
    String? defaultVisionModelId,
  }) {
    _allModelIds = models ?? _allModelIds;
    _usableProviderIds = usableProviderIds ?? _usableProviderIds;
    _providerNames = providerNames ?? _providerNames;
    if (defaultChatModelId != null) _defaultChatModelId = defaultChatModelId;
    if (defaultVisionModelId != null) _defaultVisionModelId = defaultVisionModelId;
    _hasKey = true;
    _loaded = true;
    _error = null;
  }
}
