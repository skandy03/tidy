// v1.15.0 A3（G12）：切换服务器档案后显式重载 + 清旧家缓存。
//
// 旧行为：switchTo 只换 baseUrl/token/档案，House/Space/Item 等 provider 仍挂着
// 上一台服务器的数据——切档后界面「看半天旧数据」。
// 现行为：main.dart 注入 onServerSwitched 钩子，switchTo 末尾显式 await 整组重载
// （清旧服务器缓存 → 按新服务器当前家庭重拉），两服务器数据不串。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/models/models.dart';
import 'package:tidy/providers/attribute_provider.dart';
import 'package:tidy/providers/category_provider.dart';
import 'package:tidy/providers/family_ai_provider.dart';
import 'package:tidy/providers/family_barcode_provider.dart';
import 'package:tidy/providers/house_provider.dart';
import 'package:tidy/providers/inventory_provider.dart';
import 'package:tidy/providers/item_provider.dart';
import 'package:tidy/providers/loan_provider.dart';
import 'package:tidy/providers/notification_provider.dart';
import 'package:tidy/providers/server_settings_provider.dart';
import 'package:tidy/providers/space_provider.dart';
import 'package:tidy/providers/tag_provider.dart';
import 'package:tidy/services/prefs_store.dart';
import 'package:tidy/services/server_switch_reload.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // 本地假服务器走真实网络：关闭测试绑定的 400 拦截
  HttpOverrides.global = null;

  /// 假服务器：按 tag 返回一套家庭/物品/空间数据（两端口 = 两台服务器）。
  Future<HttpServer> fakeServer(String tag) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final path = req.uri.path;
      final houseId = req.uri.queryParameters['house_id'] ?? '';
      req.response.headers.contentType = ContentType.json;
      if (path == '/api/houses') {
        req.response.write(jsonEncode([
          {
            'id': 'house_$tag',
            'name': '家庭$tag',
            'is_default': true,
            'created_at': '2026-01-01T00:00:00Z',
            'updated_at': '2026-01-02T00:00:00Z',
            'my_role': 'owner',
          }
        ]));
      } else if (path == '/api/items') {
        req.response.write(jsonEncode([
          {
            'id': 'item_$tag',
            'house_id': houseId,
            'space_id': 'space_$tag',
            'name': '物品$tag',
            'quantity': 1,
            'unit': '个',
            'creator_id': 'u1',
            'modifier_id': 'u1',
            'created_at': '2026-01-01T00:00:00Z',
            'updated_at': '2026-01-02T00:00:00Z',
          }
        ]));
      } else if (path == '/api/items/attributes') {
        req.response.write('[]');
      } else if (path == '/api/spaces') {
        req.response.write(jsonEncode([
          {
            'id': 'space_$tag',
            'house_id': houseId,
            'name': '空间$tag',
            'type': 'room',
            'created_at': '2026-01-01T00:00:00Z',
            'updated_at': '2026-01-02T00:00:00Z',
          }
        ]));
      } else if (path == '/api/categories') {
        req.response.write(jsonEncode([
          {
            'id': 'cat_$tag',
            'name': '分类$tag',
            'sort_order': 0,
            'created_at': '2026-01-01T00:00:00Z',
          }
        ]));
      } else if (path == '/api/tags') {
        req.response.write(jsonEncode([
          {'id': 'tag_$tag', 'name': '标签$tag', 'sort_order': 0}
        ]));
      } else if (path == '/api/attributes') {
        req.response.write('[]');
      } else if (path == '/api/notifications') {
        req.response.write(jsonEncode([
          {
            'id': 'n_$tag',
            'title': '通知$tag',
            'body': '正文',
            'type': 'expire',
            'is_read': false,
            'created_at': '2026-01-01T00:00:00Z',
          }
        ]));
      } else if (path.endsWith('/ai-config')) {
        req.response.write(jsonEncode({
          'providers': [],
          'models': [],
          'default_chat_model_id': '',
          'default_vision_model_id': '',
        }));
      } else if (path.endsWith('/barcode-config')) {
        req.response.write(jsonEncode({
          'configured': true,
          'is_owner': true,
          'primary': 'p_$tag',
          'backup': 'b_$tag',
          'intl_enabled': true,
          'upc_enabled': false,
          'has_key': {},
        }));
      } else if (path.endsWith('/loans')) {
        req.response.write('[]');
      } else if (path.endsWith('/inventory/sessions')) {
        req.response.write('[]');
      } else if (path.endsWith('/inventory/assignments/mine')) {
        req.response.write('[]');
      } else {
        req.response.write('[]');
      }
      await req.response.close();
    });
    return server;
  }

  test('切换服务器档案：显式 await 整组重载，两服务器数据不串、旧家缓存清零', () async {
    final serverA = await fakeServer('A');
    final serverB = await fakeServer('B');
    try {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'serverUrl': 'http://127.0.0.1:${serverA.port}',
        'token': 'tk-a',
        'username': 'alice',
        'serverProfiles': jsonEncode([
          ServerProfile(
            label: 'A',
            url: 'http://127.0.0.1:${serverA.port}',
            username: 'alice',
            token: 'tk-a',
            lastUsed: DateTime(2026, 1, 1),
          ).toJson(),
          ServerProfile(
            label: 'B',
            url: 'http://127.0.0.1:${serverB.port}',
            username: 'bob',
            token: 'tk-b',
            lastUsed: DateTime(2026, 1, 2),
          ).toJson(),
        ]),
      });

      final api = ApiClient.instance;
      final prefs = PrefsStore();
      final server = ServerSettingsProvider(api, prefs);
      await server.init();
      expect(api.baseUrl, contains('127.0.0.1:${serverA.port}'));

      final house = HouseProvider(api);
      final space = SpaceProvider(api);
      final item = ItemProvider(api);
      final attribute = AttributeProvider(api);
      final category = CategoryProvider(api);
      final tag = TagProvider(api);
      final notification = NotificationProvider(api);
      final familyAi = FamilyAiProvider(api);
      final familyBarcode = FamilyBarcodeProvider(api);
      final loan = LoanProvider(api);
      final inventory = InventoryProvider(api);

      // main.dart 的注入方式
      server.onServerSwitched = () => reloadAllAfterServerSwitch(
            house: house,
            space: space,
            item: item,
            attribute: attribute,
            category: category,
            tag: tag,
            notification: notification,
            familyAi: familyAi,
            familyBarcode: familyBarcode,
            loan: loan,
            inventory: inventory,
          );

      // 先在 A 服务器上把数据拉满
      await reloadAllAfterServerSwitch(
        house: house,
        space: space,
        item: item,
        attribute: attribute,
        category: category,
        tag: tag,
        notification: notification,
        familyAi: familyAi,
        familyBarcode: familyBarcode,
        loan: loan,
        inventory: inventory,
      );
      expect(house.currentHouse?.id, 'house_A');
      expect(item.allItems.first.name, '物品A');
      expect(space.spaces.first.name, '空间A');

      // 切到 B 服务器：switchTo 返回时重载已完成（显式 await）
      final target = server.profiles.firstWhere((p) => p.label == 'B');
      await server.switchTo(target);

      expect(house.currentHouse?.id, 'house_B');
      expect(item.allItems.every((it) => it.houseId == 'house_B'), isTrue,
          reason: '旧服务器 A 的物品不得残留');
      expect(item.allItems.first.name, '物品B');
      expect(space.spaces.every((s) => s.houseId == 'house_B'), isTrue);
      expect(space.spaces.first.name, '空间B');
      expect(item.loadedHouseId, 'house_B');
      expect(space.loadedHouseId, 'house_B');
      expect(familyBarcode.houseId, 'house_B');
      // 旧家缓存清零：不再持有 A 的任何 id
      expect(house.houses.every((h) => h.id != 'house_A'), isTrue);
      expect(item.allItems.any((it) => it.id == 'item_A'), isFalse);
    } finally {
      await serverA.close(force: true);
      await serverB.close(force: true);
    }
  });

  test('切档钩子被显式 await（未完成前 switchTo 不返回）', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'serverUrl': 'https://a.example',
      'token': 'tk-a',
      'username': 'alice',
      'serverProfiles': jsonEncode([
        ServerProfile(
          label: 'A',
          url: 'https://a.example',
          username: 'alice',
          token: 'tk-a',
          lastUsed: DateTime(2026, 1, 1),
        ).toJson(),
        ServerProfile(
          label: 'B',
          url: 'https://b.example',
          username: 'bob',
          token: 'tk-b',
          lastUsed: DateTime(2026, 1, 2),
        ).toJson(),
      ]),
    });
    final server = ServerSettingsProvider(ApiClient.instance, PrefsStore());
    await server.init();

    var finished = false;
    server.onServerSwitched = () async {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      finished = true;
    };
    final target = server.profiles.firstWhere((p) => p.label == 'B');
    await server.switchTo(target);
    expect(finished, isTrue, reason: 'switchTo 必须等重载钩子完成才返回');
  });

  test('落点守卫：switchTo 末尾 await 钩子、main 注入、logout 断言未配置态', () {
    String read(String rel) => File(rel).readAsStringSync();
    final settings = read('lib/providers/server_settings_provider.dart');
    expect(settings, contains('Future<void> Function()? onServerSwitched;'));
    expect(settings, contains('await reload();'));
    expect(settings, contains("assert(!isConfigured, '登出后仍处于已配置状态"));
    expect(settings, contains('notifyListeners();'));
    final mainSrc = read('lib/main.dart');
    expect(mainSrc, contains('serverProvider.onServerSwitched = () =>'));
    expect(mainSrc, contains('reloadAllAfterServerSwitch('));
    final svc = read('lib/services/server_switch_reload.dart');
    for (final p in [
      'house.resetForServerSwitch()',
      'space.resetForServerSwitch()',
      'item.resetForServerSwitch()',
      'loan.resetForServerSwitch()',
      'inventory.resetForServerSwitch()',
    ]) {
      expect(svc, contains(p), reason: '切档必须清旧服务器缓存: $p');
    }
  });
}
