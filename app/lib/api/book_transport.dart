import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api_client.dart';

/// Raised for network failures, timeouts and non-200 responses.
/// Callers catch only this type, so the transport must translate TimeoutException.
class BookSvcUnavailable implements Exception {
  final int statusCode;

  const BookSvcUnavailable(this.statusCode);

  @override
  String toString() => '查书服务不可用（$statusCode）';
}

/// 图书查询传输抽象。
/// 正式版注入 [BookMainTransport]（主服务 /api/books/*，JWT 鉴权）；
/// [BookHttpTransport] 保留给独立 booksvc 验证分支（8631，无鉴权）。
abstract class BookTransport {
  String get baseUrl;

  /// 图书接口路径前缀：主服务为 /api/books，独立 booksvc 为 /api。
  String get booksPrefix;

  Future<dynamic> get(String path,
      [Map<String, String>? query, Map<String, String>? headers]);
}

/// 合并日传输层：图书查询走主服务 /api/books/*（JWT 鉴权 + X-Book-Config）。
///
/// baseUrl 即主服务 serverUrl；请求经 ApiClient 单例自动带 Bearer token，
/// 401 时 ApiClient 会触发全局重新登录流程。
class BookMainTransport implements BookTransport {
  const BookMainTransport();

  @override
  String get baseUrl => ApiClient.instance.baseUrl;

  @override
  String get booksPrefix => '/api/books';

  @override
  Future<dynamic> get(String path,
      [Map<String, String>? query, Map<String, String>? headers]) async {
    try {
      return await ApiClient.instance.get(path, query, headers);
    } on ApiException catch (e) {
      // 统一翻译成 BooksApi/scanner 已处理的类型。
      throw BookSvcUnavailable(e.statusCode);
    }
  }
}

class BookHttpTransport implements BookTransport {
  BookHttpTransport(this.baseUrl);

  @override
  final String baseUrl;

  @override
  String get booksPrefix => '/api';

  @override
  Future<dynamic> get(String path,
      [Map<String, String>? query, Map<String, String>? headers]) async {
    final base = baseUrl.trim();
    if (base.isEmpty) throw const BookSvcUnavailable(0);
    try {
      final normalized = base.endsWith('/') ? base : '$base/';
      final relative = path.startsWith('/') ? path.substring(1) : path;
      final uri = Uri.parse('$normalized$relative').replace(queryParameters: query);
      final response = await http
          .get(uri, headers: headers ?? const <String, String>{})
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        throw BookSvcUnavailable(response.statusCode);
      }
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on TimeoutException {
      throw const BookSvcUnavailable(0);
    } on BookSvcUnavailable {
      rethrow;
    } catch (_) {
      throw const BookSvcUnavailable(0);
    }
  }
}
