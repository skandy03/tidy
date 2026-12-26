import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/api/items_api.dart';
import 'package:tidy/models/models.dart';
import 'package:tidy/providers/item_provider.dart';

/// v1.13.7 第 7 项：普通编辑统一 CAS 与 409 草稿保留。
///
/// ① 普通编辑请求带 expected_updated_at 且等于物品原 updatedAt；
/// ② 服务端返 409 时 ItemProvider.updateItem 抛 ItemConflictException；
/// ③ 409 后 provider._items 未被本地乐观覆盖。
void main() {
  test('updateItem 带 expected_updated_at 且 409 抛 ItemConflictException', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final seenUris = <Uri>[];
    final putBodies = <String>[];
    var putStatus = 200;
    server.listen((req) async {
      seenUris.add(req.uri);
      req.response.headers.contentType = ContentType.json;
      if (req.method == 'GET' && req.uri.path == '/api/items') {
        req.response.write(jsonEncode([
          {
            'id': 'i1', 'house_id': 'h1', 'space_id': 's1',
            'name': '旧名称', 'quantity': 1, 'unit': '个',
            'creator_id': 'u1', 'modifier_id': 'u1',
            'created_at': '2026-01-01T00:00:00Z',
            'updated_at': '2026-01-02T03:04:05Z',
          }
        ]));
      } else if (req.method == 'PUT' && req.uri.path == '/api/items/i1') {
        final body = await utf8.decoder.bind(req).join();
        putBodies.add(body);
        if (putStatus == 409) {
          req.response.statusCode = 409;
          req.response.write(jsonEncode({'detail': '物品已被他人修改，请刷新后重试'}));
        } else {
          req.response.write(body);
        }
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
      final provider = ItemProvider(api);
      await provider.loadItems('h1');
      final original = provider.allItems.first;
      final expectedUpdatedAt = original.updatedAt.toIso8601String();

      // ① 成功路径：带 expected_updated_at 且等于原 updatedAt
      await provider.updateItem(original.copyWith(name: '新名称'));
      final put = seenUris.firstWhere((u) => u.path == '/api/items/i1');
      expect(put.queryParameters['expected_updated_at'], expectedUpdatedAt);
      expect(putBodies.first, contains('新名称'));

      // ② 409：抛 ItemConflictException 而非普通 ApiException
      putStatus = 409;
      final current = provider.allItems.first;
      Object? thrown;
      try {
        await provider.updateItem(current.copyWith(name: '冲突改名'));
      } catch (e) {
        thrown = e;
      }
      expect(thrown, isA<ItemConflictException>());
      expect((thrown as ItemConflictException).statusCode, 409);

      // ③ 409 后 _items 未被本地乐观覆盖（名称保持服务端加载值）
      expect(provider.allItems.first.name, isNot('冲突改名'));
    } finally {
      await server.close(force: true);
    }
  });

  test('ItemConflictException 携带服务端 detail', () {
    final e = ItemConflictException('物品已被他人修改');
    expect(e.statusCode, 409);
    expect(e.message, '物品已被他人修改');
    expect(e, isA<ApiException>());
  });

  test('v1.13.8 第 1 项：调用方误传 DateTime.now() 时 CAS 基准仍取缓存原值', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final seenUris = <Uri>[];
    final putBodies = <String>[];
    server.listen((req) async {
      seenUris.add(req.uri);
      req.response.headers.contentType = ContentType.json;
      if (req.method == 'GET' && req.uri.path == '/api/items') {
        req.response.write(jsonEncode([
          {
            'id': 'i1', 'house_id': 'h1', 'space_id': 's1',
            'name': '旧名称', 'quantity': 1, 'unit': '个',
            'creator_id': 'u1', 'modifier_id': 'u1',
            'created_at': '2026-01-01T00:00:00Z',
            'updated_at': '2026-01-02T03:04:05Z',
          }
        ]));
      } else if (req.method == 'PUT' && req.uri.path == '/api/items/i1') {
        final body = await utf8.decoder.bind(req).join();
        putBodies.add(body);
        req.response.write(body);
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
      final provider = ItemProvider(api);
      await provider.loadItems('h1');
      final original = provider.allItems.first;
      final expected = original.updatedAt.toIso8601String();

      // 模拟 save_flow 旧构造口径：updatedAt 写成 DateTime.now()
      final defective = original.copyWith(
        name: '普通编辑',
        updatedAt: DateTime.now().add(const Duration(minutes: 5)),
      );
      await provider.updateItem(defective);

      final put = seenUris.firstWhere((u) => u.path == '/api/items/i1');
      expect(put.queryParameters['expected_updated_at'], expected);
      expect(putBodies.first, contains('普通编辑'));
    } finally {
      await server.close(force: true);
    }
  });

  test('v1.13.8 第 1 项：save_flow.dart 不再用 DateTime.now() 作 CAS 基准', () {
    final src = File('lib/pages/item/detail_sections/save_flow.dart')
        .readAsStringSync();
    expect(src.contains('updatedAt: DateTime.now()'), isFalse);
    expect(src.contains('updatedAt: widget.item.updatedAt'), isTrue);
  });

  test('Item 模型序列化含 updated_at（CAS 基准）', () {
    final item = Item.fromJson({
      'id': 'i1', 'house_id': 'h1', 'space_id': 's1', 'name': 'n',
      'quantity': 1, 'unit': '个', 'creator_id': 'u1', 'modifier_id': 'u1',
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-01-02T03:04:05Z',
    });
    expect(item.updatedAt.toIso8601String(), '2026-01-02T03:04:05.000Z');
    expect(item.toJson()['updated_at'], isNotNull);
  });
}
