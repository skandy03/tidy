import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Raised for network failures, timeouts and non-200 responses.
/// Callers catch only this type, so the transport must translate TimeoutException.
class BookSvcUnavailable implements Exception {
  final int statusCode;

  const BookSvcUnavailable(this.statusCode);

  @override
  String toString() => '查书服务不可用（$statusCode）';
}

/// The seam that makes merging trivial: branch build injects BookHttpTransport
/// (independent booksvc), merge-day build injects BookMainTransport (ApiClient).
abstract class BookTransport {
  String get baseUrl;

  Future<dynamic> get(String path,
      [Map<String, String>? query, Map<String, String>? headers]);
}

class BookHttpTransport implements BookTransport {
  BookHttpTransport(this.baseUrl);

  @override
  final String baseUrl;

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
