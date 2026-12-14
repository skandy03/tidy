import 'package:flutter/foundation.dart';

import '../api/api_client.dart';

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

  String get defaultChatModelId => _defaultChatModelId;
  String get defaultVisionModelId => _defaultVisionModelId;
  int get providerCount => _providerCount;
  int get modelCount => _modelCount;
  bool get hasKey => _hasKey;
  bool get loaded => _loaded;
  String? get error => _error;

  /// 家庭聊天 AI 是否可用：服务端有 Key + 设了默认聊天模型。
  bool get chatConfigured => _hasKey && _defaultChatModelId.isNotEmpty;

  /// 家庭识图 AI 是否可用：服务端有 Key + 设了默认识图模型。
  bool get visionConfigured => _hasKey && _defaultVisionModelId.isNotEmpty;

  /// 拉取当前家庭的 AI 配置概览（复用 FamilyAiCard 的端点）。
  /// 无家庭 / 未登录 / 网络失败：清空为「未配置」并 quietly 失败，不抛给调用方。
  Future<void> load(String? houseId) async {
    if (houseId == null || houseId.isEmpty || !_api.hasToken) {
      _reset();
      notifyListeners();
      return;
    }
    try {
      final data =
          await _api.get('/api/houses/$houseId/ai-config') as Map<String, dynamic>;
      final providers = (data['providers'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .toList();
      final models = data['models'] as List<dynamic>? ?? [];
      _defaultChatModelId = data['default_chat_model_id']?.toString() ?? '';
      _defaultVisionModelId = data['default_vision_model_id']?.toString() ?? '';
      _providerCount = providers.length;
      _modelCount = models.length;
      _hasKey = providers.any((p) => p['has_key'] == true);
      _loaded = true;
      _error = null;
    } on ApiException catch (e) {
      _reset(error: e.message);
    } catch (_) {
      _reset(error: '读取家庭 AI 配置失败');
    }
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
  }
}
