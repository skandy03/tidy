import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import '../services/prefs_store.dart';
import '../pages/add/item_template_store.dart';

/// 本地设置备份：只覆盖 shared_preferences 中的设置（扫码配置、AI 配置等），
/// 不含业务数据（业务数据由服务器管理，走"数据导出/导入"）。
class SettingsBackupService {
  final PrefsStore _prefs = PrefsStore();
  // 本次导入建立的「备份旧模型 UUID → 本地实际 id」映射（供 aiDefaults 重映射）
  Map<String, String> _modelIdMap = const {};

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
      // v1.11.3
      'backupProvider': prefs.getString('barcode_backup_provider') ?? 'apizero-pro',
      'intlFallbackEnabled': prefs.getBool('barcode_intl_fallback_enabled') ?? true,
      'upcitemdbEnabled': prefs.getBool('barcode_upcitemdb_enabled') ?? false,
      // v1.11.4 F1：国际源总开关（真父子层级；缺字段默认开）
      'intlMasterEnabled': prefs.getBool('barcode_intl_master_enabled') ?? true,
      // v1.12.0 C3：扫码双路开关（缺字段默认开）
      'useLocal': prefs.getBool('barcode_use_local') ?? true,
      'useServer': prefs.getBool('barcode_use_server') ?? true,
      'bookSvcUrl': prefs.getString('book_svc_url') ?? '',
      'bookSourceConfig': prefs.getString('book_source_config') ?? '',
      // v1.12.2：图书免 Key 本机兜底开关（缺字段默认开）
      'bookLocalFallback': prefs.getBool('book_local_fallback') ?? true,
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

    // v1.11.2 2.4：显式候选链（JSON 字符串；家庭链配置存本机，备份不携带家庭 Key）
    data['aiCandidates'] = {
      'chatCandidates': prefs.getString('ai_chat_candidates') ?? '',
      'visionCandidates': prefs.getString('ai_vision_candidates') ?? '',
    };

    // v1.11.9 改动 1：快速录入模板（纯本机字段预设，不含 id/归属/图片）
    data['itemTemplates'] = await ItemTemplateStore().exportBackup();

    return const JsonEncoder.withIndent('  ').convert(data);
  }

  /// 导入设置从 JSON 字符串。
  /// v1.9.3 G2：返回 (success, message, providers, models)——后两项为本次
  /// 恢复的 AI 提供商/模型数量（备份无对应段时为 -1），供页面结构化提示，
  /// 导入内容可见可核对。
  Future<(bool, String, int, int)> importSettings(String jsonStr) async {
    int providerCount = -1;
    int modelCount = -1;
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
        // v1.11.3：缺字段不写（保持默认）；旧备份无这 3 字段时导入不改变设置
        if (barcode.containsKey('backupProvider')) {
          await prefs.setString(
              'barcode_backup_provider', barcode['backupProvider'] as String);
        }
        if (barcode.containsKey('intlFallbackEnabled')) {
          await prefs.setBool(
              'barcode_intl_fallback_enabled', barcode['intlFallbackEnabled'] == true);
        }
        if (barcode.containsKey('upcitemdbEnabled')) {
          await prefs.setBool(
              'barcode_upcitemdb_enabled', barcode['upcitemdbEnabled'] == true);
        }
        // v1.11.4 F1：国际源总开关。老版本备份无此字段时不强制写，
        // 保持本地现值（与上面 3 字段同一约定）；全新设备走 SettingsProvider 默认值 = 开。
        if (barcode.containsKey('intlMasterEnabled')) {
          await prefs.setBool(
              'barcode_intl_master_enabled', barcode['intlMasterEnabled'] == true);
        }
        // v1.12.0 C3：双路开关（缺字段默认 true）
        await prefs.setBool('barcode_use_local', barcode['useLocal'] != false);
        await prefs.setBool('barcode_use_server', barcode['useServer'] != false);
        if (barcode.containsKey('bookSvcUrl')) {
          await prefs.setString('book_svc_url', barcode['bookSvcUrl'] as String);
        }
        if (barcode.containsKey('bookSourceConfig')) {
          await prefs.setString(
              'book_source_config', barcode['bookSourceConfig'] as String);
        }
        // v1.12.2：缺字段默认 true
        await prefs.setBool(
            'book_local_fallback', barcode['bookLocalFallback'] != false);
      }

      // 导入 AI 提供商 - 按 name 匹配，更新已有或新增
      if (data.containsKey('aiProviders')) {
        final providerList = data['aiProviders'] as List<dynamic>;
        providerCount = providerList.length;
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
        modelCount = modelList.length;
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
        // 模型 id 映射：备份中的旧模型 UUID → 导入后本地实际 id。
        // 匹配到本地同名模型的保留本地 id，新增的沿用备份 id。
        // aiDefaults 写入前必须经此映射，否则重装/换机后默认模型指向
        // 不存在的 UUID，AI 表现为"无法生效"。
        final modelIdMap = <String, String>{};
        for (final mData in modelList) {
          final mMap = Map<String, dynamic>.from(mData as Map);
          final oldProviderId = (mMap['provider_id'] ?? mMap['providerId']) as String;
          final currentProviderId = providerIdMap[oldProviderId] ?? oldProviderId;
          final modelId = (mMap['model_id'] ?? mMap['modelId']) as String;
          final key = '${currentProviderId}_$modelId';
          final oldModelId = mMap['id'] as String;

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
            modelIdMap[oldModelId] = merged[existingIndex].id;
          } else {
            merged.add(imported.copyWith(createdAt: now, updatedAt: now));
            modelIdMap[oldModelId] = imported.id;
          }
        }
        await _prefs.saveAiModels(merged);
        _modelIdMap = modelIdMap;
      }

      // 导入 AI 默认模型设置（id 经映射；映射不到本地模型则不动本地默认值）
      if (data.containsKey('aiDefaults')) {
        final aiDefaults = data['aiDefaults'] as Map<String, dynamic>;
        final prefs = await SharedPreferences.getInstance();
        final models = await _prefs.loadAiModels();
        final modelIds = models.map((m) => m.id).toSet();
        final chatModelId = aiDefaults['defaultChatModelId'] as String? ?? '';
        final visionModelId = aiDefaults['defaultVisionModelId'] as String? ?? '';
        final chatMapped = _modelIdMap[chatModelId] ?? chatModelId;
        final visionMapped = _modelIdMap[visionModelId] ?? visionModelId;
        if (chatMapped.isNotEmpty && modelIds.contains(chatMapped)) {
          await prefs.setString('default_chat_model_id', chatMapped);
        }
        if (visionMapped.isNotEmpty && modelIds.contains(visionMapped)) {
          await prefs.setString('default_vision_model_id', visionMapped);
        }
      }

      // v1.11.2 2.4：候选链导入。新版备份直接带链；旧版备份只有默认模型 →
      // 恢复为链第 1 项（`local:<modelId>`，经模型 UUID→modelId 映射；映射不到留空链）。
      if (data.containsKey('aiCandidates')) {
        final aiCand = data['aiCandidates'] as Map<String, dynamic>;
        final prefs = await SharedPreferences.getInstance();
        if (aiCand.containsKey('chatCandidates')) {
          await prefs.setString(
              'ai_chat_candidates', aiCand['chatCandidates']?.toString() ?? '');
        }
        if (aiCand.containsKey('visionCandidates')) {
          await prefs.setString(
              'ai_vision_candidates', aiCand['visionCandidates']?.toString() ?? '');
        }
      } else if (data.containsKey('aiDefaults')) {
        final aiDefaults = data['aiDefaults'] as Map<String, dynamic>;
        final prefs = await SharedPreferences.getInstance();
        final models = await _prefs.loadAiModels();
        String? chainFirst(String? rawId) {
          if (rawId == null || rawId.isEmpty) return null;
          final id = _modelIdMap[rawId] ?? rawId;
          for (final m in models) {
            if (m.id == id) return 'local:${m.modelId}';
          }
          return null;
        }

        final chat = chainFirst(aiDefaults['defaultChatModelId'] as String?);
        final vision = chainFirst(aiDefaults['defaultVisionModelId'] as String?);
        if (chat != null) {
          await prefs.setString('ai_chat_candidates', jsonEncode([chat]));
        }
        if (vision != null) {
          await prefs.setString('ai_vision_candidates', jsonEncode([vision]));
        }
      }

      // v1.11.9 改动 1：模板导入（替换式；旧备份无此段时保持现状）
      if (data.containsKey('itemTemplates')) {
        final templates = data['itemTemplates'] as List<dynamic>? ?? [];
        await ItemTemplateStore().importBackup(templates);
      }

      // v1.9.3 G2：结构化成功提示——恢复内容可核对
      final parts = <String>[];
      if (providerCount >= 0) parts.add('$providerCount 个 AI 提供商');
      if (modelCount >= 0) parts.add('$modelCount 个模型');
      final message = parts.isEmpty
          ? '设置已恢复'
          : '已恢复 ${parts.join(' · ')}';
      return (true, message, providerCount, modelCount);
    } catch (e) {
      debugPrint('设置备份导入失败: ' + e.toString());
      return (false, '导入失败：文件格式或内容不符合要求', providerCount, modelCount);
    }
  }
}
