import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../models/models.dart';
import '../services/prefs_store.dart';

/// v1.9.9 A4：登录/注册/邀请码加入失败时的连接态回滚快照。
/// 记录 ApiClient 的地址与凭证、provider 内存态与档案表，供失败时整组还原，
/// 避免「地址已改、档案未更新」的脏状态导致后续请求一律 401。
class _ConnectionSnapshot {
  final String apiBaseUrl;
  final String apiToken;
  final String serverUrl;
  final String token;
  final String username;
  final String nickname;
  final List<ServerProfile> profiles;
  final ServerProfile? currentProfile;

  _ConnectionSnapshot({
    required this.apiBaseUrl,
    required this.apiToken,
    required this.serverUrl,
    required this.token,
    required this.username,
    required this.nickname,
    required this.profiles,
    required this.currentProfile,
  });
}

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

  // v1.9.4 I10：多服务器档案
  List<ServerProfile> _profiles = [];
  ServerProfile? _currentProfile;

  String get serverUrl => _serverUrl;
  String get username => _username;
  String get nickname => _nickname.isNotEmpty ? _nickname : _username;
  bool get isConfigured => _serverUrl.isNotEmpty && _token.isNotEmpty;
  bool get isInitialized => _initialized;
  List<ServerProfile> get profiles => List.unmodifiable(_profiles);
  ServerProfile? get currentProfile => _currentProfile;

  /// 启动时从 shared_preferences 读取配置到 ApiClient。
  Future<void> init() async {
    await _api.loadFromPrefs();
    _serverUrl = _api.baseUrl;
    _token = _api.hasToken ? _api.token : '';
    _username = await _prefs.getUsername();
    // v1.9.4 I10：迁移旧单地址为首条档案，并定位当前使用的档案
    _profiles = await _prefs.migrateLegacyServer();
    _currentProfile = _findProfileByUrl(_serverUrl);
    _initialized = true;
    notifyListeners();
  }

  ServerProfile? _findProfileByUrl(String url) {
    final key = _normalizeKey(url);
    if (key.isEmpty) return null;
    for (final p in _profiles) {
      if (p.key == key) return p;
    }
    return null;
  }

  String _normalizeKey(String url) {
    var u = url.trim();
    while (u.endsWith('/')) u = u.substring(0, u.length - 1);
    return u.toLowerCase();
  }

  // ---- v1.9.9 A4：登录类操作失败回滚 ----

  /// 抓取当前连接态快照——必须在任何 setServerUrl/setToken 之前调用。
  _ConnectionSnapshot _captureSnapshot() => _ConnectionSnapshot(
        apiBaseUrl: _api.baseUrl,
        apiToken: _api.token,
        serverUrl: _serverUrl,
        token: _token,
        username: _username,
        nickname: _nickname,
        profiles: List<ServerProfile>.from(_profiles),
        currentProfile: _currentProfile,
      );

  /// 失败时整组回滚：ApiClient 的 baseUrl/token 一次写回，内存态与档案表复原。
  /// 只在 catch 中调用。
  Future<void> _rollback(_ConnectionSnapshot snap) async {
    await _api.switchServer(
      url: snap.apiBaseUrl,
      token: snap.apiToken,
      username: snap.username,
    );
    _serverUrl = snap.serverUrl;
    _token = snap.token;
    _username = snap.username;
    _nickname = snap.nickname;
    _profiles = snap.profiles;
    _currentProfile = snap.currentProfile;
  }

  /// 切换服务器档案：先把当前凭证存回档案，再整套载入目标档案的地址/凭证。
  /// 不同服务器 token 独立，避免 401 反复掉登录。
  Future<void> switchTo(ServerProfile profile) async {
    // 先把当前登录态写回当前档案（若地址匹配）
    await _upsertProfile(
      label: _currentProfile?.label ?? '默认服务器',
      url: _serverUrl,
      username: _username,
      token: _token,
      touch: false,
    );
    final target = _findProfileByUrl(profile.url) ?? profile;
    await _api.switchServer(
      url: target.url, token: target.token, username: target.username);
    _serverUrl = _api.baseUrl;
    _token = target.token;
    _username = target.username;
    _currentProfile = _findProfileByUrl(_serverUrl);
    // 最近使用时间更新
    if (_currentProfile != null) {
      final idx = _profiles.indexWhere((p) => p.key == _currentProfile!.key);
      if (idx >= 0) {
        _profiles[idx] = _profiles[idx].copyWith(lastUsed: DateTime.now());
        await _prefs.saveServerProfiles(_profiles);
      }
    }
    notifyListeners();
  }

  /// 新增或按地址更新档案（登录成功后调用，token 按地址隔离）。
  Future<void> _upsertProfile({
    required String label,
    required String url,
    required String username,
    required String token,
    bool touch = true,
  }) async {
    final key = _normalizeKey(url);
    if (key.isEmpty) return;
    final idx = _profiles.indexWhere((p) => p.key == key);
    final profile = ServerProfile(
      label: label,
      url: _api.baseUrl.isNotEmpty ? _api.baseUrl : url,
      username: username,
      token: token,
      lastUsed: touch ? DateTime.now() : (_profiles.isEmpty ? DateTime.now() : _profiles[idx >= 0 ? idx : 0].lastUsed),
    );
    if (idx >= 0) {
      _profiles[idx] = profile;
    } else {
      _profiles.add(profile);
    }
    _currentProfile = profile;
    await _prefs.saveServerProfiles(_profiles);
  }

  /// 手动新增档案（不切换当前连接）
  Future<void> addProfile(String label, String url) async {
    final key = _normalizeKey(url);
    if (key.isEmpty) return;
    if (_findProfileByUrl(url) != null) return; // 已存在则不重复
    _profiles.add(ServerProfile(
      label: label.trim().isEmpty ? '未命名服务器' : label.trim(),
      url: url.trim(),
      username: '',
      token: '',
      lastUsed: DateTime.now(),
    ));
    await _prefs.saveServerProfiles(_profiles);
    notifyListeners();
  }

  /// 删除档案；至少保留一条，删除当前使用时切到下一条。
  Future<bool> removeProfile(ServerProfile profile) async {
    if (_profiles.length <= 1) return false;
    final idx = _profiles.indexWhere((p) => p.key == profile.key);
    if (idx < 0) return false;
    final wasCurrent = _currentProfile?.key == profile.key;
    _profiles.removeAt(idx);
    if (wasCurrent) {
      final next = _profiles.isEmpty ? null : _profiles[idx.clamp(0, _profiles.length - 1)];
      if (next != null) await switchTo(next);
    }
    await _prefs.saveServerProfiles(_profiles);
    notifyListeners();
    return true;
  }

  /// 重命名档案
  Future<void> renameProfile(ServerProfile profile, String newLabel) async {
    final idx = _profiles.indexWhere((p) => p.key == profile.key);
    if (idx < 0) return;
    _profiles[idx] = _profiles[idx].copyWith(
        label: newLabel.trim().isEmpty ? profile.label : newLabel.trim());
    await _prefs.saveServerProfiles(_profiles);
    notifyListeners();
  }

  /// 登录：POST /api/auth/login（OAuth2 form-data），成功后保存 token。
  Future<void> login(String serverUrl, String username, String password) async {
    // v1.9.9 A4：先快照，任何一步失败都整组回滚，不留中间态
    final snap = _captureSnapshot();
    try {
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
      // v1.9.4 I10：登录成功 upsert 档案（token 按地址隔离）
      await _upsertProfile(
          label: _currentProfile?.label ?? '默认服务器',
          url: _serverUrl, username: username, token: token);
      notifyListeners();
    } catch (e, st) {
      // 回滚失败不覆盖原始错误（如密码错/断网），保证调用方拿到真实原因
      try {
        await _rollback(snap);
      } catch (_) {}
      Error.throwWithStackTrace(e, st);
    }
  }

  /// 首用户注册：POST /api/auth/register，成功即登录。
  Future<void> register(
      String serverUrl, String username, String password) async {
    // v1.9.9 A4：失败整组回滚（同 login）
    final snap = _captureSnapshot();
    try {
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
      await _upsertProfile(
          label: _currentProfile?.label ?? '默认服务器',
          url: _serverUrl, username: username, token: token);
      notifyListeners();
    } catch (e, st) {
      // 回滚失败不覆盖原始错误（如密码错/断网），保证调用方拿到真实原因
      try {
        await _rollback(snap);
      } catch (_) {}
      Error.throwWithStackTrace(e, st);
    }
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
    // v1.9.9 A4：失败整组回滚（同 login）
    final snap = _captureSnapshot();
    try {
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
      await _upsertProfile(
          label: _currentProfile?.label ?? '默认服务器',
          url: _serverUrl, username: username, token: token);
      notifyListeners();
    } catch (e, st) {
      // 回滚失败不覆盖原始错误（如密码错/断网），保证调用方拿到真实原因
      try {
        await _rollback(snap);
      } catch (_) {}
      Error.throwWithStackTrace(e, st);
    }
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
    // v1.9.4 I10：档案里的 token 也清掉，地址与列表保留
    if (_currentProfile != null) {
      final idx = _profiles.indexWhere((p) => p.key == _currentProfile!.key);
      if (idx >= 0) {
        _profiles[idx] = _profiles[idx].copyWith(token: '', username: '');
        await _prefs.saveServerProfiles(_profiles);
      }
    }
    notifyListeners();
  }

  /// 服务器地址变更后刷新内存态（不重新请求）。
  void refreshFromClient() {
    _serverUrl = _api.baseUrl;
    _token = _api.hasToken ? _api.token : '';
    notifyListeners();
  }
}
