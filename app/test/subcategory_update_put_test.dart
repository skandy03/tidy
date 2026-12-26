import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/providers/category_provider.dart';

/// v1.13.8 第 2 项：二级分类改名走 PUT，不再 delete+create 清空物品关联。
void main() {
  test('updateSubcategory 只发 PUT 且保持 id 不变', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final methods = <String>[];
    final putBodies = <String>[];
    var currentName = '旧名字';
    server.listen((req) async {
      methods.add(req.method);
      req.response.headers.contentType = ContentType.json;
      if (req.method == 'GET' && req.uri.path == '/api/subcategories') {
        req.response.write(jsonEncode([
          {
            'id': 'sub1', 'category_id': 'cat1', 'name': currentName,
            'sort_order': 3, 'created_at': '2026-01-01T00:00:00Z',
          }
        ]));
      } else if (req.method == 'PUT' && req.uri.path == '/api/subcategories/sub1') {
        final body = await utf8.decoder.bind(req).join();
        putBodies.add(body);
        final parsed = jsonDecode(body) as Map<String, dynamic>;
        currentName = parsed['name'] as String;
        req.response.write(jsonEncode({
          'id': 'sub1', 'category_id': parsed['category_id'], 'name': currentName,
          'sort_order': parsed['sort_order'], 'created_at': '2026-01-01T00:00:00Z',
        }));
      } else {
        req.response.statusCode = 500;
        req.response.write(jsonEncode({'detail': 'unexpected'}));
      }
      await req.response.close();
    });
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    final api = ApiClient.instance;
    await api.setServerUrl('http://127.0.0.1:${server.port}');
    await api.setToken('test-token');

    try {
      final provider = CategoryProvider(api);
      await provider.loadAllSubcategories();
      final sub = provider.subcategories.first;
      expect(sub.id, 'sub1');

      await provider.updateSubcategory(sub, '新名字');

      expect(methods.where((m) => m == 'PUT').length, 1);
      expect(methods.contains('DELETE'), isFalse);
      expect(methods.contains('POST'), isFalse);
      final body = jsonDecode(putBodies.first) as Map<String, dynamic>;
      expect(body['category_id'], 'cat1');
      expect(body['name'], '新名字');
      expect(body['sort_order'], 3);
      expect(provider.subcategories.first.id, 'sub1');
      expect(provider.subcategories.first.name, '新名字');
    } finally {
      await server.close(force: true);
    }
  });
}
