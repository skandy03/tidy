import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/providers/family_ai_provider.dart';
import 'package:tidy/providers/family_barcode_provider.dart';
import 'package:tidy/providers/inventory_provider.dart';
import 'package:tidy/providers/item_provider.dart';
import 'package:tidy/providers/loan_provider.dart';
import 'package:tidy/providers/space_provider.dart';

/// v1.13.7 第 8 项：家庭切换异步竞态防护（A→B→C，A 的响应最后返回）。
///
/// 断言 6 个 Provider 最终只保留 C 的数据；loadedHouseId / generation 属 C。
/// 用可控 Completer 按门控释放响应：B、C 先回，A 最后回。
void main() {
  test('6 个 Provider 在 A→B→C 乱序返回后只保留 C 的数据', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final gates = <String, Completer<void>>{};

    Completer<void> gateFor(String house) =>
        gates.putIfAbsent(house, () => Completer());

    server.listen((req) async {
      // 从 path/query 提取 house id：/api/items 与 /api/spaces 走 query，
      // /api/houses/{id}/... 走路径。
      final path = req.uri.path;
      final qHouse = req.uri.queryParameters['house_id'] ?? '';
      String house = qHouse;
      if (house.isEmpty) {
        final m = RegExp(r'/api/houses/([^/]+)').firstMatch(path);
        house = m?.group(1) ?? '';
      }
      // 等门控释放（B/C 不挂门控，A 挂住直到最后放行）
      final gate = gates[house];
      if (gate != null && !gate.isCompleted) {
        await gate.future;
      }
      req.response.headers.contentType = ContentType.json;
      if (path == '/api/items') {
        req.response.write(jsonEncode([
          {
            'id': 'item_$house',
            'house_id': house,
            'space_id': 'space_$house',
            'name': '物品$house',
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
            'id': 'space_$house',
            'house_id': house,
            'name': '空间$house',
            'type': 'room',
            'created_at': '2026-01-01T00:00:00Z',
            'updated_at': '2026-01-02T00:00:00Z',
          }
        ]));
      } else if (path == '/api/houses/$house/loans') {
        req.response.write(jsonEncode([
          {
            'id': 'loan_$house',
            'house_id': house,
            'item_id': 'item_$house',
            'item_name': '物品$house',
            'borrower_name_snapshot': '甲',
            'quantity': 1,
            'returned_quantity': 0,
            'loaned_at': '2026-01-01T00:00:00Z',
            'due_date': '2030-01-01',
            'loaned_by': 'u1',
            'status': 'active',
          }
        ]));
      } else if (path == '/api/houses/$house/inventory/sessions') {
        req.response.write(jsonEncode([
          {
            'id': 'sess_$house',
            'house_id': house,
            'space_id': 'space_$house',
            'title': '盘点$house',
            'status': 'active',
            'created_by': 'u1',
            'created_at': '2026-01-01T00:00:00Z',
          }
        ]));
      } else if (path == '/api/houses/$house/inventory/assignments/mine') {
        req.response.write('[]');
      } else if (path == '/api/houses/$house/ai-config') {
        req.response.write(jsonEncode({
          'providers': [
            {'id': 'p_$house', 'name': 'P$house', 'has_key': true, 'is_enabled': true}
          ],
          'models': [
            {
              'model_id': 'm_$house',
              'provider_id': 'p_$house',
              'type': 'chat',
              'sort_order': 0,
              'is_enabled': true,
            }
          ],
          'default_chat_model_id': 'm_$house',
          'default_vision_model_id': '',
        }));
      } else if (path == '/api/houses/$house/barcode-config') {
        req.response.write(jsonEncode({
          'configured': true,
          'is_owner': true,
          'primary': 'p_$house',
          'backup': 'b_$house',
          'intl_enabled': true,
          'upc_enabled': false,
          'has_key': {},
        }));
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

    final stamp = DateTime.now().microsecondsSinceEpoch;
    final houseA = 'houseA$stamp';
    final houseB = 'houseB$stamp';
    final houseC = 'houseC$stamp';

    final items = ItemProvider(api);
    final spaces = SpaceProvider(api);
    final loans = LoanProvider(api);
    final inv = InventoryProvider(api);
    final ai = FamilyAiProvider(api);
    final barcode = FamilyBarcodeProvider(api);

    // 冻结 A 的响应（最后才放行）
    gateFor(houseA);

    try {
      // 先发起 A 的加载（不 await，响应被门控挂住）
      final fa1 = items.loadItems(houseA);
      final fa2 = spaces.loadSpaces(houseA);
      final fa3 = loans.loadForHouse(houseA);
      final fa4 = inv.loadForHouse(houseA);
      final fa5 = ai.load(houseA);
      final fa6 = barcode.load(houseA);

      // 立刻切到 B、C（不挂门控，先完成）
      await Future.wait([
        items.loadItems(houseB),
        spaces.loadSpaces(houseB),
        loans.loadForHouse(houseB),
        inv.loadForHouse(houseB),
        ai.load(houseB),
        barcode.load(houseB),
      ]);
      await Future.wait([
        items.loadItems(houseC),
        spaces.loadSpaces(houseC),
        loans.loadForHouse(houseC),
        inv.loadForHouse(houseC),
        ai.load(houseC),
        barcode.load(houseC),
      ]);

      // 现在放行 A 的旧响应（最后返回）
      gateFor(houseA).complete();
      await Future.wait([fa1, fa2, fa3, fa4, fa5, fa6]);

      // 断言：全部只保留 C 的数据
      expect(items.allItems.every((it) => it.houseId == houseC), isTrue);
      expect(items.allItems.first.name, contains('物品$houseC'));
      expect(items.loadedHouseId, houseC);
      expect(spaces.spaces.every((s) => s.houseId == houseC), isTrue);
      expect(spaces.spaces.first.name, contains('空间$houseC'));
      expect(spaces.loadedHouseId, houseC);
      expect(loans.loans.every((l) => l.houseId == houseC), isTrue);
      expect(loans.loans.first.itemName, contains('物品$houseC'));
      expect(inv.sessions.every((s) => s.houseId == houseC), isTrue);
      expect(inv.sessions.first.title, contains('盘点$houseC'));
      expect(ai.defaultChatModelId, 'm_$houseC');
      expect(ai.loadedHouseId, houseC);
      expect(barcode.primary, 'p_$houseC');
      expect(barcode.houseId, houseC);
    } finally {
      await server.close(force: true);
    }
  });
}
