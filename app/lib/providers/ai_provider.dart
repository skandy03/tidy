import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../models/models.dart';
import '../providers/family_ai_provider.dart';
import '../services/prefs_store.dart';

/// AI 供应商推理请求超时（LLM 生成慢，长于普通 API——与 ApiClient 的家服务端 20s 口径是两回事）。
const Duration aiInferenceTimeout = Duration(seconds: 60);

/// AI 供应商轻量探测超时（模型列表 / 连接测试）。
const Duration aiProbeTimeout = Duration(seconds: 30);

/// v1.11.2 改动二：显式候选链的一项——线路（`useFamily`）+ 真实 modelId。
///
/// 落盘串为 `local:<modelId>` / `family:<modelId>`（[encode] / [decode]）。
/// [decode] 对脏数据返回 null，调用方跳过该项（计划文档 2.2「解析容错」）。
class AiChainItem {
  /// true = 家庭公用线路（走 `/api/ai/proxy`），false = 本机直连。
  final bool useFamily;

  /// 真实 modelId（本机项 = `AiModel.modelId`；家庭项 = 服务端下发的 model_id）。
  final String modelId;

  const AiChainItem({required this.useFamily, required this.modelId});

  String encode() => useFamily ? 'family:$modelId' : 'local:$modelId';

  /// 解析落盘串；无合法前缀 / 缺 modelId → null（脏项跳过）。
  static AiChainItem? decode(String raw) {
    final sep = raw.indexOf(':');
    if (sep <= 0) return null;
    final line = raw.substring(0, sep).trim();
    final id = raw.substring(sep + 1).trim();
    if (id.isEmpty) return null;
    if (line == 'family') return AiChainItem(useFamily: true, modelId: id);
    if (line == 'local') return AiChainItem(useFamily: false, modelId: id);
    return null;
  }
}

class AiProviderProvider extends ChangeNotifier {
  final PrefsStore _prefs;

  /// v1.9.5 K1/K2：家庭公用 AI 只读概览（本机优先、家庭回退）。
  /// 用 attach 而非构造参数注入，避免改动构造签名波及所有调用点。
  FamilyAiProvider? _family;
  void attachFamily(FamilyAiProvider family) {
    _family = family;
    // 家庭配置刷新时，本机 provider 也跟着 notify，让 select/watch 本 provider 的页面重建
    family.addListener(notifyListeners);
  }

  static const _uuid = Uuid();

  static const String _keyDefaultChatModelId = 'default_chat_model_id';
  static const String _keyDefaultVisionModelId = 'default_vision_model_id';

  // v1.11.1：线路勾选（决策 4）+ 全局「失败自动换源」开关（均默认 true）。
  static const String _keyChatUseLocal = 'ai_chat_use_local';
  static const String _keyChatUseFamily = 'ai_chat_use_family';
  static const String _keyVisionUseLocal = 'ai_vision_use_local';
  static const String _keyVisionUseFamily = 'ai_vision_use_family';
  static const String _keyFallbackEnabled = 'ai_fallback_enabled';
  // v1.11.2 改动二：显式候选链（JSON 字符串，列表项为 `local:`/`family:` 串）。
  static const String _keyChatCandidates = 'ai_chat_candidates';
  static const String _keyVisionCandidates = 'ai_vision_candidates';

  List<AiProvider> _providers = [];
  List<AiModel> _models = [];
  String _defaultChatModelId = '';
  String _defaultVisionModelId = '';
  bool _chatUseLocal = true;
  bool _chatUseFamily = true;
  bool _visionUseLocal = true;
  bool _visionUseFamily = true;
  bool _fallbackEnabled = true;
  // v1.11.2 改动二：聊天 / 识图各一张显式候选链（最多 3 项，默认空 = 沿用旧逻辑）。
  List<AiChainItem> _chatCandidates = [];
  List<AiChainItem> _visionCandidates = [];

  List<AiProvider> get providers => _providers;
  List<AiModel> get models => _models;
  String get defaultChatModelId => _defaultChatModelId;
  String get defaultVisionModelId => _defaultVisionModelId;

  // ===== v1.11.1：线路勾选与回落开关 =====
  /// 聊天线路是否允许本机直连。
  bool get chatUseLocal => _chatUseLocal;
  /// 聊天线路是否允许家庭代理。
  bool get chatUseFamily => _chatUseFamily;
  /// 识图线路（含订单抽取）是否允许本机直连。
  bool get visionUseLocal => _visionUseLocal;
  /// 识图线路（含订单抽取）是否允许家庭代理。
  bool get visionUseFamily => _visionUseFamily;
  /// 全局：失败后是否允许尝试下一候选（决策 4 / §3.0）。
  bool get fallbackEnabled => _fallbackEnabled;

  /// v1.11.2 改动二：聊天 / 识图显式候选链（只读；编辑走 [setChatCandidates] 等）。
  List<AiChainItem> get chatCandidates => List.unmodifiable(_chatCandidates);
  List<AiChainItem> get visionCandidates => List.unmodifiable(_visionCandidates);

  /// v1.11.2 改动二：设置聊天候选链（持久化）。
  Future<void> setChatCandidates(List<AiChainItem> items) async {
    _chatCandidates = List.of(items);
    await _saveChainSettings();
    notifyListeners();
  }

  /// v1.11.2 改动二：设置识图候选链（持久化）。
  Future<void> setVisionCandidates(List<AiChainItem> items) async {
    _visionCandidates = List.of(items);
    await _saveChainSettings();
    notifyListeners();
  }

  Future<void> _saveChainSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyChatCandidates,
        jsonEncode(_chatCandidates.map((e) => e.encode()).toList()));
    await prefs.setString(_keyVisionCandidates,
        jsonEncode(_visionCandidates.map((e) => e.encode()).toList()));
  }

  /// v1.11.2 改动二：从 prefs 读链（解析容错——脏项跳过、不整链失效）。
  List<AiChainItem> _decodeChain(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      final result = <AiChainItem>[];
      for (final e in list) {
        if (e is! String) continue;
        final item = AiChainItem.decode(e);
        if (item == null) {
          debugPrint('v1.11.2: 候选链脏数据项已跳过: $e');
          continue;
        }
        result.add(item);
      }
      return result;
    } catch (e) {
      debugPrint('v1.11.2: 候选链 JSON 解析失败，回退空链: $e');
      return const [];
    }
  }

  /// v1.11.2 改动三：入口徽章按候选链线路构成（空链沿用旧标签口径）。
  String get chatSourceBadge => _chainSourceBadge(
      _chatCandidates, _chatUseLocal, _chatUseFamily, chatSourceLabel);
  String get visionSourceBadge => _chainSourceBadge(
      _visionCandidates, _visionUseLocal, _visionUseFamily, visionSourceLabel);

  static String _chainSourceBadge(List<AiChainItem> chain, bool useLocal,
      bool useFamily, String legacy) {
    if (chain.isEmpty) return legacy;
    final hasLocal = useLocal && chain.any((i) => !i.useFamily);
    final hasFamily = useFamily && chain.any((i) => i.useFamily);
    if (!hasLocal && !hasFamily) return '未配置';
    if (hasLocal && hasFamily) return '混合';
    return hasLocal ? '本机' : '家庭';
  }

  /// 聊天允许的线路集合（'local' / 'family'）——候选链组装用。
  Set<String> get chatAllowedSources => {
        if (_chatUseLocal) 'local',
        if (_chatUseFamily) 'family',
      };

  /// 识图（含订单抽取）允许的线路集合（'local' / 'family'）。
  Set<String> get visionAllowedSources => {
        if (_visionUseLocal) 'local',
        if (_visionUseFamily) 'family',
      };

  Future<void> setChatUseLocal(bool v) async {
    _chatUseLocal = v;
    await _saveLineSettings();
    notifyListeners();
  }

  Future<void> setChatUseFamily(bool v) async {
    _chatUseFamily = v;
    await _saveLineSettings();
    notifyListeners();
  }

  Future<void> setVisionUseLocal(bool v) async {
    _visionUseLocal = v;
    await _saveLineSettings();
    notifyListeners();
  }

  Future<void> setVisionUseFamily(bool v) async {
    _visionUseFamily = v;
    await _saveLineSettings();
    notifyListeners();
  }

  Future<void> setFallbackEnabled(bool v) async {
    _fallbackEnabled = v;
    await _saveLineSettings();
    notifyListeners();
  }

  Future<void> _saveLineSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyChatUseLocal, _chatUseLocal);
    await prefs.setBool(_keyChatUseFamily, _chatUseFamily);
    await prefs.setBool(_keyVisionUseLocal, _visionUseLocal);
    await prefs.setBool(_keyVisionUseFamily, _visionUseFamily);
    await prefs.setBool(_keyFallbackEnabled, _fallbackEnabled);
  }

  List<AiModel> get enabledModels {
    final enabled = _models.where((m) {
      if (!m.isEnabled) return false;
      final provider = getProvider(m.providerId);
      return provider != null && provider.isEnabled && getEffectiveApiKey(provider).isNotEmpty;
    }).toList();
    // 按提供商顺序排序，同一提供商内按模型sortOrder排序
    final providerOrder = {for (var i = 0; i < _providers.length; i++) _providers[i].id: i};
    enabled.sort((a, b) {
      final orderA = providerOrder[a.providerId] ?? 999999;
      final orderB = providerOrder[b.providerId] ?? 999999;
      if (orderA != orderB) return orderA.compareTo(orderB);
      return a.sortOrder.compareTo(b.sortOrder);
    });
    return enabled;
  }
  List<AiModel> get chatModels => enabledModels;
  List<AiModel> get visionModels => enabledModels.where((m) => m.type == 'vision').toList();

  AiProviderProvider(this._prefs);

  /// 获取有效的 API Key：用户填写的优先，否则使用内置 Key
  String getEffectiveApiKey(AiProvider provider) {
    if (provider.apiKey.isNotEmpty) return provider.apiKey;
    return provider.builtInApiKey;
  }

  /// 提供商是否有内置 API Key
  bool hasBuiltInApiKey(AiProvider provider) {
    return provider.builtInApiKey.isNotEmpty;
  }

  Future<void> init() async {
    await _loadProviders();
    await _loadModels();
    await _loadDefaultModelSettings();
    if (_providers.isEmpty) {
      await _seedDefaultProviders();
      await _loadProviders();
      await _loadModels();
      // 首次启动：设置默认模型为 MiniCPM-V-4.6-Instruct
      await _setDefaultModelsIfFirstLaunch();
    } else {
      // 升级场景：补充缺失的种子数据（如新增的提供商/模型）
      await _seedMissingProviders();
      // 升级场景：更新内置提供商的 API 地址、内置密钥等配置
      await _updateBuiltInProviderConfigs();
      // v1.9.4 I9：清理已下线的内置模型（旧设备只补缺不删旧会一直残留）
      await _removeRetiredBuiltInModels();
    }
    notifyListeners();
  }

  /// 补充缺失的种子数据（用于 APP 升级后新增提供商的场景）
  Future<void> _seedMissingProviders() async {
    final existingNames = _providers.map((p) => p.name).toSet();
    final now = DateTime.now();
    final models = _defaultModelsData;
    final providers = _defaultProvidersData;
    bool hasNew = false;

    for (int i = 0; i < providers.length; i++) {
      final p = providers[i];
      if (existingNames.contains(p['name'] as String)) continue;

      final providerId = _uuid.v4();
      _providers.add(AiProvider(
        id: providerId,
        name: p['name'] as String,
        apiBaseUrl: p['apiBaseUrl'] as String,
        apiPath: '/chat/completions',
        apiKey: '',
        builtInApiKey: (p['builtInApiKey'] as String?) ?? '',
        customHeaders: (p['customHeaders'] as String?) ?? '{}',
        isBuiltIn: true,
        isEnabled: (p['isEnabledByDefault'] as bool?) ?? false,
        rateLimit: p['rateLimit'] as String?,
        registerUrl: p['registerUrl'] as String?,
        freeQuota: p['freeQuota'] as String?,
        sortOrder: _providers.length + i,
        createdAt: now,
        updatedAt: now,
      ));

      final providerModels = models[p['key']] as List<Map<String, String>>;
      for (final m in providerModels) {
        _models.add(AiModel(
          id: _uuid.v4(),
          providerId: providerId,
          modelId: (m['modelId'] ?? m['name']) as String,
          name: m['name'] as String,
          type: m['type'] ?? 'chat',
          isBuiltIn: true,
          isEnabled: true,
          sortOrder: 0,
          createdAt: now,
          updatedAt: now,
        ));
      }
      hasNew = true;
    }

    if (hasNew) {
      await _prefs.saveAiProviders(_providers);
      await _prefs.saveAiModels(_models);
      await _loadProviders();
      await _loadModels();
      // 如果默认模型未设置，尝试设置
      await _setDefaultModelsIfFirstLaunch();
    }
  }

  /// v1.9.4 I9：清理已确认下线/过时的内置模型。
  /// 只删 isBuiltIn=true 且 modelId 命中清单的项；用户自建的同名模型不动。
  /// 若被清理模型正好是默认聊天/识图模型，同步清空默认设置（回退到未配置）。
  static const Set<String> _retiredBuiltInModelIds = {
    'gpt-4o-free',
    'gemini-3-flash-preview-free',
    'step-3.7-flash-free',
    'xiaomi-mimo-v2.5-pro-free',
    'kimi-k3',
    'glm-5.2',
    'deepseek-v4-flash', // 商汤裸名；ModelScope/NVIDIA 带命名空间版本不在清单
    'GLM-4-Flash',
    'GLM-4V-Flash',
  };

  Future<void> _removeRetiredBuiltInModels() async {
    final retiredIds = _models
        .where((m) => m.isBuiltIn && _retiredBuiltInModelIds.contains(m.modelId))
        .map((m) => m.id)
        .toSet();
    if (retiredIds.isEmpty) return;

    final defaultChatHit = retiredIds.contains(_defaultChatModelId);
    final defaultVisionHit = retiredIds.contains(_defaultVisionModelId);
    _models.removeWhere((m) => retiredIds.contains(m.id));

    final prefs = await SharedPreferences.getInstance();
    if (defaultChatHit) {
      _defaultChatModelId = '';
      await prefs.setString(_keyDefaultChatModelId, '');
    }
    if (defaultVisionHit) {
      _defaultVisionModelId = '';
      await prefs.setString(_keyDefaultVisionModelId, '');
    }
    await _prefs.saveAiModels(_models);
    await _loadModels();
  }

  /// APP 升级后更新内置提供商的配置（API 地址、内置密钥等）
  Future<void> _updateBuiltInProviderConfigs() async {
    final now = DateTime.now();
    bool hasUpdate = false;

    for (final p in _defaultProvidersData) {
      final name = p['name'] as String;
      AiProvider? existing;
      try {
        existing = _providers.firstWhere((provider) => provider.name == name && provider.isBuiltIn);
      } catch (_) {
        existing = null;
      }
      if (existing == null) continue;

      final newApiBaseUrl = p['apiBaseUrl'] as String;
      final newBuiltInApiKey = (p['builtInApiKey'] as String?) ?? '';
      final newRegisterUrl = p['registerUrl'] as String?;
      final newFreeQuota = p['freeQuota'] as String?;
      final newRateLimit = p['rateLimit'] as String?;

      // 文案字段（registerUrl/freeQuota/rateLimit）一并同步：种子数据修正后
      // 老设备才能刷到新申请页与额度说明，否则只有新装设备可见。
      if (existing.apiBaseUrl != newApiBaseUrl ||
          existing.builtInApiKey != newBuiltInApiKey ||
          existing.registerUrl != newRegisterUrl ||
          existing.freeQuota != newFreeQuota ||
          existing.rateLimit != newRateLimit) {
        final index = _providers.indexWhere((e) => e.id == existing!.id);
        if (index >= 0) {
          // 内置 Key 从有变无且用户未自填 Key：同步禁用该 Provider，
          // 避免「开关还开着、实际未配置」，AI 入口才走申请引导而不是直接报错
          final demote = shouldDemoteBuiltInProvider(
            oldBuiltInApiKey: existing.builtInApiKey,
            newBuiltInApiKey: newBuiltInApiKey,
            userApiKey: existing.apiKey,
          );
          _providers[index] = existing.copyWith(
            apiBaseUrl: newApiBaseUrl,
            builtInApiKey: newBuiltInApiKey,
            registerUrl: newRegisterUrl,
            freeQuota: newFreeQuota,
            rateLimit: newRateLimit,
            isEnabled: demote ? false : null,
            updatedAt: now,
          );
        }
        hasUpdate = true;
      }
    }

    if (hasUpdate) {
      await _prefs.saveAiProviders(_providers);
      await _loadProviders();
    }
  }

  Future<void> _setDefaultModelsIfFirstLaunch() async {
    // 找到面壁智能的 MiniCPM-V-4.6-Instruct 模型
    final targetModel = _models.firstWhere(
      (m) => m.modelId == 'MiniCPM-V-4.6-Instruct' || m.name == 'MiniCPM-V-4.6-Instruct',
      orElse: () => _models.isNotEmpty ? _models.first : AiModel(
        id: '',
        providerId: '',
        modelId: '',
        name: '',
        type: 'chat',
        isBuiltIn: true,
        isEnabled: true,
        sortOrder: 0,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    );
    if (targetModel.id.isNotEmpty) {
      final prefs = await SharedPreferences.getInstance();
      if (_defaultChatModelId.isEmpty) {
        _defaultChatModelId = targetModel.id;
        await prefs.setString(_keyDefaultChatModelId, targetModel.id);
      }
      if (_defaultVisionModelId.isEmpty) {
        _defaultVisionModelId = targetModel.id;
        await prefs.setString(_keyDefaultVisionModelId, targetModel.id);
      }
    }
  }

  Future<void> _loadProviders() async {
    _providers = await _prefs.loadAiProviders();
  }

  Future<void> _loadModels() async {
    _models = await _prefs.loadAiModels();
  }

  Future<void> _loadDefaultModelSettings() async {
    final prefs = await SharedPreferences.getInstance();
    _defaultChatModelId = prefs.getString(_keyDefaultChatModelId) ?? '';
    _defaultVisionModelId = prefs.getString(_keyDefaultVisionModelId) ?? '';
    _chatUseLocal = prefs.getBool(_keyChatUseLocal) ?? true;
    _chatUseFamily = prefs.getBool(_keyChatUseFamily) ?? true;
    _visionUseLocal = prefs.getBool(_keyVisionUseLocal) ?? true;
    _visionUseFamily = prefs.getBool(_keyVisionUseFamily) ?? true;
    _fallbackEnabled = prefs.getBool(_keyFallbackEnabled) ?? true;
    // v1.11.2 改动二：显式候选链（解析容错）。
    _chatCandidates = _decodeChain(prefs.getString(_keyChatCandidates));
    _visionCandidates = _decodeChain(prefs.getString(_keyVisionCandidates));
  }

  AiProvider? getProvider(String id) {
    try {
      return _providers.firstWhere((p) => p.id == id);
    } catch (_) {
      return null;
    }
  }

  List<AiModel> getModelsForProvider(String providerId) {
    return _models.where((m) => m.providerId == providerId).toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
  }

  AiModel? getModel(String id) {
    try {
      return _models.firstWhere((m) => m.id == id);
    } catch (_) {
      return null;
    }
  }

  AiModel? get defaultChatModel => getModel(_defaultChatModelId);
  AiModel? get defaultVisionModel => getModel(_defaultVisionModelId);

  bool get isAiConfigured {
    return _defaultChatModelId.isNotEmpty && getModel(_defaultChatModelId) != null;
  }

  // ===== v1.9.5 K2/K5.1：有效配置判定（本机优先、家庭回退）+ 来源 getter =====

  /// 本机是否已配置聊天模型（v1.9.6 hotfix）。
  ///
  /// 判定必须与 AiGateway「本机直连」优先级严格一致：**仅自填 apiKey 算本机配置**。
  /// 旧判定只看「默认模型 ID 非空 + 模型对象存在」，而首次启动会 seed 面壁
  /// MiniCPM-V-4.6（内置 Key 已下线）作为默认模型——导致用户明明没填 Key，
  /// 却显示「本机」，且 effectiveChatModelId 误取本机 seed 的 modelId 去匹配
  /// 家庭配置。改为：默认模型 + 其 provider 均启用，且 provider 有自填 Key。
  bool get localChatConfigured {
    final model = getModel(_defaultChatModelId);
    if (model == null || !model.isEnabled) return false;
    final provider = getProvider(model.providerId);
    return provider != null && provider.isEnabled && provider.apiKey.isNotEmpty;
  }

  /// 本机是否已配置识图模型（同 localChatConfigured 口径：自填 Key 才算本机）。
  bool get localVisionConfigured {
    final model = getModel(_defaultVisionModelId);
    if (model == null || !model.isEnabled) return false;
    final provider = getProvider(model.providerId);
    return provider != null && provider.isEnabled && provider.apiKey.isNotEmpty;
  }

  /// 家庭公用 AI 是否已配置（聊天 / 识图）
  bool get familyChatConfigured => _family?.chatConfigured ?? false;
  bool get familyVisionConfigured => _family?.visionConfigured ?? false;

  /// 有效配置：本机优先，家庭回退
  bool get effectiveChatConfigured => localChatConfigured || familyChatConfigured;
  bool get effectiveVisionConfigured => localVisionConfigured || familyVisionConfigured;

  /// 实际生效的模型 ID：本机优先，否则取家庭默认
  String get effectiveChatModelId =>
      localChatConfigured ? _defaultChatModelId : (_family?.defaultChatModelId ?? '');
  String get effectiveVisionModelId =>
      localVisionConfigured ? _defaultVisionModelId : (_family?.defaultVisionModelId ?? '');

  /// K5.1 来源短标（本机 / 家庭 / 未配置）——本机有 Key 直连即「本机」，否则家庭回退
  bool get chatUsesLocal => localChatConfigured;
  bool get visionUsesLocal => localVisionConfigured;
  String get chatSourceLabel =>
      effectiveChatConfigured ? (chatUsesLocal ? '本机' : '家庭') : '未配置';
  String get visionSourceLabel =>
      effectiveVisionConfigured ? (visionUsesLocal ? '本机' : '家庭') : '未配置';

  Future<void> setDefaultChatModelId(String modelId) async {
    _defaultChatModelId = modelId;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyDefaultChatModelId, modelId);
    notifyListeners();
  }

  Future<void> setDefaultVisionModelId(String modelId) async {
    _defaultVisionModelId = modelId;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyDefaultVisionModelId, modelId);
    notifyListeners();
  }

  Future<void> addProvider({
    required String name,
    required String apiBaseUrl,
    String apiPath = '/chat/completions',
    String apiKey = '',
    String? rateLimit,
    String? registerUrl,
    String? freeQuota,
  }) async {
    final now = DateTime.now();
    final maxSort = _providers.fold<int>(0, (max, p) => p.sortOrder > max ? p.sortOrder : max);
    _providers.add(AiProvider(
      id: _uuid.v4(),
      name: name,
      apiBaseUrl: apiBaseUrl,
      apiPath: apiPath,
      apiKey: apiKey,
      builtInApiKey: '',
      customHeaders: '{}',
      isBuiltIn: false,
      isEnabled: true,
      rateLimit: rateLimit,
      registerUrl: registerUrl,
      freeQuota: freeQuota,
      sortOrder: maxSort + 1,
      createdAt: now,
      updatedAt: now,
    ));
    await _prefs.saveAiProviders(_providers);
    await _loadProviders();
    notifyListeners();
  }

  Future<void> updateProvider(AiProvider provider) async {
    final index = _providers.indexWhere((p) => p.id == provider.id);
    if (index >= 0) {
      _providers[index] = provider;
    } else {
      _providers.add(provider);
    }
    await _prefs.saveAiProviders(_providers);
    await _loadProviders();
    notifyListeners();
  }

  Future<void> reorderProviders(int oldIndex, int newIndex) async {
    if (oldIndex < newIndex) newIndex -= 1;
    final list = List<AiProvider>.from(_providers);
    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);
    for (var i = 0; i < list.length; i++) {
      list[i] = list[i].copyWith(sortOrder: i, updatedAt: DateTime.now());
    }
    _providers = list;
    await _prefs.saveAiProviders(_providers);
    await _loadProviders();
    notifyListeners();
  }

  Future<void> deleteProvider(String providerId) async {
    final provider = getProvider(providerId);
    if (provider != null && provider.isBuiltIn) return;

    // 删除该提供商下的所有模型
    _models.removeWhere((m) => m.providerId == providerId);
    _providers.removeWhere((p) => p.id == providerId);
    await _prefs.saveAiProviders(_providers);
    await _prefs.saveAiModels(_models);

    // 清理默认模型引用
    if (_defaultChatModelId.isNotEmpty) {
      final chatModel = getModel(_defaultChatModelId);
      if (chatModel != null && chatModel.providerId == providerId) {
        await setDefaultChatModelId('');
      }
    }
    if (_defaultVisionModelId.isNotEmpty) {
      final visionModel = getModel(_defaultVisionModelId);
      if (visionModel != null && visionModel.providerId == providerId) {
        await setDefaultVisionModelId('');
      }
    }

    await _loadProviders();
    await _loadModels();
    notifyListeners();
  }

  Future<void> toggleProviderEnabled(String providerId, bool enabled) async {
    final provider = getProvider(providerId);
    if (provider == null) return;
    await updateProvider(provider.copyWith(isEnabled: enabled, updatedAt: DateTime.now()));
  }

  Future<void> updateProviderApiKey(String providerId, String apiKey) async {
    final provider = getProvider(providerId);
    if (provider == null) return;
    // 填写 API Key 时自动启用，清空时：如果有内置 Key 则保持启用，否则禁用
    final shouldEnable = apiKey.isNotEmpty || provider.builtInApiKey.isNotEmpty;
    await updateProvider(provider.copyWith(
      apiKey: apiKey,
      isEnabled: shouldEnable,
      updatedAt: DateTime.now(),
    ));

    // 如果禁用了提供商，清理该提供商下模型的默认引用
    if (!shouldEnable) {
      if (_defaultChatModelId.isNotEmpty) {
        final chatModel = getModel(_defaultChatModelId);
        if (chatModel != null && chatModel.providerId == providerId) {
          await setDefaultChatModelId('');
        }
      }
      if (_defaultVisionModelId.isNotEmpty) {
        final visionModel = getModel(_defaultVisionModelId);
        if (visionModel != null && visionModel.providerId == providerId) {
          await setDefaultVisionModelId('');
        }
      }
    }
  }

  Future<void> addModel({
    required String providerId,
    required String modelId,
    required String name,
    String type = 'chat',
  }) async {
    final now = DateTime.now();
    final maxSort = getModelsForProvider(providerId)
        .fold<int>(0, (max, m) => m.sortOrder > max ? m.sortOrder : max);
    _models.add(AiModel(
      id: _uuid.v4(),
      providerId: providerId,
      modelId: modelId,
      name: name,
      type: type,
      isBuiltIn: false,
      isEnabled: true,
      sortOrder: maxSort + 1,
      createdAt: now,
      updatedAt: now,
    ));
    await _prefs.saveAiModels(_models);
    await _loadModels();
    notifyListeners();
  }

  Future<void> updateModel(AiModel model) async {
    final index = _models.indexWhere((m) => m.id == model.id);
    if (index >= 0) {
      _models[index] = model;
    } else {
      _models.add(model);
    }
    await _prefs.saveAiModels(_models);
    await _loadModels();
    notifyListeners();
  }

  Future<void> reorderModels(String providerId, int oldIndex, int newIndex) async {
    if (oldIndex < newIndex) newIndex -= 1;
    final list = List<AiModel>.from(getModelsForProvider(providerId));
    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);
    for (var i = 0; i < list.length; i++) {
      list[i] = list[i].copyWith(sortOrder: i, updatedAt: DateTime.now());
    }
    // 替换该提供商的模型，保留其他提供商的模型
    final others = _models.where((m) => m.providerId != providerId).toList();
    _models = [...others, ...list];
    await _prefs.saveAiModels(_models);
    await _loadModels();
    notifyListeners();
  }

  Future<void> deleteModel(String modelId) async {
    _models.removeWhere((m) => m.id == modelId);
    await _prefs.saveAiModels(_models);

    if (_defaultChatModelId == modelId) {
      await setDefaultChatModelId('');
    }
    if (_defaultVisionModelId == modelId) {
      await setDefaultVisionModelId('');
    }

    await _loadModels();
    notifyListeners();
  }

  Future<void> toggleModelEnabled(String modelId, bool enabled) async {
    final model = getModel(modelId);
    if (model == null) return;
    await updateModel(model.copyWith(isEnabled: enabled, updatedAt: DateTime.now()));

    if (!enabled) {
      if (_defaultChatModelId == modelId) {
        await setDefaultChatModelId('');
      }
      if (_defaultVisionModelId == modelId) {
        await setDefaultVisionModelId('');
      }
    }
  }

  Future<void> _seedDefaultProviders() async {
    final now = DateTime.now();
    final providers = _defaultProvidersData;
    final models = _defaultModelsData;

    for (int i = 0; i < providers.length; i++) {
      final p = providers[i];
      final providerId = _uuid.v4();
      _providers.add(AiProvider(
        id: providerId,
        name: p['name'] as String,
        apiBaseUrl: p['apiBaseUrl'] as String,
        apiPath: '/chat/completions',
        apiKey: '',
        builtInApiKey: (p['builtInApiKey'] as String?) ?? '',
        customHeaders: (p['customHeaders'] as String?) ?? '{}',
        isBuiltIn: true,
        isEnabled: (p['isEnabledByDefault'] as bool?) ?? false,
        rateLimit: p['rateLimit'] as String?,
        registerUrl: p['registerUrl'] as String?,
        freeQuota: p['freeQuota'] as String?,
        sortOrder: i,
        createdAt: now,
        updatedAt: now,
      ));

      final providerModels = models[p['key']] as List<Map<String, String>>;
      for (final m in providerModels) {
        _models.add(AiModel(
          id: _uuid.v4(),
          providerId: providerId,
          modelId: (m['modelId'] ?? m['name']) as String,
          name: m['name'] as String,
          type: m['type'] ?? 'chat',
          isBuiltIn: true,
          isEnabled: true,
          sortOrder: 0,
          createdAt: now,
          updatedAt: now,
        ));
      }
    }

    await _prefs.saveAiProviders(_providers);
    await _prefs.saveAiModels(_models);
  }

  static const _defaultProvidersData = [
    {
      'key': 'siliconflow',
      'name': '硅基流动 / SiliconFlow',
      'apiBaseUrl': 'https://api.siliconflow.cn/v1',
      'rateLimit': '1000 RPM (each model)',
      'registerUrl': 'https://cloud.siliconflow.cn',
      'freeQuota': '部分 9B 以下模型永久免费',
    },
    {
      'key': 'bigmodel',
      'name': '智谱AI / Bigmodel',
      'apiBaseUrl': 'https://open.bigmodel.cn/api/paas/v4',
      'rateLimit': '只有并发数限制（1~20）',
      'registerUrl': 'https://www.bigmodel.cn',
      'freeQuota': '部分 Flash 模型永久免费',
    },
    {
      'key': 'modelscope',
      'name': '魔搭社区 / ModelScope',
      'apiBaseUrl': 'https://api-inference.modelscope.cn/v1',
      'rateLimit': '2000次/天，每个模型≤500次/天',
      'registerUrl': 'https://www.modelscope.cn/register',
      'freeQuota': null,
    },
    {
      'key': 'aihubmix',
      'name': 'AIHubMix',
      'apiBaseUrl': 'https://aihubmix.com/v1',
      'rateLimit': '5 RPM / 500 RPD',
      'registerUrl': 'https://aihubmix.com',
      'freeQuota': '带有 free 标签的模型可以免费调用',
    },
    {
      'key': 'nvidia',
      'name': 'NVIDIA NIM',
      'apiBaseUrl': 'https://integrate.api.nvidia.com/v1',
      'rateLimit': '40 RPM',
      'registerUrl': 'https://build.nvidia.com/models',
      'freeQuota': null,
    },
    {
      'key': 'openrouter',
      'name': 'OpenRouter',
      'apiBaseUrl': 'https://openrouter.ai/api/v1',
      'rateLimit': '20 RPM / 50 RPD',
      'registerUrl': 'https://openrouter.ai',
      'freeQuota': '带有 free 标签的模型可以免费调用',
    },
    {
      'key': 'openbmb',
      'name': '面壁智能 / OpenBMB',
      'apiBaseUrl': 'https://api.modelbest.cn/v1',
      'rateLimit': '未知',
      // 内置公开 Key 已死且不可控，下线：需自行注册获取
      'registerUrl': 'https://platform.modelbest.cn/',
      'freeQuota': '需注册获取 API Key',
      'isEnabledByDefault': true,
    },
    {
      'key': 'agnes',
      'name': 'Agnes AI',
      'apiBaseUrl': 'https://apihub.agnes-ai.cn/v1',
      'rateLimit': '免费档文本 10 RPM',
      'registerUrl': 'https://platform.agnes-ai.cn',
      'freeQuota': 'Flash 系模型限免（阶段性 0 元）',
    },
    {
      'key': 'sensenova',
      'name': '商汤日日新 / SenseNova',
      'apiBaseUrl': 'https://token.sensenova.cn/v1',
      'rateLimit': '公测积分池：通用 12万积分/5小时（周 120万）；Flash-lite 系列单独积分池，与通用分别计算',
      'registerUrl': 'https://platform.sensenova.cn',
      'freeQuota': '公测期免费（积分制，需注册+实名）',
    },
  ];

  static const _defaultModelsData = {
    'siliconflow': [
      {'name': 'deepseek-ai/DeepSeek-R1-0528-Qwen3-8B', 'type': 'chat'},
      {'name': 'Qwen/Qwen3-8B', 'type': 'chat'},
      {'name': 'Qwen/Qwen3.5-4B', 'type': 'vision'},
      {'name': 'THUDM/GLM-4-9B-0414', 'type': 'chat'},
      {'name': 'THUDM/GLM-Z1-9B-0414', 'type': 'chat'},
    ],
    'bigmodel': [
      {'name': 'GLM-4-Flash-250414', 'type': 'chat'},
      {'name': 'GLM-4.1V-Thinking-Flash', 'type': 'vision'},
      {'name': 'GLM-4.6V-Flash', 'type': 'vision'},
      {'name': 'GLM-4.7-Flash', 'type': 'chat'},
    ],
    'modelscope': [
      {'name': 'deepseek-ai/DeepSeek-V4-Pro', 'type': 'chat'},
      {'name': 'deepseek-ai/DeepSeek-V4-Flash', 'type': 'chat'},
      {'name': 'ZhipuAI/GLM-5.1', 'type': 'chat'},
      {'name': 'ZhipuAI/GLM-5', 'type': 'chat'},
      {'name': 'moonshotai/Kimi-K2.6', 'type': 'vision'},
      {'name': 'moonshotai/Kimi-K2.5', 'type': 'vision'},
      {'name': 'MiniMax/MiniMax-M2.7', 'type': 'chat'},
      {'name': 'MiniMax/MiniMax-M2.5', 'type': 'chat'},
      {'name': 'Qwen/Qwen3.5-397B-A17B', 'type': 'vision'},
      {'name': 'Qwen/Qwen3.5-35B-A3B', 'type': 'vision'},
    ],
    'aihubmix': [
      {'name': 'gpt-5.5-free', 'type': 'vision'},
      {'name': 'coding-glm-5.1-free', 'type': 'chat'},
      {'name': 'xiaomi-mimo-v2.6-pro-free', 'type': 'vision'},
      {'name': 'coding-glm-5-free', 'type': 'chat'},
      {'name': 'k2.6-code-preview-free', 'type': 'chat'},
      {'name': 'coding-minimax-m3-free', 'type': 'chat'},
    ],
    'nvidia': [
      {'name': 'deepseek-ai/deepseek-v4-pro', 'type': 'chat'},
      {'name': 'deepseek-ai/deepseek-v4-flash', 'type': 'chat'},
      {'name': 'z-ai/glm-5.1', 'type': 'chat'},
      {'name': 'moonshotai/kimi-k2.6', 'type': 'vision'},
      {'name': 'minimaxai/minimax-m2.7', 'type': 'chat'},
      {'name': 'stepfun-ai/step-3.7-flash', 'type': 'vision'},
      {'name': 'qwen/qwen3.5-397b-a17b', 'type': 'vision'},
      {'name': 'qwen/qwen3.5-122b-a10b', 'type': 'vision'},
      {'name': 'google/gemma-4-31b-it', 'type': 'vision'},
      {'name': 'openai/gpt-oss-120b', 'type': 'chat'},
    ],
    'openrouter': [
      {'name': 'openrouter/free', 'type': 'chat'},
      {'name': 'deepseek/deepseek-v4-flash:free', 'type': 'chat'},
      {'name': 'moonshotai/kimi-k2.6:free', 'type': 'vision'},
      {'name': 'minimax/minimax-m2.5:free', 'type': 'chat'},
      {'name': 'google/gemma-4-31b-it:free', 'type': 'vision'},
      {'name': 'openai/gpt-oss-120b:free', 'type': 'chat'},
    ],
    'openbmb': [
      {'name': 'MiniCPM-V-4.6-Instruct', 'type': 'vision'},
      {'name': 'MiniCPM-V-4.6-Thinking', 'type': 'vision'},
      {'name': 'MiniCPM-o-4.5', 'type': 'vision'},
    ],
    'agnes': [
      {'name': 'agnes-3.0-flash', 'type': 'chat'},
      {'name': 'agnes-2.0-flash', 'type': 'vision'},
    ],
    'sensenova': [
      {'name': 'sensenova-6.8-flash-lite', 'type': 'vision'},
    ],
  };

  /// 从提供商 API 获取可用模型列表，返回模型 ID 列表
  Future<List<String>> fetchAvailableModels(String providerId) async {
    final provider = getProvider(providerId);
    if (provider == null) throw Exception('提供商不存在');
    final effectiveApiKey = getEffectiveApiKey(provider);
    if (effectiveApiKey.isEmpty) throw Exception('请先填写 API Key');

    final baseUrl = provider.apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
    final url = Uri.parse('$baseUrl/models');

    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $effectiveApiKey',
    };

    // 添加自定义 Headers
    if (provider.customHeaders.isNotEmpty && provider.customHeaders != '{}') {
      try {
        final custom = jsonDecode(provider.customHeaders) as Map<String, dynamic>;
        custom.forEach((k, v) => headers[k] = v.toString());
      } catch (_) {}
    }

    final response = await http.get(url, headers: headers).timeout(aiProbeTimeout);

    if (response.statusCode != 200) {
      String errorMsg = 'HTTP ${response.statusCode}';
      try {
        final errorBody = jsonDecode(response.body) as Map<String, dynamic>;
        final msg = errorBody['error']?['message'] ?? errorBody['message'] ?? '';
        if (msg.isNotEmpty) errorMsg = msg;
      } catch (_) {}
      throw Exception(errorMsg);
    }

    final responseBody = jsonDecode(response.body) as Map<String, dynamic>;
    final dataList = responseBody['data'] as List<dynamic>;
    return dataList.map((item) => item['id'] as String).toList();
  }

  /// 测试提供商连接，返回 (success, message)
  Future<(bool, String)> testConnection(String providerId, String modelId) async {
    final provider = getProvider(providerId);
    if (provider == null) return (false, '提供商不存在');
    final effectiveApiKey = getEffectiveApiKey(provider);
    if (effectiveApiKey.isEmpty) return (false, '请先填写 API Key');

    try {
      final baseUrl = provider.apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
      final path = provider.apiPath.startsWith('/') ? provider.apiPath : '/${provider.apiPath}';
      final url = Uri.parse('$baseUrl$path');

      final headers = <String, String>{
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $effectiveApiKey',
      };

      // 添加自定义 Headers
      if (provider.customHeaders.isNotEmpty && provider.customHeaders != '{}') {
        try {
          final custom = jsonDecode(provider.customHeaders) as Map<String, dynamic>;
          custom.forEach((k, v) => headers[k] = v.toString());
        } catch (_) {}
      }

      final body = jsonEncode({
        'model': modelId,
        'messages': [
          {'role': 'user', 'content': 'Hi'}
        ],
        'max_tokens': 5,
      });

      final response = await http.post(url, headers: headers, body: body).timeout(aiProbeTimeout);

      if (response.statusCode == 200) {
        return (true, '连接成功');
      } else {
        String errorMsg = 'HTTP ${response.statusCode}';
        try {
          final errorBody = jsonDecode(response.body) as Map<String, dynamic>;
          final msg = errorBody['error']?['message'] ?? errorBody['message'] ?? '';
          if (msg.isNotEmpty) errorMsg = msg;
        } catch (_) {}
        return (false, errorMsg);
      }
    } catch (e) {
      debugPrint('模型连接测试失败: ' + e.toString());
      return (false, '连接失败：请检查网络与模型配置');
    }
  }
}

/// A3 升级自洽决策（纯函数，可单测）：
/// 内置 Key 从有变无、且用户没有自填 Key 时，应同步禁用该 Provider，
/// 避免「开关还开着、实际未配置」；用户已自填 Key 则开关保持不变。
bool shouldDemoteBuiltInProvider({
  required String oldBuiltInApiKey,
  required String newBuiltInApiKey,
  required String userApiKey,
}) {
  return oldBuiltInApiKey.isNotEmpty &&
      newBuiltInApiKey.isEmpty &&
      userApiKey.isEmpty;
}
