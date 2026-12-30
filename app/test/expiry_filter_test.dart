// v1.15.0 A1（G2 + G14）：过期过滤统一 helper 同 fixture 一致性单测。
//
// 目标：同一份物品数据下，「首页今日待办」「统计页」「过期子页」三处
// 的已过期 / 即将过期数字与列表完全一致，防止再出现各写一套过滤。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/domain/expiry_filter.dart';
import 'package:tidy/models/models.dart';

class _FakeSpace {
  const _FakeSpace(this.id, this.type);
  final String id;
  final String type;
}

Item _item(
  String id, {
  String houseId = 'h1',
  required String spaceId,
  DateTime? expireDate,
  String? customAttributes,
}) {
  final now = DateTime(2026, 1, 1);
  return Item(
    id: id,
    houseId: houseId,
    spaceId: spaceId,
    name: id,
    quantity: 1,
    unit: '个',
    expireDate: expireDate,
    customAttributes: customAttributes,
    creatorId: 'u1',
    modifierId: 'u1',
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  final now = DateTime(2026, 1, 15, 10, 30);
  const threshold = 7;

  const spaces = <_FakeSpace>[
    _FakeSpace('s-room', 'room'),
    _FakeSpace('s-pending', 'pending'),
    _FakeSpace('s-trash', 'trash'),
    _FakeSpace('s-recycle', 'recycle'),
  ];

  final items = <Item>[
    _item('a', spaceId: 's-room', expireDate: DateTime(2026, 1, 10)), // 已过期 5 天
    _item('b', spaceId: 's-pending', expireDate: DateTime(2026, 1, 14)), // 已过期 1 天（待整理计入）
    _item('c', spaceId: 's-trash', expireDate: DateTime(2026, 1, 5)), // 垃圾桶排除
    _item('d', spaceId: 's-recycle', expireDate: DateTime(2026, 1, 1)), // 回收站排除
    _item('e', spaceId: 's-room', expireDate: DateTime(2026, 1, 15)), // 今天过期（临期）
    _item('f', spaceId: 's-room', expireDate: DateTime(2026, 1, 20)), // 5 天后（临期）
    _item('g', spaceId: 's-room', expireDate: DateTime(2026, 2, 20)), // 更晚（不计临期）
    _item('h', spaceId: 's-room', expireDate: DateTime(2026, 1, 10),
        customAttributes: 'warranty'), // 保修过保，不计食品过期
    _item('i', houseId: 'h2', spaceId: 's-room', expireDate: DateTime(2026, 1, 10)), // 别家
    _item('j', spaceId: 's-pending', expireDate: DateTime(2026, 1, 16)), // 1 天后（临期，待整理计入）
  ];

  test('excludedStatsSpaceIds 只收 recycle / trash（pending 计入）', () {
    expect(excludedStatsSpaceIds(spaces), {'s-trash', 's-recycle'});
  });

  test('同 fixture：首页摘要 / 统计页 / 过期子页 数字完全一致', () {
    final excluded = excludedStatsSpaceIds(spaces);

    // ① 首页今日待办（today_summary.dart 的取数方式）
    final homeExpired = expiredItemsInScope(
      items,
      houseId: 'h1',
      excludedSpaceIds: excluded,
      now: now,
    );
    final homeExpiring = expiringItemsInScope(
      items,
      houseId: 'h1',
      days: threshold,
      excludedSpaceIds: excluded,
      now: now,
    );

    // ② 统计页（stats_tab.dart 的取数方式）
    final statsScoped = filterStatsItems(
      items,
      houseId: 'h1',
      excludedSpaceIds: excluded,
    );
    final statsExpired = expiredItemsInScope(
      statsScoped,
      houseId: 'h1',
      excludedSpaceIds: excluded,
      now: now,
    );
    final statsExpiring = expiringItemsInScope(
      statsScoped,
      houseId: 'h1',
      days: threshold,
      excludedSpaceIds: excluded,
      now: now,
    );

    // ③ 过期子页（expired_items_page.dart 的取数方式）
    final pageExpired = expiredItemsInScope(
      items,
      houseId: 'h1',
      excludedSpaceIds: excluded,
      now: now,
    );
    final pageExpiring = expiringItemsInScope(
      items,
      houseId: 'h1',
      days: threshold,
      excludedSpaceIds: excluded,
      now: now,
    );

    expect(homeExpired.map((e) => e.id), ['a', 'b']);
    expect(homeExpiring.map((e) => e.id), ['e', 'f', 'j']);
    expect(statsExpired.length, homeExpired.length);
    expect(statsExpiring.length, homeExpiring.length);
    expect(pageExpired.length, homeExpired.length);
    expect(pageExpiring.length, homeExpiring.length);
    expect(pageExpired.map((e) => e.id).toList(),
        statsExpired.map((e) => e.id).toList());
    expect(pageExpiring.map((e) => e.id).toList(),
        statsExpiring.map((e) => e.id).toList());

    // 统计总量口径：同家庭 + 排除回收站/垃圾桶（pending 计入）→ a,b,e,f,g,h,j 共 7 件
    // （h 是保修物品：计入总量，但不算食品「已过期/即将过期」）
    expect(statsScoped.length, 7);
  });

  test('过期判定走本地日历日：当日不算已过期，次日起算', () {
    final sameDay = _item('x', spaceId: 's-room', expireDate: DateTime(2026, 1, 15));
    final nextDay = _item('y', spaceId: 's-room', expireDate: DateTime(2026, 1, 14));
    expect(isExpiredByCalendarDay(sameDay, now: now), isFalse);
    expect(isExpiredByCalendarDay(nextDay, now: now), isTrue);
  });

  test('统一 helper 落点守卫：三处页面都从 domain/expiry_filter 取数', () {
    for (final rel in [
      'lib/pages/home/home_sections/today_summary.dart',
      'lib/pages/stats/stats_tab.dart',
      'lib/pages/home/expired_items_page.dart',
    ]) {
      final src = File(rel).readAsStringSync();
      expect(src.contains('expiredItemsInScope('), isTrue, reason: rel);
      expect(src.contains('expiringItemsInScope('), isTrue, reason: rel);
    }
    // 过期子页与统计页不得再手写 recycle/trash 过滤
    final expiredPage =
        File('lib/pages/home/expired_items_page.dart').readAsStringSync();
    expect(expiredPage.contains("s.type == 'recycle' || s.type == 'trash'"),
        isFalse);
    expect(expiredPage.contains('import \'../../domain/expiry_filter.dart\';'),
        isTrue);
  });
}
