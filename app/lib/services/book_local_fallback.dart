import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../api/books_api.dart';

/// v1.12.2 图书免 Key 本机兜底。
///
/// 仅在主服务不可达/异常时调用；只接收 ISBN，不带 `X-Book-Config`、
/// 不读 `BookSourceConfig.keys`、不写含 Key 的日志。两源顺序：
/// 豆瓣（m.douban.com rexxar，免 Key）→ OpenLibrary（免 Key），命中即停。
/// 两源均失败返回 null，由调用方维持原有手填提示，不抛异常打断扫码。
class BookLocalFallbackService {
  /// `client` 仅用于测试注入；不存在任何配置或 Key 参数。
  BookLocalFallbackService({http.Client? client})
      : _client = client ?? http.Client();

  static const Duration totalTimeout = Duration(seconds: 10);
  static const String doubanCoverReferer = 'https://m.douban.com/';

  static const String _doubanReferer = 'https://m.douban.com/book/';
  static const String _mobileUa =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1';
  static const String _olUa = 'TidyBookSvc/0.1 (mailto:tidy@localhost)';

  final http.Client _client;

  /// 释放底层连接。调用方按「每查一次一个实例」使用，用完即关；
  /// 测试注入的 client 由测试自行管理。
  void close() => _client.close();

  Future<BookLookup?> lookup(String isbn) async {
    final code = normalizeIsbn(isbn);
    if (!isValidIsbn13(code)) return null;

    final deadline = DateTime.now().add(totalTimeout);
    Duration left() {
      final ms = deadline.difference(DateTime.now()).inMilliseconds;
      return ms <= 0 ? Duration.zero : Duration(milliseconds: ms);
    }

    var budget = left();
    if (budget == Duration.zero) return null;
    final douban = await _getJson(
      Uri.parse('https://m.douban.com/rexxar/api/v2/book/isbn/$code'),
      const {'Referer': _doubanReferer, 'User-Agent': _mobileUa},
      budget,
    );
    if (douban != null) {
      final hit = parseDoubanLocalBook(code, douban);
      if (hit != null) return hit;
    }

    budget = left();
    if (budget == Duration.zero) return null;
    final ol = await _getJson(
      Uri.https('openlibrary.org', '/api/books', {
        'bibkeys': 'ISBN:$code',
        'jscmd': 'data',
        'format': 'json',
      }),
      {'User-Agent': _olUa},
      budget,
    );
    if (ol != null) {
      final hit = parseOpenLibraryLocalBook(code, ol);
      if (hit != null) return hit;
    }
    return null;
  }

  Future<dynamic> _getJson(
    Uri url,
    Map<String, String> headers,
    Duration timeout,
  ) async {
    try {
      final resp = await _client.get(url, headers: headers).timeout(timeout);
      if (resp.statusCode != 200) return null;
      // JSON 规范为 UTF-8；直接解码 bodyBytes，避免上游漏写 charset 时中文乱码。
      return jsonDecode(utf8.decode(resp.bodyBytes, allowMalformed: true));
    } catch (_) {
      return null;
    }
  }
}

/// 封面下载请求头：仅主服务 URL 附 token，豆瓣封面直链补 Referer，
/// 绝不把 token 发给第三方图床（v1.12.2，供单测直接断言）。
Map<String, String> bookCoverDownloadHeaders(
  String imageUrl, {
  String baseUrl = '',
  String token = '',
}) {
  final headers = <String, String>{};
  // v1.13.0 E：严格同源——协议 + 主机 + 端口 全等且路径前缀匹配才带 token，
  // 避免 `http://nas:8001` 前缀匹配到 `http://nas:8001.evil.com/...` 泄密。
  if (baseUrl.isNotEmpty &&
      token.isNotEmpty &&
      _sameOrigin(imageUrl, baseUrl) &&
      imageUrl.startsWith(baseUrl)) {
    headers['Authorization'] = 'Bearer $token';
  }
  // 豆瓣 host 精确匹配（含子域）：`evil-doubanio.com.attacker.com` 不再命中。
  final host = Uri.tryParse(imageUrl)?.host;
  if (host == 'doubanio.com' || (host != null && host.endsWith('.doubanio.com'))) {
    headers['Referer'] = BookLocalFallbackService.doubanCoverReferer;
  }
  return headers;
}

/// 严格同源判定：协议、主机、端口（缺省按协议默认端口）三者必须全等。
bool _sameOrigin(String a, String b) {
  final u = Uri.tryParse(a);
  final v = Uri.tryParse(b);
  if (u == null || v == null) return false;
  if (u.scheme != v.scheme || u.host != v.host) return false;
  int port(Uri x) => x.hasPort ? x.port : (x.scheme == 'https' ? 443 : 80);
  return port(u) == port(v);
}

/// 豆瓣 rexxar 响应 → [BookLookup]；无有效书名返回 null。
BookLookup? parseDoubanLocalBook(String isbn, dynamic body) {
  if (body is! Map<String, dynamic>) return null;
  final code = body['code'];
  if (code != null && code != 0 && code != '0') return null;
  final title = _text(body['title']);
  if (title.isEmpty) return null;

  var cover = body['cover_url'] ?? body['image'] ?? '';
  if (cover is Map) {
    cover = cover['large'] ?? cover['normal'] ?? '';
  }
  final coverUrl = _text(cover);
  final authors = _authors(body['author']);
  return BookLookup(
    found: true,
    isbn: isbn,
    title: title,
    authors: authors,
    publisher: _text(body['press'] ?? body['publisher']),
    publishDate: _text(body['pubdate'] ?? body['publish_date']),
    pages: _text(body['pages']),
    price: _price(body['price']),
    intro: _intro(body['intro'] ?? body['summary']),
    cover: coverUrl,
    coverUrl: coverUrl.isEmpty ? null : coverUrl,
    sources: const ['douban'],
    cached: false,
    category: '书籍',
    subcategory: _subcategory(body['tags'], title, authors),
  );
}

/// OpenLibrary jscmd=data 响应 → [BookLookup]；无有效书名返回 null。
BookLookup? parseOpenLibraryLocalBook(String isbn, dynamic body) {
  if (body is! Map<String, dynamic>) return null;
  final entry = body['ISBN:$isbn'];
  if (entry is! Map<String, dynamic>) return null;
  final title = _text(entry['title']);
  if (title.isEmpty) return null;

  final authors = (entry['authors'] as List? ?? [])
      .whereType<Map>()
      .map((a) => _text(a['name']))
      .where((a) => a.isNotEmpty)
      .toList();
  final publishers = (entry['publishers'] as List? ?? [])
      .whereType<Map>()
      .map((p) => _text(p['name']))
      .where((p) => p.isNotEmpty)
      .toList();
  final coverObj = entry['cover'];
  String coverUrl = 'https://covers.openlibrary.org/b/isbn/$isbn-L.jpg';
  if (coverObj is Map) {
    coverUrl = _text(coverObj['large'] ?? coverObj['medium'] ?? coverObj['small']);
    if (coverUrl.isEmpty) {
      coverUrl = 'https://covers.openlibrary.org/b/isbn/$isbn-L.jpg';
    }
  }
  final intro = _intro(entry['notes'] ?? entry['description']);
  return BookLookup(
    found: true,
    isbn: isbn,
    title: title,
    authors: authors,
    publisher: publishers.isNotEmpty ? publishers.first : '',
    publishDate: _text(entry['publish_date']),
    pages: _text(entry['number_of_pages'] ?? entry['pages']),
    price: '',
    intro: intro,
    cover: coverUrl,
    coverUrl: coverUrl,
    sources: const ['openlibrary'],
    cached: false,
    category: '书籍',
    subcategory: _subcategory(entry['subjects'], title, authors),
  );
}

String _text(dynamic value) {
  if (value == null) return '';
  if (value is List) {
    return value.isEmpty ? '' : value.first.toString().trim();
  }
  return value.toString().trim();
}

List<String> _authors(dynamic value) {
  if (value is List) {
    return value.map((v) => v.toString().trim()).where((v) => v.isNotEmpty).toList();
  }
  final text = _text(value);
  return text.isEmpty ? [] : [text];
}

String _price(dynamic value) {
  final m = RegExp(r'[\d.]+').firstMatch(_text(value));
  return m?.group(0) ?? '';
}

String _intro(dynamic value) {
  var text = _text(value);
  if (text.isEmpty) return '';
  const entities = {
    '&nbsp;': ' ',
    '&amp;': '&',
    '&lt;': '<',
    '&gt;': '>',
    '&quot;': '"',
    '&#39;': "'",
    '&apos;': "'",
    '&mdash;': '—',
    '&hellip;': '…',
  };
  entities.forEach((k, v) => text = text.replaceAll(k, v));
  text = text.replaceAll(RegExp(r'<[^>]+>'), ' ');
  text = text.replaceAll('\u00a0', ' ').replaceAll('\u3000', ' ');
  return text
      .split('\n')
      .map((l) => l.replaceAll(RegExp(r'[ \t\r\f\v]+'), ' ').trim())
      .where((l) => l.isNotEmpty)
      .join('\n');
}

String _subcategory(dynamic candidates, String title, List<String> authors) {
  if (candidates is! List) return '';
  final skip = <String>{title.trim(), ...authors.map((a) => a.trim())};
  for (final item in candidates) {
    final raw = item is Map
        ? (item['name'] ?? item['title'] ?? '').toString()
        : item.toString();
    final text = raw.trim().split('/').last.trim();
    if (text.isNotEmpty && text.length <= 12 && !skip.contains(text)) {
      return text;
    }
  }
  return '';
}
