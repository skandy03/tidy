import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/providers/attribute_provider.dart';
import 'package:tidy/providers/item_provider.dart';
import 'package:tidy/widgets/item_card.dart';

/// v1.13.8 第 7 项：价格卡同步读缓存（build 阶段不再逐件发请求）+ 401 闩锁。
void main() {
  test('getPriceItemCardData 同步读缓存，不发 /api/items/<id>/attributes', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final paths = <String>[];
    server.listen((req) async {
      paths.add(req.uri.path);
      req.response.headers.contentType = ContentType.json;
      switch (req.uri.path) {
        case '/api/items':
          req.response.write(jsonEncode([
            {
              'id': 'i1', 'house_id': 'h1', 'space_id': 's1',
              'name': '旧名称', 'quantity': 1, 'unit': '个',
              'creator_id': 'u1', 'modifier_id': 'u1',
              'created_at': '2026-01-01T00:00:00Z',
              'updated_at': '2026-01-02T03:04:05Z',
            }
          ]));
        case '/api/items/attributes':
          req.response.write(jsonEncode([
            {'item_id': 'i1', 'attribute_id': 'a-date', 'value': '2026-01-01'},
            {'item_id': 'i1', 'attribute_id': 'a-use', 'value': '5'},
          ]));
        case '/api/attributes':
          req.response.write(jsonEncode([
            {
              'id': 'a-date', 'house_id': 'h1', 'name': '购买日期', 'type': 'date',
              'required': false, 'sort_order': 0,
              'created_at': '2026-01-01T00:00:00Z', 'updated_at': '2026-01-01T00:00:00Z',
            },
            {
              'id': 'a-use', 'house_id': 'h1', 'name': '使用次数', 'type': 'number',
              'required': false, 'sort_order': 1,
              'created_at': '2026-01-01T00:00:00Z', 'updated_at': '2026-01-01T00:00:00Z',
            },
          ]));
        default:
          req.response.statusCode = 404;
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
      final itemProvider = ItemProvider(api);
      await itemProvider.loadItems('h1');
      final attributeProvider = AttributeProvider(api);
      await attributeProvider.loadAttributes();
      paths.clear();

      final data = getPriceItemCardData(
          itemProvider.allItems.first, attributeProvider, itemProvider);
      expect(data['hasPurchaseDate'], isTrue);
      expect(data['hasUsageCount'], isTrue);
      expect(data['usageCount'], 5);
      expect(paths, isEmpty);
    } finally {
      await server.close(force: true);
    }
  });

  test('并发 401 只触发一次 onUnauthorized 通知', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      req.response.statusCode = 401;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({'detail': '登录已过期'}));
      await req.response.close();
    });
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    final api = ApiClient.instance;
    await api.setServerUrl('http://127.0.0.1:${server.port}');
    await api.setToken('expired-token');
    var notified = 0;
    api.onUnauthorized.addListener((_) => notified++);

    try {
      await Future.wait(List.generate(
          5, (_) => api.get('/api/items').catchError((_) => null)));
      expect(notified, 1);
    } finally {
      await server.close(force: true);
    }
  });

  // v1.13.9 第 14 项：getBytes 也走同一把 401 闩锁；clearToken / switchServer 复位闩锁。
  // 此前 getBytes 直接 onUnauthorized+1（图片/导出下载并发 401 重复跳转），
  // 而 clearToken / switchServer 不复位 → 登出重登或换服务器后的首个 401 不再通知。
  test('getBytes 401 走闩锁，clearToken / switchServer 复位闩锁', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      req.response.statusCode = 401;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({'detail': '登录已过期'}));
      await req.response.close();
    });
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    final api = ApiClient.instance;
    await api.setServerUrl('http://127.0.0.1:${server.port}');
    await api.setToken('expired-token');
    var notified = 0;
    api.onUnauthorized.addListener((_) => notified++);

    Future<int> after(Future<dynamic> request) async {
      try {
        await request;
      } catch (_) {
        // 401 抛 ApiException，这里只关心通知计数
      }
      return notified;
    }

    try {
      expect(await after(api.get('/api/items')), 1); // 首个 401 通知
      expect(await after(api.getBytes('/api/images/thumb/x.webp')), 1); // 闩锁：不再重复
      await api.clearToken();
      expect(await after(api.get('/api/items')), 2); // clearToken 复位后重新通知
      await api.switchServer(
        url: 'http://127.0.0.1:${server.port}',
        token: 'expired-token',
        username: 'u',
      );
      expect(await after(api.get('/api/items')), 3); // switchServer 复位后重新通知
    } finally {
      await server.close(force: true);
    }
  });
}
