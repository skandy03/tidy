// ignore: deprecated_member_use
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:tidy/api/api_client.dart';
import 'package:tidy/api/items_api.dart';
import 'package:tidy/models/models.dart';
import 'package:tidy/providers/item_provider.dart';

/// 记录改量调用参数的假 ItemsApi（不触网）。
class _RecordingItemsApi extends ItemsApi {
  _RecordingItemsApi() : super(ApiClient.instance);

  final List<({int delta, String? source})> calls = [];

  @override
  Future<Item> changeQuantity(String id, int delta,
      {String? source, String? expectedUpdatedAt}) async {
    calls.add((delta: delta, source: source));
    return _item(id);
  }

  @override
  Future<List<Item>> list({String? houseId, String? spaceId, String? updatedSince}) async => [];

  @override
  Future<List<ItemAttribute>> listAllAttributes({String? houseId}) async => [];
}

Item _item(String id) => Item(
      id: id,
      houseId: 'h1',
      spaceId: 's1',
      name: '牛奶',
      quantity: 2,
      unit: '盒',
      creatorId: 'u1',
      modifierId: 'u1',
      createdAt: DateTime(2026, 12, 20),
      updatedAt: DateTime(2026, 12, 20),
    );

/// v1.13.12 第 11 项（§三-D.2）：改量流水 source 传参。
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('请求体：source 缺省不传（服务端默认 manual），传了才带上', () {
    expect(ItemsApi.quantityBody(1, null), {'delta': 1});
    expect(ItemsApi.quantityBody(-2, null), {'delta': -2});
    expect(ItemsApi.quantityBody(1, 'scan'), {'delta': 1, 'source': 'scan'});
    expect(ItemsApi.quantityBody(3, 'import'), {'delta': 3, 'source': 'import'});
  });

  test('改量入口按实际入口传 source', () async {
    final fake = _RecordingItemsApi();
    final provider = ItemProvider(ApiClient.instance, itemsApi: fake);
    final item = _item('i1');

    await provider.incrementQuantity(item); // 使用 +1 / 列表滑 +1
    await provider.decrementQuantity(item); // 消耗 -1
    await provider.restockItem(item, 3); // 补货（默认 import）
    await provider.restockItem(item, 2, source: 'scan'); // 调用方可覆盖

    expect(fake.calls.length, 4);
    expect(fake.calls[0], (delta: 1, source: 'manual'));
    expect(fake.calls[1], (delta: -1, source: 'manual'));
    expect(fake.calls[2], (delta: 3, source: 'import'));
    expect(fake.calls[3], (delta: 2, source: 'scan'));
  });

  test('移入垃圾桶时的数量重置也显式记 manual', () {
    final src = File('lib/providers/item_provider.dart').readAsStringSync();
    final start = src.indexOf('Future<void> moveToTrash');
    final block =
        src.substring(start, src.indexOf('Future<void> permanentDeleteItem'));
    expect(block, contains('changeQuantity('));
    expect(block, contains('-(item.quantity - 1)'));
    expect(block, contains("source: 'manual'"));
    // v1.13.13 第 1 项：改量基准取 move 返回的新 updatedAt
    expect(block, contains('expectedUpdatedAt: moved.updatedAt.toIso8601String()'));
  });

  test('购物清单勾买入库显式传 import', () {
    final src =
        File('lib/pages/home/shopping_list_page.dart').readAsStringSync();
    expect(
      src,
      contains("restockItem(item, buyCount, source: 'import')"),
      reason: '勾买入库必须在流水里记 import',
    );
  });
}
