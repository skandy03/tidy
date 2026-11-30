import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// 服务端返回非 2xx 时抛出；message 优先取 {"detail": ...} 的 detail 文本。
class ApiException implements Exception {
  final int statusCode;
  final String message;
  ApiException(this.statusCode, this.message);

  @override
  String toString() => message.isEmpty ? '请求失败（$statusCode）' : message;
}

/// 单例 API 客户端：持有 baseUrl 与 token，自动带 Bearer 认证。
class ApiClient {
  ApiClient._();
  static final ApiClient instance = ApiClient._();

  /// 所有请求的统一超时：超时抛 ApiException 而不是永远挂起
  /// （挂起表现为界面「假死」——点了没反应也不报错）。
  static const Duration _timeout = Duration(seconds: 20);

  final http.Client _client = http.Client();

  String _baseUrl = '';
  String _token = '';

  String get baseUrl => _baseUrl;
  String get token => _token;
  bool get hasToken => _token.isNotEmpty;

  /// 401 时触发，main.dart 监听后跳转服务器配置页。
  final ValueNotifier401 onUnauthorized = ValueNotifier401();

  /// 从 shared_preferences 读取 serverUrl / token。应在 app 启动时调用。
  Future<void> loadFromPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    _baseUrl = _normalize(prefs.getString('serverUrl') ?? '');
    _token = prefs.getString('token') ?? '';
  }

  Future<void> setServerUrl(String url) async {
    _baseUrl = _normalize(url);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('serverUrl', _baseUrl);
  }

  Future<void> setToken(String token) async {
    _token = token;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('token', token);
  }

  Future<void> clearToken() async {
    _token = '';
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('token');
    await prefs.remove('username');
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
    return Uri.parse('$base$p').replace(queryParameters: query);
  }

  Map<String, String> _headers({Map<String, String>? extra}) {
    final h = <String, String>{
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
      onUnauthorized.value = onUnauthorized.value + 1;
      throw ApiException(401, '登录已过期，请重新配置服务器');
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
      throw ApiException(response.statusCode, detail);
    }
    return _decodeBody(response);
  }

  /// 统一超时包装：任何请求 20 秒无响应即抛错，绝不无限等待
  Future<T> _guard<T>(Future<T> future) async {
    try {
      return await future.timeout(_timeout);
    } on TimeoutException {
      throw ApiException(
          0, '请求超时（20 秒无响应）：请检查手机与服务器网络是否互通、服务器是否在线');
    }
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

  Future<dynamic> delete(String path, [Map<String, String>? query]) async {
    final r = await _guard(_client.delete(_uri(path, query), headers: _headers()));
    return _check(r);
  }

  /// multipart 上传，字段名 [fileField]（服务器图片上传固定为 file）。
  Future<dynamic> uploadFile(
    String path,
    File file, {
    String fileField = 'file',
  }) async {
    final request = http.MultipartRequest('POST', _uri(path))
      ..headers.addAll(_headers())
      ..files.add(await http.MultipartFile.fromPath(fileField, file.path));
    final streamed = await _guard(_client.send(request));
    final response = await _guard(http.Response.fromStream(streamed));
    return _check(response);
  }

  /// 下载二进制（导出 zip / 图片），需鉴权时走这里。
  Future<http.Response> getBytes(String path,
      [Map<String, String>? query]) async {
    final r = await _guard(_client.get(_uri(path, query), headers: _headers()));
    // 不走 _check：二进制响应由调用方按 statusCode 处理
    if (r.statusCode == 401) {
      onUnauthorized.value = onUnauthorized.value + 1;
      throw ApiException(401, '登录已过期，请重新配置服务器');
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
