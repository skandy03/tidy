import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import '../utils/prefs_namespace.dart';

/// shared_preferences 持久化封装：AI 配置 + 服务器连接信息。
/// 原 AiProviders/AiModels 表改为本地 JSON 存储。
class PrefsStore {
  static const String _keyAiProviders = 'ai_providers_json';
  static const String _keyAiModels = 'ai_models_json';
  static const String keyServerUrl = 'serverUrl';
  static const String keyToken = 'token';
  static const String keyUsername = 'username';
  // v1.9.4 I10：多服务器档案（旧单键保留兼容与回滚）
  static const String _keyServerProfiles = 'serverProfiles';
  // v1.12.2 热敏标签机直印：本机配对记忆（不进服务端）
  static const String keyThermalPrinterMac = 'thermal_printer_mac';
  static const String keyThermalPaperWidth = 'thermal_paper_width';
  static const String keyThermalDensity = 'thermal_density';
  // v1.13.0 F：记住上次选中的可写特征 UUID（同机复现，不再盲取第一个）
  static const String keyThermalFeatureUuid = 'thermal_feature_uuid';
  // v1.13.5：记住上次选择的录入方式（'vision'/'chat'/'barcode'/'order'/'manual'）
  static const String keyLastEntryMode = 'lastEntryMode';
  // v1.15.0 G17：换签升级引导（一次性，看过即不再提示）
  static const String keyUpgradeGuideSeen = 'upgrade_guide_seen';

  Future<SharedPreferences> _prefs() => NamespacedPrefs.getInstance();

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

  // ---------- v1.9.4 I10：多服务器档案 ----------

  Future<List<ServerProfile>> loadServerProfiles() async {
    final prefs = await _prefs();
    final raw = prefs.getString(_keyServerProfiles);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .map((e) => ServerProfile.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveServerProfiles(List<ServerProfile> profiles) async {
    final prefs = await _prefs();
    await prefs.setString(
        _keyServerProfiles, jsonEncode(profiles.map((p) => p.toJson()).toList()));
  }

  /// 首次迁移：旧单份 serverUrl/token/username → 一条「默认服务器」档案。
  /// 仅当档案为空且旧地址存在时生成，老用户零感知。
  Future<List<ServerProfile>> migrateLegacyServer() async {
    var profiles = await loadServerProfiles();
    if (profiles.isNotEmpty) return profiles;
    final prefs = await _prefs();
    final url = prefs.getString(keyServerUrl) ?? '';
    if (url.isEmpty) return profiles;
    profiles = [
      ServerProfile(
        label: '默认服务器',
        url: url,
        token: prefs.getString(keyToken) ?? '',
        username: prefs.getString(keyUsername) ?? '',
        lastUsed: DateTime.now(),
      ),
    ];
    await saveServerProfiles(profiles);
    return profiles;
  }

  // ---------- v1.12.2 热敏直印：本机配对记忆 ----------

  Future<String> getThermalPrinterMac() async {
    final prefs = await _prefs();
    return prefs.getString(keyThermalPrinterMac) ?? '';
  }

  Future<void> setThermalPrinterMac(String mac) async {
    final prefs = await _prefs();
    if (mac.isEmpty) {
      await prefs.remove(keyThermalPrinterMac);
    } else {
      await prefs.setString(keyThermalPrinterMac, mac);
    }
  }

  Future<String> getThermalFeatureUuid() async {
    final prefs = await _prefs();
    return prefs.getString(keyThermalFeatureUuid) ?? '';
  }

  Future<void> setThermalFeatureUuid(String uuid) async {
    final prefs = await _prefs();
    if (uuid.isEmpty) {
      await prefs.remove(keyThermalFeatureUuid);
    } else {
      await prefs.setString(keyThermalFeatureUuid, uuid);
    }
  }

  Future<String> getThermalPaperWidth() async {
    final prefs = await _prefs();
    return prefs.getString(keyThermalPaperWidth) ?? '58mm';
  }

  Future<void> setThermalPaperWidth(String width) async {
    final prefs = await _prefs();
    await prefs.setString(keyThermalPaperWidth, width);
  }

  Future<int> getThermalDensity() async {
    final prefs = await _prefs();
    return prefs.getInt(keyThermalDensity) ?? 160;
  }

  Future<void> setThermalDensity(int threshold) async {
    final prefs = await _prefs();
    await prefs.setInt(keyThermalDensity, threshold);
  }

  // ---------- v1.13.5：录入方式偏好 ----------

  Future<String?> getLastEntryMode() async {
    final prefs = await _prefs();
    return prefs.getString(keyLastEntryMode);
  }

  Future<void> setLastEntryMode(String mode) async {
    final prefs = await _prefs();
    await prefs.setString(keyLastEntryMode, mode);
  }

  // ---------- v1.15.0 G17：换签升级引导 ----------

  Future<bool> getUpgradeGuideSeen() async {
    final prefs = await _prefs();
    return prefs.getBool(keyUpgradeGuideSeen) ?? false;
  }

  Future<void> setUpgradeGuideSeen(bool seen) async {
    final prefs = await _prefs();
    await prefs.setBool(keyUpgradeGuideSeen, seen);
  }
}
