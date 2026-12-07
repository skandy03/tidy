import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../services/prefs_store.dart';

/// 服务器连接状态：serverUrl / token / username / 登录登出 / 测试连接。
class ServerSettingsProvider extends ChangeNotifier {
  final ApiClient _api;
  final PrefsStore _prefs;

  ServerSettingsProvider(this._api, this._prefs);

  /// 供页面直接构造业务 API（如扫码 deep link 拉取物品详情）。
  ApiClient get api => _api;

  String _serverUrl = '';
  String _token = '';
  String _username = '';
  bool _initialized = false;

  String get serverUrl => _serverUrl;
  String get username => _username;
  bool get isConfigured => _serverUrl.isNotEmpty && _token.isNotEmpty;
  bool get isInitialized => _initialized;

  /// 启动时从 shared_preferences 读取配置到 ApiClient。
  Future<void> init() async {
    await _api.loadFromPrefs();
    _serverUrl = _api.baseUrl;
    _token = _api.hasToken ? _api.token : '';
    _username = await _prefs.getUsername();
    _initialized = true;
    notifyListeners();
  }

  /// 登录：POST /api/auth/login（OAuth2 form-data），成功后保存 token。
  Future<void> login(String serverUrl, String username, String password) async {
    await _api.setServerUrl(serverUrl);
    final data = await _api.postForm('/api/auth/login', {
      'username': username,
      'password': password,
    });
    final token = data is Map ? (data['access_token']?.toString() ?? '') : '';
    if (token.isEmpty) throw ApiException(500, '登录响应缺少 access_token');
    await _api.setToken(token);
    await _prefs.setUsername(username);
    _serverUrl = _api.baseUrl;
    _token = token;
    _username = username;
    notifyListeners();
  }

  /// 首用户注册：POST /api/auth/register，成功即登录。
  Future<void> register(
      String serverUrl, String username, String password) async {
    await _api.setServerUrl(serverUrl);
    final data = await _api.post('/api/auth/register', {
      'username': username,
      'password': password,
    });
    final token = data is Map ? (data['access_token']?.toString() ?? '') : '';
    if (token.isEmpty) throw ApiException(500, '注册响应缺少 access_token');
    await _api.setToken(token);
    await _prefs.setUsername(username);
    _serverUrl = _api.baseUrl;
    _token = token;
    _username = username;
    notifyListeners();
  }

  /// 测试连接 + 校验 token：GET /api/auth/me。
  Future<bool> testConnection() async {
    try {
      final data = await _api.get('/api/auth/me');
      if (data is Map && data['username'] != null) {
        _username = data['username'].toString();
        await _prefs.setUsername(_username);
        notifyListeners();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// 登出：清除 token，保留 serverUrl。
  Future<void> logout() async {
    await _api.clearToken();
    await _prefs.clearAuth();
    _token = '';
    _username = '';
    notifyListeners();
  }

  /// 服务器地址变更后刷新内存态（不重新请求）。
  void refreshFromClient() {
    _serverUrl = _api.baseUrl;
    _token = _api.hasToken ? _api.token : '';
    notifyListeners();
  }
}
