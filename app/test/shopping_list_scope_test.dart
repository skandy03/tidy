import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:tidy/models/models.dart';
import 'package:tidy/pages/home/shopping_scope.dart';

Item _item({
  required String id,
  required String houseId,
  required String spaceId,
  required int quantity,
}) {
  return Item(
    id: id,
    houseId: houseId,
    spaceId: spaceId,
    name: '物品$id',
    quantity: quantity,
    unit: '件',
    creatorId: 'u1',
    modifierId: 'u1',
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
  );
}

/// v1.13.12 第 7 项（F5）：购物清单按家庭分 key + 全量集合 + 排除特殊空间。
void main() {
  test('键名带账号与家庭维度：同账号不同家庭、不同账号同家庭均不串号', () {
    final a = ShoppingScope.key(username: 'alice', houseId: 'h1', name: ShoppingScope.kManual);
    final b = ShoppingScope.key(username: 'alice', houseId: 'h2', name: ShoppingScope.kManual);
    final c = ShoppingScope.key(username: 'bob', houseId: 'h1', name: ShoppingScope.kManual);
    final d = ShoppingScope.key(username: 'alice', houseId: 'h1', name: ShoppingScope.kRestockMode);

    expect(a, 'shopping:alice:h1:manual_items');
    expect(a, isNot(b));
    expect(a, isNot(c));
    expect(a, isNot(d));
    // 用户名缺失（未登录 / 测试）时仍可写，落到 anon 作用域
    expect(
      ShoppingScope.key(username: '  ', houseId: 'h1', name: ShoppingScope.kCheckedOnly),
      'shopping:anon:h1:checked_only_ids',
    );
  });

  test('低库存候选：走全量集合、按家庭过滤、排除特殊空间、按阈值判定', () {
    final allItems = <Item>[
      _item(id: 'a', houseId: 'h1', spaceId: 'room', quantity: 1), // 低库存
      _item(id: 'b', houseId: 'h1', spaceId: 'room', quantity: 5), // 高于阈值
      _item(id: 'c', houseId: 'h1', spaceId: 'trash', quantity: 0), // 垃圾桶
      _item(id: 'd', houseId: 'h1', spaceId: 'pending', quantity: 0), // 待整理
      _item(id: 'e', houseId: 'h1', spaceId: 'recycle', quantity: 0), // 回收站
      _item(id: 'f', houseId: 'h1', spaceId: 'room', quantity: 0), // 无阈值
      _item(id: 'g', houseId: 'h2', spaceId: 'room', quantity: 0), // 别的家庭
    ];
    final thresholds = <String, int>{
      'a': 2,
      'b': 3,
      'c': 2,
      'd': 2,
      'e': 2,
      'g': 2,
    };
    final candidates = ShoppingScope.lowStockCandidates(
      allItems: allItems,
      houseId: 'h1',
      specialSpaceIds: const {'trash', 'pending', 'recycle'},
      thresholds: thresholds,
    );

    expect(candidates.map((e) => e.id).toList(), ['a']);
  });

  test('角标口径：待购数 = 未勾选的候选数', () {
    final candidates = <Item>[
      _item(id: 'a', houseId: 'h1', spaceId: 'room', quantity: 0),
      _item(id: 'b', houseId: 'h1', spaceId: 'room', quantity: 0),
      _item(id: 'c', houseId: 'h1', spaceId: 'room', quantity: 0),
    ];
    expect(
      ShoppingScope.pendingCount(candidates: candidates, checkedIds: const {}),
      3,
    );
    expect(
      ShoppingScope.pendingCount(candidates: candidates, checkedIds: const {'a', 'b'}),
      1,
    );
    // 勾选了已不在候选里的物品，不会把角标算成负数
    expect(
      ShoppingScope.pendingCount(
          candidates: candidates, checkedIds: const {'a', 'b', 'c', 'z'}),
      0,
    );
  });

  test('切家庭互不串、切回家庭状态保留（本机 prefs 往返）', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    const user = 'alice';

    String k(String house, String name) =>
        ShoppingScope.key(username: user, houseId: house, name: name);

    // A 家：手动条目 + 勾选态 + 模式
    await prefs.setString(k('h1', ShoppingScope.kManual), '[{"name":"牛奶","qty":2}]');
    await prefs.setStringList(k('h1', ShoppingScope.kCheckedOnly), ['it1']);
    await prefs.setBool(k('h1', ShoppingScope.kRestockMode), false);

    // 切到 B 家：读不到 A 家的任何状态
    expect(prefs.getString(k('h2', ShoppingScope.kManual)), isNull);
    expect(prefs.getStringList(k('h2', ShoppingScope.kCheckedOnly)), isNull);
    expect(prefs.getBool(k('h2', ShoppingScope.kRestockMode)), isNull);

    // B 家独立写入
    await prefs.setString(k('h2', ShoppingScope.kManual), '[{"name":"电池","qty":1}]');
    await prefs.setStringList(k('h2', ShoppingScope.kCheckedOnly), ['it2']);
    await prefs.setBool(k('h2', ShoppingScope.kRestockMode), true);

    // 切回 A 家：状态原样保留
    expect(prefs.getString(k('h1', ShoppingScope.kManual)), '[{"name":"牛奶","qty":2}]');
    expect(prefs.getStringList(k('h1', ShoppingScope.kCheckedOnly)), ['it1']);
    expect(prefs.getBool(k('h1', ShoppingScope.kRestockMode)), false);
    // 且两家数据互不影响
    expect(prefs.getString(k('h2', ShoppingScope.kManual)), '[{"name":"电池","qty":1}]');
    expect(prefs.getStringList(k('h2', ShoppingScope.kCheckedOnly)), ['it2']);
  });

  test('换账号不沿用上一个账号的清单状态', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();

    await prefs.setString(
      ShoppingScope.key(username: 'alice', houseId: 'h1', name: ShoppingScope.kManual),
      '[{"name":"牛奶","qty":2}]',
    );
    expect(
      prefs.getString(
        ShoppingScope.key(username: 'bob', houseId: 'h1', name: ShoppingScope.kManual),
      ),
      isNull,
    );
  });
}
