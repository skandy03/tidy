import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

/// shared_preferences 持久化封装：AI 配置 + 服务器连接信息。
/// 原 AiProviders/AiModels 表改为本地 JSON 存储。
class PrefsStore {
  static const String _keyAiProviders = 'ai_providers_json';
  static const String _keyAiModels = 'ai_models_json';
  static const String keyServerUrl = 'serverUrl';
  static const String keyToken = 'token';
  static const String keyUsername = 'username';

  Future<SharedPreferences> _prefs() => SharedPreferences.getInstance();

  // ---------- AI providers ----------

  Future<List<AiProvider>> loadAiProviders() async {
    final prefs = await _prefs();
    final raw = prefs.getString(_keyAiProviders);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .map((e) => AiProvider.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveAiProviders(List<AiProvider> providers) async {
    final prefs = await _prefs();
    await prefs.setString(
        _keyAiProviders, jsonEncode(providers.map((p) => p.toJson()).toList()));
  }

  // ---------- AI models ----------

  Future<List<AiModel>> loadAiModels() async {
    final prefs = await _prefs();
    final raw = prefs.getString(_keyAiModels);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .map((e) => AiModel.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveAiModels(List<AiModel> models) async {
    final prefs = await _prefs();
    await prefs.setString(
        _keyAiModels, jsonEncode(models.map((m) => m.toJson()).toList()));
  }

  // ---------- 服务器连接信息 ----------

  Future<String> getServerUrl() async {
    final prefs = await _prefs();
    return prefs.getString(keyServerUrl) ?? '';
  }

  Future<void> setServerUrl(String url) async {
    final prefs = await _prefs();
    await prefs.setString(keyServerUrl, url);
  }

  Future<String> getToken() async {
    final prefs = await _prefs();
    return prefs.getString(keyToken) ?? '';
  }

  Future<void> setToken(String token) async {
    final prefs = await _prefs();
    await prefs.setString(keyToken, token);
  }

  Future<String> getUsername() async {
    final prefs = await _prefs();
    return prefs.getString(keyUsername) ?? '';
  }

  Future<void> setUsername(String username) async {
    final prefs = await _prefs();
    await prefs.setString(keyUsername, username);
  }

  Future<void> clearAuth() async {
    final prefs = await _prefs();
    await prefs.remove(keyToken);
    await prefs.remove(keyUsername);
  }
}
