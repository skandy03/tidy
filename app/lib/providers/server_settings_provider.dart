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
  String _nickname = '';
  bool _initialized = false;

  String get serverUrl => _serverUrl;
  String get username => _username;
  String get nickname => _nickname.isNotEmpty ? _nickname : _username;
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
        final n = data['nickname']?.toString() ?? '';
        _nickname = n;
        await _prefs.setUsername(_username);
        notifyListeners();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// v6：探测系统是否已初始化（公开端点，无需 token）。
  /// 决定连接页是否显示"首用户初始化"入口（5.1 三入口布局）。
  Future<bool> fetchInitialized() async {
    try {
      final data = await _api.get('/api/auth/status');
      return data is Map && data['initialized'] == true;
    } catch (_) {
      // 探测失败按已初始化处理：避免误导首用户进注册
      return true;
    }
  }

  /// v6：用指定地址探测初始化状态（不改当前连接配置）。
  Future<bool> fetchInitializedAt(String serverUrl) async {
    final data = await _api.getAt(serverUrl, '/api/auth/status');
    return data is Map && data['initialized'] == true;
  }

  /// v6：邀请码注册（决策 2）——建号 + 入家庭一步完成，成功即登录。
  Future<void> joinByInvite(
    String serverUrl,
    String inviteCode,
    String username,
    String password,
    String nickname,
  ) async {
    await _api.setServerUrl(serverUrl);
    final data = await _api.post('/api/auth/join', {
      'invite_code': inviteCode.trim().toUpperCase(),
      'username': username,
      'password': password,
      'nickname': nickname,
    });
    final token = data is Map ? (data['access_token']?.toString() ?? '') : '';
    if (token.isEmpty) throw ApiException(500, '加入响应缺少 access_token');
    await _api.setToken(token);
    await _prefs.setUsername(username);
    _serverUrl = _api.baseUrl;
    _token = token;
    _username = username;
    _nickname = nickname;
    notifyListeners();
  }

  /// v6：已登录用户凭邀请码加入已有家庭（验收 14）。
  Future<void> joinHouseByInvite(String inviteCode) async {
    final data = await _api.post('/api/houses/join', {
      'invite_code': inviteCode.trim().toUpperCase(),
    });
    // HouseOut 返回后由 HouseProvider 重新拉列表展示
    debugPrint('joinHouseByInvite ok: ${data is Map ? data['name'] : ''}');
    notifyListeners();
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
