// v1.13.15 G5：_updateBreadcrumb 父链成环 / 断链不得死循环。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/providers/space_provider.dart';

Map<String, dynamic> _space(String id, String name, {String? parent}) => {
      'id': id,
      'house_id': 'h1',
      'name': name,
      if (parent != null) 'parent_id': parent,
      'type': 'room',
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-01-02T00:00:00Z',
    };

void main() {
  test('父链成环与父级缺失均立即终止且不重复', () async {
    var spaces = <Map<String, dynamic>>[];

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      req.response.headers.contentType = ContentType.json;
      if (req.uri.path == '/api/spaces') {
        req.response.write(jsonEncode(spaces));
      } else {
        req.response.write('[]');
      }
      await req.response.close();
    });

    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    final api = ApiClient.instance;
    await api.setServerUrl('http://127.0.0.1:${server.port}');
    await api.setToken('test-token');

    try {
      final provider = SpaceProvider(api);

      // 成环：a.parent=b, b.parent=a
      spaces = [_space('a', '甲', parent: 'b'), _space('b', '乙', parent: 'a')];
      await provider.loadSpaces('h1');
      await provider
          .loadCurrentLevel('h1', parentId: 'a')
          .timeout(const Duration(seconds: 3));
      final ids = provider.breadcrumb.map((s) => s.id).toList();
      expect(ids.toSet().length, ids.length, reason: '环上节点不得重复');
      expect(ids, contains('a'));
      expect(ids.length, lessThanOrEqualTo(2));

      // 断链：a.parent 指向不存在的空间
      spaces = [_space('a', '甲', parent: 'missing')];
      await provider.loadSpaces('h1');
      await provider
          .loadCurrentLevel('h1', parentId: 'a')
          .timeout(const Duration(seconds: 3));
      expect(provider.breadcrumb.map((s) => s.id).toList(), ['a']);
    } finally {
      await server.close(force: true);
    }
  });
}
