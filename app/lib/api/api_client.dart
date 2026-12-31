import 'dart:async';
import 'package:flutter/foundation.dart';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../utils/network_policy.dart';
import '../utils/prefs_namespace.dart';

/// 服务端返回非 2xx 时抛出；message 优先取 {"detail": ...} 的 detail 文本。
class ApiException implements Exception {
  final int statusCode;
  final String message;
  /// v1.13.6：保留响应头（如 X-Tidy-Rate-Reason），供 AI 网关识别配额 429。
  final Map<String, String> headers;
  ApiException(this.statusCode, this.message, [this.headers = const {}]);

  @override
  String toString() => message.isEmpty ? '请求失败（$statusCode）' : message;
}

/// 连通性探测结果。探测过程不抛异常，失败原因放在 [message]。
class HealthCheckResult {
  final bool ok;
  final int elapsedMs;
  final String? message;

  /// v1.15.0 A5（R6）：服务端 /api/health 声明的 `min_client_version`。
  /// 旧服务端无该字段 / 非字符串 / 非 JSON 时为 null（调用方宽容跳过）。
  final String? minClientVersion;

  const HealthCheckResult({
    required this.ok,
    required this.elapsedMs,
    this.message,
    this.minClientVersion,
  });

  String get elapsedText => '${(elapsedMs / 1000).toStringAsFixed(1)}s';
}

/// 单例 API 客户端：持有 baseUrl 与 token，自动带 Bearer 认证。
class ApiClient {
  ApiClient._();
  static final ApiClient instance = ApiClient._();

  /// 所有请求的统一超时：超时抛 ApiException 而不是永远挂起
  /// （挂起表现为界面「假死」——点了没反应也不报错）。
  static const Duration _timeout = Duration(seconds: 20);

  /// v1.13.14 第 4 项：大文件端点（导入/导出）专用长超时——5000 件备份导入
  /// 20 秒固定超时会假失败，改为 5 分钟且不打断操作。
  static const Duration longTimeout = Duration(minutes: 5);

  final http.Client _client = http.Client();

  String _baseUrl = '';
  String _token = '';

  String get baseUrl => _baseUrl;
  String get token => _token;
  bool get hasToken => _token.isNotEmpty;

  /// v1.13.8 第 7 项：401 通知闩锁——启动期并发 401 只触发一次 teardown。
  bool _unauthorizedNotified = false;

  /// 401 时触发，main.dart 监听后跳转服务器配置页。
  final ValueNotifier401 onUnauthorized = ValueNotifier401();

  /// 从 shared_preferences 读取 serverUrl / token。应在 app 启动时调用。
  Future<void> loadFromPrefs() async {
    final prefs = await NamespacedPrefs.getInstance();
    _baseUrl = _normalize(prefs.getString('serverUrl') ?? '');
    _token = prefs.getString('token') ?? '';
  }

  Future<void> setServerUrl(String url) async {
    _baseUrl = _normalize(url);
    _unauthorizedNotified = false;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setString('serverUrl', _baseUrl);
  }

  Future<void> setToken(String token) async {
    _token = token;
    _unauthorizedNotified = false;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setString('token', token);
  }

  Future<void> clearToken() async {
    _token = '';
    // v1.13.9 第 14 项：清凭证后必须复位闩锁，否则重新登录后的首个 401 不再触发跳转
    _unauthorizedNotified = false;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.remove('token');
    await prefs.remove('username');
  }

  /// v1.9.4 I10：切换服务器时整套换地址/凭证（多服务器档案），一次写入避免中间态。
  Future<void> switchServer({
    required String url,
    required String token,
    required String username,
  }) async {
    _baseUrl = _normalize(url);
    _token = token;
    // v1.13.9 第 14 项：切换服务器必须复位闩锁——新服务器的 401 需重新通知，
    // 否则沿用旧服务器的「已通知」状态，用户卡在旧页无法被踢回服务器配置页
    _unauthorizedNotified = false;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setString('serverUrl', _baseUrl);
    if (token.isNotEmpty) {
      await prefs.setString('token', token);
    } else {
      await prefs.remove('token');
    }
    if (username.isNotEmpty) {
      await prefs.setString('username', username);
    } else {
      await prefs.remove('username');
    }
  }

  String _normalize(String url) {
    var u = url.trim();
    if (u.isNotEmpty && !u.endsWith('/')) u = '$u/';
    return u;
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = _baseUrl.endsWith('/')
        ? _baseUrl.substring(0, _baseUrl.length - 1)
        : _baseUrl;
    final p = path.startsWith('/') ? path : '/$path';
    final uri = Uri.parse('$base$p').replace(queryParameters: query);
    // v1.13.13 第 5 项：公网明文闸——http 仅允许局域网/本机地址，公网必须 https
    _assertCleartextAllowed(uri);
    return uri;
  }

  /// v1.13.13 第 5 项（F2/A8）：Android 侧 XML 保留全局明文放行（`<domain>` 不支持 CIDR），
  /// 把「公网禁明文」下沉到这里统一闸；私网/回环/CGNAT/ULA 等局域网地址不受影响。
  void _assertCleartextAllowed(Uri uri) {
    if (uri.scheme.toLowerCase() == 'http' && !isCleartextAllowed(uri)) {
      throw ApiException(0, cleartextBlockedMessage);
    }
  }

  // v1.13.8 第 6 项：客户端版本头，供服务端识别低版本客户端
  // v1.15.4 A10：与 pubspec / 服务端版本对齐（此前停在 1.15.2 未随 v1.15.3 升级）
  static const String clientVersion = '1.15.4';

  Map<String, String> _headers({Map<String, String>? extra}) {
    final h = <String, String>{
      'X-Tidy-Client-Version': clientVersion,
      if (_token.isNotEmpty) 'Authorization': 'Bearer $_token',
      ...?extra,
    };
    return h;
  }

  dynamic _decodeBody(http.Response response) {
    if (response.bodyBytes.isEmpty) return null;
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } catch (_) {
      return response.body;
    }
  }

  dynamic _check(http.Response response) {
    if (response.statusCode == 401) {
      // v1.13.8 第 7 项：401 闩锁，避免并发 401 多次触发跳转/teardown。
      if (!_unauthorizedNotified) {
        _unauthorizedNotified = true;
        onUnauthorized.value = onUnauthorized.value + 1;
      }
      // v6：优先透传服务端 detail——token_version 失效时是"权限已变更，请重新登录"，
      // 与普通"登录已过期"区分（5.1 降级路径口径）。
      // v1.13.13 第 4 项：兜底文案统一为「登录已失效，请重新登录」——
      // 401 多数是 token 失效/权限变更，不再是「密码错了」，别再引导去改服务器地址。
      final body = _decodeBody(response);
      final detail = (body is Map && body['detail'] is String)
          ? body['detail'] as String
          : '登录已失效，请重新登录';
      throw ApiException(401, detail, response.headers);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = _decodeBody(response);
      var detail = '';
      if (body is Map && body['detail'] != null) {
        final d = body['detail'];
        detail = d is String ? d : jsonEncode(d);
      } else if (body is String && body.isNotEmpty) {
        detail = body;
      } else {
        detail = '请求失败（${response.statusCode}）';
      }
      throw ApiException(response.statusCode, detail, response.headers);
    }
    return _decodeBody(response);
  }

  /// 统一超时包装：任何请求 20 秒无响应即抛错，绝不无限等待。
  /// v1.13.14 第 4 项：[timeout] 可按端点覆盖（大文件导入/导出走 [longTimeout]）。
  Future<T> _guard<T>(Future<T> future, {Duration? timeout}) async {
    final limit = timeout ?? _timeout;
    try {
      return await future.timeout(limit);
    } on TimeoutException {
      throw ApiException(
          0, '请求超时（${limit.inSeconds} 秒无响应）：请检查手机与服务器网络是否互通、服务器是否在线');
    }
  }

  /// 用**指定地址**做免鉴权连通性探测（`GET /api/health`）。
  ///
  /// - 不读也不写 SharedPreferences：纯探测，用于「连接服务器」页的手动测试，
  ///   因此输入框里改了地址、还没保存也能先验证通不通；
  /// - 不走 [_check]，所以**绝不会**触发 [onUnauthorized]（health 免鉴权，与 token 无关）；
  /// - 超时默认 6 秒，弱网下快速给出结论而不是长时间转圈。
  Future<HealthCheckResult> checkHealthAt(
    String rawUrl, {
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) {
      return const HealthCheckResult(
          ok: false, elapsedMs: 0, message: '请先填写服务器地址');
    }
    var base = _normalize(trimmed);
    if (base.endsWith('/')) base = base.substring(0, base.length - 1);
    final uri = Uri.tryParse('$base/api/health');
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return const HealthCheckResult(
          ok: false, elapsedMs: 0, message: '服务器地址格式不正确');
    }
    // v1.13.13 第 5 项：公网明文闸——连接测试同样拒绝公网 http，提前给出原因
    if (uri.scheme.toLowerCase() == 'http' && !isCleartextAllowed(uri)) {
      return const HealthCheckResult(
          ok: false, elapsedMs: 0, message: cleartextBlockedMessage);
    }

    final sw = Stopwatch()..start();
    try {
      final r = await _client.get(uri).timeout(timeout);
      sw.stop();
      if (r.statusCode >= 200 && r.statusCode < 300) {
        // v1.15.0 A5（R6）：/api/health 带 min_client_version，供启动升级引导比对。
        // 旧服务端无该字段 / 非 JSON / 非字符串 → null（宽容跳过，不误报）。
        String? minClient;
        try {
          final body = jsonDecode(utf8.decode(r.bodyBytes));
          if (body is Map && body['min_client_version'] is String) {
            minClient = body['min_client_version'] as String;
          }
        } catch (_) {
          // 非 JSON（旧服务端 / 反代错误页）：保持 null
        }
        return HealthCheckResult(
          ok: true,
          elapsedMs: sw.elapsedMilliseconds,
          minClientVersion: minClient,
        );
      }
      if (r.statusCode == 404) {
        return HealthCheckResult(
          ok: false,
          elapsedMs: sw.elapsedMilliseconds,
          message: '能连上，但该地址不是本应用的服务（/api/health 返回 404）',
        );
      }
      return HealthCheckResult(
        ok: false,
        elapsedMs: sw.elapsedMilliseconds,
        message: '服务器返回 ${r.statusCode}',
      );
    } on TimeoutException {
      sw.stop();
      return HealthCheckResult(
        ok: false,
        elapsedMs: sw.elapsedMilliseconds,
        message: '连接超时（${timeout.inSeconds} 秒无响应）',
      );
    } on HandshakeException catch (e) {
      sw.stop();
      debugPrint('健康检查握手失败: $e');
      return HealthCheckResult(
        ok: false,
        elapsedMs: sw.elapsedMilliseconds,
        message: classifyHandshakeError(e.toString()) ??
            'HTTPS 握手失败，请检查服务器 TLS 配置',
      );
    } on SocketException catch (e) {
      sw.stop();
      return HealthCheckResult(
        ok: false,
        elapsedMs: sw.elapsedMilliseconds,
        message: '无法连接服务器：${e.osError?.message ?? e.message}',
      );
    } catch (e) {
      sw.stop();
      debugPrint('健康检查失败: $e');
      return HealthCheckResult(
        ok: false,
        elapsedMs: sw.elapsedMilliseconds,
        message: '无法连接服务器，请检查地址与网络',
      );
    }
  }

  /// 用当前已保存的 baseUrl 做连通性探测，供启动预检使用。
  Future<HealthCheckResult> checkHealth({
    Duration timeout = const Duration(seconds: 6),
  }) =>
      checkHealthAt(_baseUrl, timeout: timeout);

  /// v6：用**指定地址**请求免鉴权公开端点（如 /api/auth/status），
  /// 不读取也不改写已保存的 serverUrl/token——连接页输入框改了地址、
  /// 还没保存也能探测。失败抛 ApiException/超时，由调用方处理。
  Future<dynamic> getAt(String rawUrl, String path) async {
    var base = _normalize(rawUrl);
    if (base.endsWith('/')) base = base.substring(0, base.length - 1);
    final p = path.startsWith('/') ? path : '/$path';
    final uri = Uri.parse('$base$p');
    _assertCleartextAllowed(uri);
    final r = await _guard(_client.get(
      uri,
      headers: const {'Content-Type': 'application/json'},
    ));
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw ApiException(r.statusCode, '请求失败（${r.statusCode}）');
    }
    return _decodeBody(r);
  }

  /// [extraHeaders] 用于图书查询等需要附加请求头的场景（如 X-Book-Config）。
  Future<dynamic> get(String path,
      [Map<String, String>? query, Map<String, String>? extraHeaders]) async {
    final r =
        await _guard(_client.get(_uri(path, query), headers: _headers(extra: extraHeaders)));
    return _check(r);
  }

  Future<dynamic> post(String path, Map<String, dynamic> body) async {
    final r = await _guard(_client.post(
      _uri(path),
      headers: _headers(extra: {'Content-Type': 'application/json'}),
      body: jsonEncode(body),
    ));
    return _check(r);
  }

  /// v1.13.10 第 12 项：批量修复端点 body 是 JSON 数组，post 只收 Map，故补原始体入口。
  Future<dynamic> postJson(String path, Object body) async {
    final r = await _guard(_client.post(
      _uri(path),
      headers: _headers(extra: {'Content-Type': 'application/json'}),
      body: jsonEncode(body),
    ));
    return _check(r);
  }

  Future<dynamic> postForm(String path, Map<String, String> fields) async {
    final r = await _guard(_client.post(_uri(path), headers: _headers(), body: fields));
    return _check(r);
  }

  Future<dynamic> put(String path, Map<String, dynamic> body) async {
    final r = await _guard(_client.put(
      _uri(path),
      headers: _headers(extra: {'Content-Type': 'application/json'}),
      body: jsonEncode(body),
    ));
    return _check(r);
  }

  Future<dynamic> patch(String path, Map<String, dynamic> body) async {
    final r = await _guard(_client.patch(
      _uri(path),
      headers: _headers(extra: {'Content-Type': 'application/json'}),
      body: jsonEncode(body),
    ));
    return _check(r);
  }

  Future<dynamic> delete(String path, [Map<String, String>? query]) async {
    final r = await _guard(_client.delete(_uri(path, query), headers: _headers()));
    return _check(r);
  }

  /// v1.13.6：带 JSON body 的 DELETE（家庭动态 owner-only 删除）。
  Future<dynamic> deleteWithBody(String path, Map<String, dynamic> body) async {
    final request = http.Request('DELETE', _uri(path))
      ..headers.addAll(_headers(extra: {'Content-Type': 'application/json'}))
      ..body = jsonEncode(body);
    final streamed = await _guard(_client.send(request));
    return _check(await http.Response.fromStream(streamed));
  }

  /// multipart 上传，字段名 [fileField]（服务器图片上传固定为 file）。
  /// v1.9.1 D：[fields] 附带额外表单字段（如 preserve_exif=true）。
  Future<dynamic> uploadFile(
    String path,
    File file, {
    String fileField = 'file',
    Map<String, String> fields = const {},
    Duration? timeout,
  }) async {
    final request = http.MultipartRequest('POST', _uri(path))
      ..headers.addAll(_headers())
      ..fields.addAll(fields)
      ..files.add(await http.MultipartFile.fromPath(fileField, file.path));
    final streamed = await _guard(_client.send(request), timeout: timeout);
    final response = await _guard(http.Response.fromStream(streamed), timeout: timeout);
    return _check(response);
  }

  /// 下载二进制（导出 zip / 图片），需鉴权时走这里。
  /// v1.13.14 第 4 项：[timeout] 可覆盖默认 20 秒（导出走 [longTimeout]）。
  Future<http.Response> getBytes(String path,
      [Map<String, String>? query, Duration? timeout]) async {
    final r = await _guard(_client.get(_uri(path, query), headers: _headers()),
        timeout: timeout);
    // 不走 _check：二进制响应由调用方按 statusCode 处理
    if (r.statusCode == 401) {
      // v1.13.9 第 14 项：getBytes 也走同一把 401 闩锁（此前直接 +1，
      // 图片/导出下载并发 401 会重复触发跳转与 teardown）
      if (!_unauthorizedNotified) {
        _unauthorizedNotified = true;
        onUnauthorized.value = onUnauthorized.value + 1;
      }
      throw ApiException(401, '登录已失效，请重新登录');
    }
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw ApiException(r.statusCode, '下载失败（${r.statusCode}）');
    }
    return r;
  }

  void dispose() => _client.close();
}

/// 简化的 401 通知器（避免引入 flutter 依赖到纯 dart 层）。
class ValueNotifier401 {
  int _value = 0;
  int get value => _value;
  set value(int v) {
    _value = v;
    for (final cb in List<_Sub>.from(_listeners)) {
      cb.fn(v);
    }
  }

  final List<_Sub> _listeners = [];

  void addListener(void Function(int) fn) {
    _listeners.add(_Sub(fn));
  }

  void removeListener(void Function(int) fn) {
    _listeners.removeWhere((s) => identical(s.fn, fn));
  }
}

class _Sub {
  final void Function(int) fn;
  _Sub(this.fn);
}
