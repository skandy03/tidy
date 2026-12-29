// v1.13.15 G4：删除当前家庭后不得停留在已删家庭（_loadHouses 的 orElse 保留旧引用）。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/providers/house_provider.dart';

void main() {
  test('删除当前房屋后 currentHouse 切到剩余家庭并触发 onHouseSwitched', () async {
    var houses = <Map<String, dynamic>>[
      {
        'id': 'h1',
        'name': '家一',
        'is_default': true,
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-02T00:00:00Z',
        'my_role': 'owner',
      },
      {
        'id': 'h2',
        'name': '家二',
        'is_default': false,
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-02T00:00:00Z',
        'my_role': 'owner',
      },
    ];

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final path = req.uri.path;
      req.response.headers.contentType = ContentType.json;
      if (req.method == 'DELETE' && path.startsWith('/api/houses/')) {
        final id = path.split('/').last;
        houses = houses.where((h) => h['id'] != id).toList();
        req.response.write('{}');
      } else if (path == '/api/houses') {
        req.response.write(jsonEncode(houses));
      } else if (path == '/api/categories') {
        // 字典非空：跳过默认分类播种，避免测试期发一堆写请求
        req.response.write(jsonEncode([
          {
            'id': 'c1',
            'house_id': 'h1',
            'name': '其他',
            'sort_order': 0,
            'created_at': '2026-01-01T00:00:00Z',
          }
        ]));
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
      final provider = HouseProvider(api);
      await provider.init();
      expect(provider.houses.map((h) => h.id).toList(), ['h1', 'h2']);

      await provider.switchHouse(provider.houses[1]);
      expect(provider.currentHouse?.id, 'h2');

      final switched = <String>[];
      provider.onHouseSwitched = (h) => switched.add(h.id);

      await provider
          .deleteHouse('h2')
          .timeout(const Duration(seconds: 5));

      expect(provider.houses.map((h) => h.id).toList(), ['h1']);
      expect(provider.currentHouse?.id, 'h1',
          reason: '删掉当前房屋后必须重新选家，不得保留已删引用');
      expect(switched, ['h1'], reason: '删当前房屋后应触发 onHouseSwitched 联动重载');

      // 删到零家庭：currentHouse 置空，不抛异常
      switched.clear();
      await provider.deleteHouse('h1').timeout(const Duration(seconds: 5));
      expect(provider.houses, isEmpty);
      expect(provider.currentHouse, isNull);
      expect(switched, isEmpty, reason: '无剩余家庭时不触发切换钩子');
    } finally {
      await server.close(force: true);
    }
  });
}
