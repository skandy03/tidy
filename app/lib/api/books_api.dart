import '../config/book_config.dart';
import 'book_transport.dart';

/// Mirrors the booksvc /api/lookup response. Field names are an API contract.
class BookLookup {
  final bool found;
  final String isbn;
  final String title;
  final List<String> authors;
  final String publisher;
  final String publishDate;
  final String pages;
  final String price;
  final String intro;
  final String? cover;
  /// Absolute URL resolved from `cover` + the server base URL.
  final String? coverUrl;
  final List<String> sources;
  final bool cached;
  final String category;
  /// 二级分类提示（豆瓣 tags / Google categories / OpenLibrary subjects 提取），
  /// 空串表示没有可用分类。
  final String subcategory;
  final String? reason;

  BookLookup({
    required this.found,
    required this.isbn,
    required this.title,
    required this.authors,
    required this.publisher,
    required this.publishDate,
    required this.pages,
    required this.price,
    required this.intro,
    required this.cover,
    required this.coverUrl,
    required this.sources,
    required this.cached,
    required this.category,
    this.subcategory = '',
    this.reason,
  });

  factory BookLookup.fromJson(Map<String, dynamic> json, {String baseUrl = ''}) {
    final cover = json['cover'] as String?;
    String? coverUrl;
    if (cover != null && cover.isNotEmpty) {
      if (cover.startsWith('http://') || cover.startsWith('https://')) {
        coverUrl = cover;
      } else if (baseUrl.trim().isNotEmpty) {
        coverUrl = Uri.parse(baseUrl.trim()).resolve(cover).toString();
      }
    }
    return BookLookup(
      found: json['found'] == true,
      isbn: (json['isbn'] as String?) ?? '',
      title: (json['title'] as String?) ?? '',
      authors: _stringList(json['authors']),
      publisher: (json['publisher'] as String?) ?? '',
      publishDate: (json['publish_date'] as String?) ?? '',
      pages: (json['pages'] as String?) ?? '',
      price: (json['price'] as String?) ?? '',
      intro: (json['intro'] as String?) ?? '',
      cover: cover,
      coverUrl: coverUrl,
      sources: _stringList(json['sources']),
      cached: json['cached'] == true,
      category: (json['category'] as String?) ?? '书籍',
      subcategory: (json['subcategory'] as String?) ?? '',
      reason: json['reason'] as String?,
    );
  }
}

class BookCandidate {
  final String subjectId;
  final String title;
  final String subtitle;
  /// Absolute third-party URL, display only (Douban needs Referer).
  final String coverUrl;

  BookCandidate({
    required this.subjectId,
    required this.title,
    required this.subtitle,
    required this.coverUrl,
  });

  factory BookCandidate.fromJson(Map<String, dynamic> json) {
    return BookCandidate(
      subjectId: (json['subject_id'] as String?) ?? '',
      title: (json['title'] as String?) ?? '',
      subtitle: (json['subtitle'] as String?) ?? '',
      coverUrl: (json['cover_url'] as String?) ?? '',
    );
  }
}

List<String> _stringList(dynamic value) {
  if (value is List) {
    return value.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
  }
  return [];
}

/// Book API with an injectable transport. 正式版注入 `BookMainTransport`，
/// 走主服务 /api/books/*（JWT + X-Book-Config）。
class BooksApi {
  BooksApi(this.transport, {BookSourceConfig? sourceConfig})
      : _config = sourceConfig ?? BookSourceConfig.defaults();

  final BookTransport transport;
  final BookSourceConfig _config;

  /// Header carrying per-request source toggles and keys; forwarded by both
  /// transports to the books endpoints.
  Map<String, String> get _headers => {
        'X-Book-Config': _config.toHeaderValue(),
      };

  Future<BookLookup?> lookup(String isbn, {bool refresh = false}) async {
    try {
      final data = await transport.get('${transport.booksPrefix}/lookup', {
        'isbn': isbn,
        'refresh': refresh ? '1' : '0',
      }, _headers) as Map<String, dynamic>;
      return BookLookup.fromJson(data, baseUrl: transport.baseUrl);
    } on BookSvcUnavailable {
      rethrow;
    } catch (_) {
      return null;
    }
  }

  Future<List<BookCandidate>> search(String query, {int limit = 20}) async {
    try {
      final data = await transport.get('${transport.booksPrefix}/search', {
        'q': query,
        'limit': '$limit',
      }, _headers) as Map<String, dynamic>;
      final items = data['items'] as List? ?? [];
      return items
          .whereType<Map<String, dynamic>>()
          .map(BookCandidate.fromJson)
          .where((c) => c.subjectId.isNotEmpty)
          .toList();
    } on BookSvcUnavailable {
      rethrow;
    } catch (_) {
      return [];
    }
  }

  Future<BookLookup?> fetchBySubject(String id) async {
    try {
      final data = await transport.get('${transport.booksPrefix}/subject/$id',
          null, _headers) as Map<String, dynamic>;
      return BookLookup.fromJson(data, baseUrl: transport.baseUrl);
    } on BookSvcUnavailable {
      rethrow;
    } catch (_) {
      return null;
    }
  }
}

/// Strip spaces/hyphens; convert ISBN-10 to ISBN-13.
String normalizeIsbn(String raw) {
  final code = raw.replaceAll(RegExp(r'[^0-9Xx]'), '').toUpperCase();
  if (code.length == 10 &&
      RegExp(r'^[0-9]{9}[0-9X]$').hasMatch(code)) {
    final body = '978${code.substring(0, 9)}';
    return body + _checkDigit13(body);
  }
  return code;
}

bool isValidIsbn13(String code) {
  if (!RegExp(r'^97[89][0-9]{10}$').hasMatch(code)) return false;
  return code[12] == _checkDigit13(code.substring(0, 12));
}

String _checkDigit13(String body12) {
  var sum = 0;
  for (var i = 0; i < body12.length; i++) {
    sum += int.parse(body12[i]) * (i.isEven ? 1 : 3);
  }
  return '${(10 - sum % 10) % 10}';
}
