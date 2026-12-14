import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/app_info.dart';

/// 检查结果。
class UpdateCheckResult {
  final bool hasUpdate;
  final String latestVersion;
  final String? error;

  const UpdateCheckResult({
    required this.hasUpdate,
    required this.latestVersion,
    this.error,
  });

  bool get ok => error == null;
}

/// App 内更新检查（D 项 / v1.7.14）。
///
/// 蓝本：上游归巢 NestBack 的 version_checker，同一骨架（GitHub Releases
/// latest → tag 去前缀 → 按段逐位比较），两处升级：
/// ① 24h 缓存——自动检查每天最多打一次 GitHub API（匿名限额 60 次/h）；
/// ② 手动检查（force）不受缓存限制。
///
/// 只做「提示」，不做应用内下载；网络失败静默返回 error，由调用方决定是否呈现。
class UpdateService {
  UpdateService._();

  static const String _apiUrl =
      'https://api.github.com/repos/skandy03/tidy/releases/latest';
  static const String _keyLastCheckMs = 'update_last_check_ms';
  static const String _keyCachedHasUpdate = 'update_cached_has_update';
  static const String _keyCachedLatest = 'update_cached_latest';
  static const Duration _cacheTtl = Duration(hours: 24);
  static const Duration _timeout = Duration(seconds: 5);

  /// 自动检查（启动时调用）：命中 24h 缓存时直接返回缓存结论，不打网络。
  static Future<UpdateCheckResult> checkAuto() => _check(force: false);

  /// 手动检查（关于页「检查更新」）：无视缓存，直接打网络。
  static Future<UpdateCheckResult> checkManual() => _check(force: true);

  /// 读取缓存结论（不发任何请求）：关于页红点用。
  static Future<bool> cachedHasUpdate() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyCachedHasUpdate) ?? false;
  }

  static Future<UpdateCheckResult> _check({required bool force}) async {
    final prefs = await SharedPreferences.getInstance();

    // 缓存命中：24h 内检查过 → 直接回缓存结论（自动检查专用）。
    if (!force) {
      final lastMs = prefs.getInt(_keyLastCheckMs) ?? 0;
      final fresh =
          DateTime.now().millisecondsSinceEpoch - lastMs < _cacheTtl.inMilliseconds;
      if (fresh && lastMs > 0) {
        return UpdateCheckResult(
          hasUpdate: prefs.getBool(_keyCachedHasUpdate) ?? false,
          latestVersion: prefs.getString(_keyCachedLatest) ?? AppInfo.version,
        );
      }
    }

    try {
      final resp = await http.get(
        Uri.parse(_apiUrl),
        headers: {
          'Accept': 'application/vnd.github+json',
          // GitHub REST 要求非空 UA；显式声明不依赖 dart:io 默认值
          'User-Agent': 'tidy-app/${AppInfo.version}',
        },
      ).timeout(_timeout);
      if (resp.statusCode != 200) {
        return const UpdateCheckResult(
            hasUpdate: false, latestVersion: '', error: '无法检查更新');
      }
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final tag = (data['tag_name'] ?? '').toString();
      final latest = tag.startsWith('v') ? tag.substring(1) : tag;

      final hasUpdate = _compareVersions(latest, AppInfo.version) > 0;

      await prefs.setInt(_keyLastCheckMs, DateTime.now().millisecondsSinceEpoch);
      await prefs.setBool(_keyCachedHasUpdate, hasUpdate);
      await prefs.setString(_keyCachedLatest, latest);

      return UpdateCheckResult(hasUpdate: hasUpdate, latestVersion: latest);
    } catch (_) {
      // 网络不通 / 解析失败：静默失败，不更新缓存（下次启动再试）。
      return const UpdateCheckResult(
          hasUpdate: false, latestVersion: '', error: '无法检查更新');
    }
  }

  /// 按段逐位比较（1.7.14 vs 1.7.9）：缺失段按 0 处理。
  static int _compareVersions(String a, String b) {
    final pa = a.split('.').map((p) => int.tryParse(p) ?? 0).toList();
    final pb = b.split('.').map((p) => int.tryParse(p) ?? 0).toList();
    final n = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < n; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va > vb) return 1;
      if (va < vb) return -1;
    }
    return 0;
  }
}
