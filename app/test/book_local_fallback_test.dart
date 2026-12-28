import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/providers/settings_provider.dart';
import 'package:tidy/services/book_local_fallback.dart';
import 'package:tidy/services/settings_backup_service.dart';
import 'package:tidy/utils/prefs_namespace.dart';

/// v1.12.2 A 批：图书免 Key 本机兜底单测。
/// 覆盖豆瓣→OpenLibrary 顺序、字段归一、无 Key/无 X-Book-Config、
/// 两源失败返回 null、ISBN 校验与归一化、豆瓣封面 Referer 常量。
void main() {
  const isbn = '9787115546081';

  String doubanBody({
    String title = 'Flutter 开发实战',
    String? cover,
  }) =>
      jsonEncode({
        'code': 0,
        'title': title,
        'author': ['张三', '李四'],
        'press': ['人民邮电出版社'],
        'pubdate': ['2020-1'],
        'pages': ['320'],
        'price': ['89.00 元'],
        'intro': '<p>一本&nbsp;入门书<br>适合初学者</p>',
        'cover_url': cover ?? 'https://img.doubanio.com/view/subject/l/public/s1.jpg',
        'tags': [
          {'name': '计算机 / 编程'},
        ],
      });

  String openLibraryBody({String title = 'Open Library Book'}) => jsonEncode({
        'ISBN:$isbn': {
          'title': title,
          'authors': [
            {'name': 'Jane Doe'},
          ],
          'publishers': [
            {'name': 'Example Press'},
          ],
          'publish_date': '2019',
          'number_of_pages': 210,
          'cover': {'medium': 'https://covers.openlibrary.org/b/id/1-M.jpg'},
          'subjects': ['Computers / Programming'],
        },
      });

  http.Response resp(int code, String body) => http.Response.bytes(
        utf8.encode(body),
        code,
        headers: const {'Content-Type': 'application/json; charset=utf-8'},
      );

  test('豆瓣命中：字段归一，带 Referer/UA，绝不带 X-Book-Config 或 Key', () async {
    final seen = <Uri>[];
    final headers = <Map<String, String>>[];
    final client = MockClient((req) async {
      seen.add(req.url);
      headers.add(req.headers);
      return resp(200, doubanBody());
    });

    final hit = await BookLocalFallbackService(client: client).lookup(isbn);
    expect(hit, isNotNull);
    expect(hit!.found, isTrue);
    expect(hit.title, 'Flutter 开发实战');
    expect(hit.authors, ['张三', '李四']);
    expect(hit.publisher, '人民邮电出版社');
    expect(hit.publishDate, '2020-1');
    expect(hit.pages, '320');
    expect(hit.price, '89.00');
    expect(hit.intro, '一本 入门书 适合初学者');
    expect(hit.coverUrl, 'https://img.doubanio.com/view/subject/l/public/s1.jpg');
    expect(hit.sources, ['douban']);
    expect(hit.category, '书籍');
    expect(hit.subcategory, '编程');

    expect(seen.length, 1);
    expect(seen.first.host, 'm.douban.com');
    expect(seen.first.path, '/rexxar/api/v2/book/isbn/$isbn');
    expect(headers.first['Referer'], 'https://m.douban.com/book/');
    expect(headers.first['User-Agent'], contains('Mobile'));
    expect(headers.first.containsKey('X-Book-Config'), isFalse);
    expect(headers.first.containsKey('Authorization'), isFalse);
    expect(BookLocalFallbackService.doubanCoverReferer, 'https://m.douban.com/');
  });

  test('豆瓣失败后转 OpenLibrary 命中，命中即停', () async {
    final seen = <String>[];
    final client = MockClient((req) async {
      seen.add(req.url.host);
      if (req.url.host == 'm.douban.com') {
        return resp(403, '{}');
      }
      return resp(200, openLibraryBody());
    });

    final hit = await BookLocalFallbackService(client: client).lookup(isbn);
    expect(hit, isNotNull);
    expect(hit!.title, 'Open Library Book');
    expect(hit.authors, ['Jane Doe']);
    expect(hit.publisher, 'Example Press');
    expect(hit.pages, '210');
    expect(hit.coverUrl, 'https://covers.openlibrary.org/b/id/1-M.jpg');
    expect(hit.sources, ['openlibrary']);
    expect(seen, ['m.douban.com', 'openlibrary.org']);
  });

  test('两源均 404 / 异常时返回 null，不抛异常', () async {
    var calls = 0;
    final notFound = MockClient((req) async {
      calls++;
      return resp(404, '{}');
    });
    expect(await BookLocalFallbackService(client: notFound).lookup(isbn), isNull);
    expect(calls, 2);

    calls = 0;
    final throwing = MockClient((req) async {
      calls++;
      throw const SocketExceptionLike();
    });
    expect(await BookLocalFallbackService(client: throwing).lookup(isbn), isNull);
    expect(calls, 2);
  });

  test('ISBN 归一化与非法 ISBN 不发请求', () async {
    var calls = 0;
    final client = MockClient((req) async {
      calls++;
      return resp(200, doubanBody());
    });
    final service = BookLocalFallbackService(client: client);

    // ISBN-10 合法校验码 0306406152 → 9780306406157
    final hit = await service.lookup('0-306-40615-2');
    expect(hit?.isbn, '9780306406157');
    expect(calls, 1);

    expect(await service.lookup('12345'), isNull);
    expect(await service.lookup('9787115546080'), isNull); // 校验位错
    expect(calls, 1);
  });

  test('解析纯函数对空标题 / 业务错误码返回 null', () async {
    expect(parseDoubanLocalBook(isbn, jsonEncode({'code': 128, 'title': 'x'})), isNull);
    expect(parseDoubanLocalBook(isbn, jsonEncode({'title': ''})), isNull);
    expect(parseOpenLibraryLocalBook(isbn, jsonEncode({})), isNull);
    expect(parseOpenLibraryLocalBook(isbn, 'not json'), isNull);
  });

  test('封面下载头：豆瓣直链补 Referer 且绝不带 token', () {
    final douban = bookCoverDownloadHeaders(
      'https://img.doubanio.com/view/subject/l/public/s1.jpg',
      baseUrl: 'http://nas:8001',
      token: 'secret',
    );
    expect(douban['Referer'], 'https://m.douban.com/');
    expect(douban.containsKey('Authorization'), isFalse);

    final main = bookCoverDownloadHeaders(
      'http://nas:8001/api/books/covers/1',
      baseUrl: 'http://nas:8001',
      token: 'secret',
    );
    expect(main['Authorization'], 'Bearer secret');
    expect(main.containsKey('Referer'), isFalse);

    expect(bookCoverDownloadHeaders('https://covers.openlibrary.org/b/id/1-M.jpg',
        baseUrl: 'http://nas:8001', token: 'secret'), isEmpty);

    // v1.13.0 E：协议+主机+端口严格同源——「同前缀不同主机」不得带 token
    expect(
      bookCoverDownloadHeaders('http://nas:8001.evil.com/steal',
          baseUrl: 'http://nas:8001', token: 'secret'),
      isEmpty,
    );
    // 豆瓣 host 精确匹配：`evil-doubanio.com.attacker.com` 不再补 Referer
    expect(
      bookCoverDownloadHeaders('https://evil-doubanio.com.attacker.com/x.jpg',
          baseUrl: 'http://nas:8001', token: 'secret'),
      isEmpty,
    );
    // 子域仍算豆瓣；端口不同则不算同源
    expect(
      bookCoverDownloadHeaders('https://img.doubanio.com/x.jpg',
          baseUrl: 'http://nas:8001', token: 'secret')
          .containsKey('Referer'),
      isTrue,
    );
    expect(
      bookCoverDownloadHeaders('http://nas:9000/api/covers/1',
          baseUrl: 'http://nas:8001', token: 'secret'),
      isEmpty,
    );
  });

  group('v1.12.2 B 批：开关与设置备份往返', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('SettingsProvider 默认开启并可关闭', () async {
      final provider = SettingsProvider();
      await provider.init();
      expect(provider.bookLocalFallback, isTrue);
      await provider.setBookLocalFallback(false);
      final reloaded = SettingsProvider();
      await reloaded.init();
      expect(reloaded.bookLocalFallback, isFalse);
    });

    test('设置备份导出/导入携带 bookLocalFallback；旧备份缺省为 true', () async {
      final backup = jsonDecode(await SettingsBackupService().exportSettings())
          as Map<String, dynamic>;
      expect(backup['barcode']['bookLocalFallback'], isTrue);

      SharedPreferences.setMockInitialValues({});
      await SettingsBackupService().importSettings(jsonEncode({
        'version': 1,
        'barcode': {'bookLocalFallback': false},
      }));
      expect((await NamespacedPrefs.getInstance()).getBool('book_local_fallback'), isFalse);

      SharedPreferences.setMockInitialValues({'book_local_fallback': false});
      await SettingsBackupService().importSettings(jsonEncode({
        'version': 1,
        'barcode': {'useLocal': true},
      }));
      expect((await NamespacedPrefs.getInstance()).getBool('book_local_fallback'), isTrue);
    });
  });
}

/// 轻量异常，避免引入 dart:io 的 SocketException 依赖。
class SocketExceptionLike implements Exception {
  const SocketExceptionLike();
}
