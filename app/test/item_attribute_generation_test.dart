import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/providers/item_provider.dart';

/// v1.13.10 第 4 项（H-8 残留）：ItemProvider 内部写入点的代次+家庭双复核。
///
/// loadItems 本身已有代次守卫，但 `_loadItemAttributes` / `_fixMissingCategoryIds`
/// 内部还有 await——A 的响应在切到 B 之后才回来时，旧结果不得覆盖 B 的缓存
/// （成功路径覆盖、失败路径清空，两种都是破坏）。
void main() {
  Map<String, dynamic> itemJson(String house) => {
        'id': 'item_$house',
        'house_id': house,
        'space_id': 'space_$house',
        'name': '物品$house',
        'quantity': 1,
        'unit': '个',
        'category_id': 'c1',
        'creator_id': 'u1',
        'modifier_id': 'u1',
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-02T00:00:00Z',
      };

  /// 起一个假服务端：house A 的属性请求被门控挂住，可放行成 200 或 500。
  Future<(HttpServer, Completer<void>, Completer<void>)> startServer({
    required String houseA,
    required bool failA,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final requested = Completer<void>();
    final gate = Completer<void>();

    server.listen((req) async {
      final path = req.uri.path;
      final house = req.uri.queryParameters['house_id'] ?? '';
      req.response.headers.contentType = ContentType.json;
      if (path == '/api/items/attributes') {
        if (house == houseA) {
          if (!requested.isCompleted) requested.complete();
          await gate.future;
          if (failA) {
            req.response.statusCode = 500;
            req.response.write(jsonEncode({'detail': 'boom'}));
          } else {
            req.response.write(jsonEncode([
              {'item_id': 'item_$houseA', 'attribute_id': 'a1', 'value': 'A'},
            ]));
          }
        } else {
          req.response.write(jsonEncode([
            {'item_id': 'item_$house', 'attribute_id': 'a1', 'value': 'B'},
          ]));
        }
      } else if (path == '/api/items') {
        req.response.write(jsonEncode([itemJson(house)]));
      } else {
        req.response.write('[]');
      }
      await req.response.close();
    });
    return (server, requested, gate);
  }

  Future<ItemProvider> prepare(int port) async {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    final api = ApiClient.instance;
    await api.setServerUrl('http://127.0.0.1:$port');
    await api.setToken('test-token');
    return ItemProvider(api);
  }

  test('加载属性途中切家庭：旧响应不入缓存', () async {
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final houseA = 'attrA$stamp';
    final houseB = 'attrB$stamp';
    final (server, requested, gate) =
        await startServer(houseA: houseA, failA: false);
    final items = await prepare(server.port);

    try {
      final fa = items.loadItems(houseA);
      await requested.future; // A 的属性请求已发出（被门控挂住）
      await items.loadItems(houseB); // B 完整加载完成
      expect(items.loadedHouseId, houseB);

      gate.complete(); // 放行 A 的旧响应
      await fa;

      // 旧家庭属性不得覆盖新家庭缓存
      expect(items.attributesOf('item_$houseB'), {'a1': 'B'});
      expect(items.attributesOf('item_$houseA'), isEmpty);
      expect(items.allItems.every((it) => it.houseId == houseB), isTrue);
      expect(items.loadedHouseId, houseB);
    } finally {
      await server.close(force: true);
    }
  });

  test('旧家庭的属性失败不清空新家庭缓存', () async {
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final houseA = 'failA$stamp';
    final houseB = 'failB$stamp';
    final (server, requested, gate) =
        await startServer(houseA: houseA, failA: true);
    final items = await prepare(server.port);

    try {
      final fa = items.loadItems(houseA);
      await requested.future;
      await items.loadItems(houseB);
      expect(items.attributesOf('item_$houseB'), {'a1': 'B'});

      gate.complete(); // A 以 500 结束
      await fa;

      // catch 分支同样要过守卫：旧家庭失败不能把 B 的缓存清成空
      expect(items.attributesOf('item_$houseB'), {'a1': 'B'});
      expect(items.loadedHouseId, houseB);
    } finally {
      await server.close(force: true);
    }
  });
}
