import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../models/models.dart';
import '../services/logout_cleanup.dart';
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

  /// v1.13.11 第 10 项（F7）：登出完成信号。根状态机（`_AuthGate`）监听后走与
  /// 401 同一条回退路径——卸载主界面树、落回登录页；否则登出后仍停在主界面。
  final ValueNotifier<int> onLoggedOut = ValueNotifier<int>(0);

  @override
  void dispose() {
    onLoggedOut.dispose();
    super.dispose();
  }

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
    _currentProfile = _findProfile(_serverUrl, _username);
    _initialized = true;
    notifyListeners();
  }

  /// v1.13.11 第 10 项（F7）：档案键带上账号（同服务器双账号各一条档案）。
  /// `username` 为空表示「未登录占位档案」（手工添加、尚未登录过），键退化为仅地址。
  ServerProfile? _findProfile(String url, String username) {
    final key = _normalizeKey(url, username);
    if (key.isEmpty) return null;
    for (final p in _profiles) {
      if (p.key == key) return p;
    }
    // 兼容：同地址只有一条档案（未带账号 / 账号已清）时仍视为同一条，
    // 避免登出后 currentProfile 变 null、界面丢失「当前服务器」提示。
    final base = _normalizeKey(url);
    if (base.isEmpty) return null;
    final sameUrl = _profiles.where((p) => _normalizeKey(p.url) == base).toList();
    return sameUrl.length == 1 ? sameUrl.first : null;
  }

  String _normalizeKey(String url, [String username = '']) {
    var u = url.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    final base = u.toLowerCase();
    final acct = username.trim().toLowerCase();
    return acct.isEmpty ? base : '$base|$acct';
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

  /// v1.15.0 A3（G12）：切换服务器档案后的整组重载钩子（main.dart 注入）。
  /// switchTo 末尾显式 await 它——把 House/Space/Item 等 provider 的旧服务器
  /// 缓存清掉并按新服务器重新拉取，避免切档后界面还挂着上一台服务器的数据。
  Future<void> Function()? onServerSwitched;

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
    final target =
        _profiles.firstWhere((p) => p.key == profile.key, orElse: () => profile);
    await _api.switchServer(
        url: target.url, token: target.token, username: target.username);
    _serverUrl = _api.baseUrl;
    _token = target.token;
    _username = target.username;
    _currentProfile = _findProfile(_serverUrl, _username);
    // 最近使用时间更新
    if (_currentProfile != null) {
      final idx = _profiles.indexWhere((p) => p.key == _currentProfile!.key);
      if (idx >= 0) {
        _profiles[idx] = _profiles[idx].copyWith(lastUsed: DateTime.now());
        await _prefs.saveServerProfiles(_profiles);
      }
    }
    notifyListeners();
    // v1.15.0 A3（G12）：显式 await 整组重载（清旧服务器缓存 → 按新服务器拉取）。
    // 重载失败不回滚切档本身（凭证已换成新服务器，界面停留在空态优于留在旧服务器）。
    final reload = onServerSwitched;
    if (reload != null) {
      try {
        await reload();
      } catch (e) {
        debugPrint('切换服务器后重载数据失败: $e');
      }
    }
  }

  /// 新增或按「地址 + 账号」更新档案（登录成功后调用，token 按账号隔离）。
  Future<void> _upsertProfile({
    required String label,
    required String url,
    required String username,
    required String token,
    bool touch = true,
  }) async {
    final key = _normalizeKey(url, username);
    if (key.isEmpty) return;
    // 无账号也无 token 的写回是空操作（登出后切档会走到这里），
    // 若照常新增会留下一条只有地址的空档案。
    if (username.trim().isEmpty && token.trim().isEmpty) return;
    var idx = _profiles.indexWhere((p) => p.key == key);
    if (idx < 0 && username.trim().isNotEmpty) {
      // 手工添加的占位档案（只有地址、从未登录）→ 升级成带账号的档案，
      // 不再残留一条「地址」空档案与登录后的账号档案并存。
      idx = _profiles.indexWhere((p) =>
          _normalizeKey(p.url) == _normalizeKey(url) &&
          p.username.trim().isEmpty);
    }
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
    // 已存在同地址档案则不重复（手工档案没有账号，按地址判重）
    if (_profiles.any((p) => _normalizeKey(p.url) == key)) return;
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

  /// v1.14.0 F2-V1：最近一次显式连接验证的时间与结果（未验证 / 已验证 / 失败）。
  /// 仅内存态：重启后回到「未验证」，不把猜测的「已连接」当成已验证。
  DateTime? lastVerifiedAt;
  bool? lastVerifyFailed;

  /// 测试连接 + 校验 token：GET /api/auth/me。
  Future<bool> testConnection() async {
    try {
      final data = await _api.get('/api/auth/me');
      if (data is Map && data['username'] != null) {
        _username = data['username'].toString();
        final n = data['nickname']?.toString() ?? '';
        _nickname = n;
        await _prefs.setUsername(_username);
        lastVerifiedAt = DateTime.now();
        lastVerifyFailed = false;
        notifyListeners();
        return true;
      }
      lastVerifiedAt = null;
      lastVerifyFailed = true;
      notifyListeners();
      return false;
    } catch (_) {
      lastVerifiedAt = null;
      lastVerifyFailed = true;
      notifyListeners();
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

  /// 登出：清除 token 与个人态本地数据，保留 serverUrl 与档案列表。
  /// v1.13.11 第 10 项（F7）：
  /// - 清本机个人态键（AI/扫码 Key、已读状态、搜索历史、购物清单…）+ 撤销排程通知；
  /// - 档案只清 token、保留账号标识（档案键带账号，同服务器双账号各自一条）；
  /// - 结束时发 onLoggedOut，根状态机卸载主界面树并落回登录页。
  Future<void> logout() async {
    await _api.clearToken();
    await _prefs.clearAuth();
    _token = '';
    _username = '';
    try {
      await LogoutCleanup.run();
    } catch (e) {
      debugPrint('登出清理本地数据失败: $e');
    }
    // v1.9.4 I10：档案里的 token 也清掉，地址与列表保留
    if (_currentProfile != null) {
      final idx = _profiles.indexWhere((p) => p.key == _currentProfile!.key);
      if (idx >= 0) {
        _profiles[idx] = _profiles[idx].copyWith(token: '');
        await _prefs.saveServerProfiles(_profiles);
      }
    }
    onLoggedOut.value = onLoggedOut.value + 1;
    notifyListeners();
    // v1.15.0 A3：登出后必须处于「未配置」态——根状态机据此卸载五 Tab 主界面树
    // 落回登录页，而不是停在空壳主界面。
    assert(!isConfigured, '登出后仍处于已配置状态，根导航不会回到登录页');
  }

  /// 服务器地址变更后刷新内存态（不重新请求）。
  void refreshFromClient() {
    _serverUrl = _api.baseUrl;
    _token = _api.hasToken ? _api.token : '';
    notifyListeners();
  }
}
