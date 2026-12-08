import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import '../services/prefs_store.dart';

/// 本地设置备份：只覆盖 shared_preferences 中的设置（扫码配置、AI 配置等），
/// 不含业务数据（业务数据由服务器管理，走"数据导出/导入"）。
class SettingsBackupService {
  final PrefsStore _prefs = PrefsStore();

  /// 导出所有设置为 JSON 字符串
  Future<String> exportSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final data = <String, dynamic>{};

    // 版本号
    data['version'] = 1;
    data['exportTime'] = DateTime.now().toIso8601String();

    // 主服务地址（只导地址，不导 token —— 登录态必须重新输入）
    data['serverUrl'] = prefs.getString('serverUrl') ?? '';

    // 扫码设置
    data['barcode'] = {
      'provider': prefs.getString('barcode_api_provider') ?? 'apizero',
      'apiKeyApizero': prefs.getString('barcode_api_key_apizero') ?? '',
      'apiKeyApizeroPro': prefs.getString('barcode_api_key_apizero_pro') ?? '',
      'apiKeyApibyte': prefs.getString('barcode_api_key_apibyte') ?? '',
      'apiKeyRollapi': prefs.getString('barcode_api_key_rollapi') ?? '',
      'bookSvcUrl': prefs.getString('book_svc_url') ?? '',
      'bookSourceConfig': prefs.getString('book_source_config') ?? '',
    };

    // AI 设置 - 提供商（存储在 shared_preferences JSON）
    final providers = await _prefs.loadAiProviders();
    data['aiProviders'] = providers.map((p) => p.toJson()).toList();

    // AI 设置 - 模型
    final models = await _prefs.loadAiModels();
    data['aiModels'] = models.map((m) => m.toJson()).toList();

    // AI 设置 - 默认模型
    data['aiDefaults'] = {
      'defaultChatModelId': prefs.getString('default_chat_model_id') ?? '',
      'defaultVisionModelId': prefs.getString('default_vision_model_id') ?? '',
    };

    return const JsonEncoder.withIndent('  ').convert(data);
  }

  /// 导入设置从 JSON 字符串，返回 (success, message)
  Future<(bool, String)> importSettings(String jsonStr) async {
    try {
      final data = jsonDecode(jsonStr) as Map<String, dynamic>;

      // 旧版备份没有 serverUrl，跳过即可（version 保持 1，双向兼容）
      if (data.containsKey('serverUrl')) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('serverUrl', (data['serverUrl'] as String?) ?? '');
      }

      // 导入扫码设置
      if (data.containsKey('barcode')) {
        final barcode = data['barcode'] as Map<String, dynamic>;
        final prefs = await SharedPreferences.getInstance();
        if (barcode.containsKey('provider')) {
          await prefs.setString('barcode_api_provider', barcode['provider'] as String);
        }
        if (barcode.containsKey('apiKeyApizero')) {
          await prefs.setString('barcode_api_key_apizero', barcode['apiKeyApizero'] as String);
        }
        if (barcode.containsKey('apiKeyApizeroPro')) {
          await prefs.setString('barcode_api_key_apizero_pro', barcode['apiKeyApizeroPro'] as String);
        }
        if (barcode.containsKey('apiKeyApibyte')) {
          await prefs.setString('barcode_api_key_apibyte', barcode['apiKeyApibyte'] as String);
        }
        if (barcode.containsKey('apiKeyRollapi')) {
          await prefs.setString('barcode_api_key_rollapi', barcode['apiKeyRollapi'] as String);
        }
        if (barcode.containsKey('bookSvcUrl')) {
          await prefs.setString('book_svc_url', barcode['bookSvcUrl'] as String);
        }
        if (barcode.containsKey('bookSourceConfig')) {
          await prefs.setString(
              'book_source_config', barcode['bookSourceConfig'] as String);
        }
      }

      // 导入 AI 提供商 - 按 name 匹配，更新已有或新增
      if (data.containsKey('aiProviders')) {
        final providerList = data['aiProviders'] as List<dynamic>;
        final existingProviders = await _prefs.loadAiProviders();
        final existingByName = {for (var p in existingProviders) p.name: p};
        final now = DateTime.now();

        final merged = List<AiProvider>.from(existingProviders);
        for (final pData in providerList) {
          final pMap = Map<String, dynamic>.from(pData as Map);
          final name = pMap['name'] as String;
          final imported = AiProvider.fromJson(pMap);

          if (existingByName.containsKey(name)) {
            final existing = existingByName[name]!;
            final index = merged.indexWhere((p) => p.id == existing.id);
            if (index >= 0) {
              // 提供商信息以本地为准，仅更新用户填写的 Key 与启用状态。
              // 备份由 toJson() 导出，键为 snake_case（api_key/is_enabled）；
              // 兼容读取 camelCase，避免历史备份混排。Key 为空时不覆盖本地值。
              final importedKey =
                  (pMap['api_key'] ?? pMap['apiKey']) as String?;
              final importedEnabled =
                  (pMap['is_enabled'] ?? pMap['isEnabled']) as bool?;
              merged[index] = existing.copyWith(
                apiKey: (importedKey != null && importedKey.isNotEmpty)
                    ? importedKey
                    : existing.apiKey,
                isEnabled: importedEnabled ?? existing.isEnabled,
                updatedAt: now,
              );
            }
          } else {
            merged.add(imported.copyWith(
              isBuiltIn: false,
              createdAt: now,
              updatedAt: now,
            ));
          }
        }
        await _prefs.saveAiProviders(merged);
      }

      // 导入 AI 模型 - 按 providerId + modelId 匹配
      if (data.containsKey('aiModels')) {
        final modelList = data['aiModels'] as List<dynamic>;
        final existingModels = await _prefs.loadAiModels();
        final now = DateTime.now();

        // providerId 映射：备份中的旧 providerId → 本地同名提供商 id
        final providers = await _prefs.loadAiProviders();
        final providerByName = {for (var p in providers) p.name: p};
        final providerIdMap = <String, String>{};
        if (data.containsKey('aiProviders')) {
          for (final pData in data['aiProviders'] as List<dynamic>) {
            final pMap = pData as Map<String, dynamic>;
            final oldId = pMap['id'] as String;
            final name = pMap['name'] as String;
            if (providerByName.containsKey(name)) {
              providerIdMap[oldId] = providerByName[name]!.id;
            }
          }
        }

        final merged = List<AiModel>.from(existingModels);
        for (final mData in modelList) {
          final mMap = Map<String, dynamic>.from(mData as Map);
          final oldProviderId = (mMap['provider_id'] ?? mMap['providerId']) as String;
          final currentProviderId = providerIdMap[oldProviderId] ?? oldProviderId;
          final modelId = (mMap['model_id'] ?? mMap['modelId']) as String;
          final key = '${currentProviderId}_$modelId';

          final imported = AiModel.fromJson({
            ...mMap,
            'provider_id': currentProviderId,
            'model_id': modelId,
          });

          final existingIndex =
              merged.indexWhere((m) => '${m.providerId}_${m.modelId}' == key);
          if (existingIndex >= 0) {
            merged[existingIndex] = imported.copyWith(
              id: merged[existingIndex].id,
              createdAt: merged[existingIndex].createdAt,
              updatedAt: now,
            );
          } else {
            merged.add(imported.copyWith(createdAt: now, updatedAt: now));
          }
        }
        await _prefs.saveAiModels(merged);
      }

      // 导入 AI 默认模型设置
      if (data.containsKey('aiDefaults')) {
        final aiDefaults = data['aiDefaults'] as Map<String, dynamic>;
        final prefs = await SharedPreferences.getInstance();
        final chatModelId = aiDefaults['defaultChatModelId'] as String? ?? '';
        final visionModelId = aiDefaults['defaultVisionModelId'] as String? ?? '';
        if (chatModelId.isNotEmpty) {
          await prefs.setString('default_chat_model_id', chatModelId);
        }
        if (visionModelId.isNotEmpty) {
          await prefs.setString('default_vision_model_id', visionModelId);
        }
      }

      return (true, '设置已恢复');
    } catch (e) {
      return (false, '导入失败：$e');
    }
  }
}
