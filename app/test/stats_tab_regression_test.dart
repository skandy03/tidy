// v1.13.13 第 7 项（F3）：统计口径与崩溃修复回归。
//
// 纯函数单测（金额格式 / 按数量合计 / 未分类入图例 / 未知空间不抛异常 /
// 多标签各计一次 / 二级图含全部子空间）+ stats_tab 源码口径断言（防回退）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/pages/stats/stats_aggregation.dart';
import 'package:tidy/utils/money_format.dart';

class _FakeItem {
  final int quantity;
  final String? category;
  final String? spaceId;
  final String? tags;
  final String? subcategoryId;
  final String houseId;

  const _FakeItem({
    this.quantity = 1,
    this.category,
    this.spaceId,
    this.tags,
    this.subcategoryId,
    this.houseId = 'h1',
  });
}

class _FakeSpace {
  final String id;
  final String type;
  const _FakeSpace(this.id, this.type);
}

int _total(Map<String, int> m) => m.values.fold<int>(0, (s, v) => s + v);

void main() {
  group('金额格式：千分位 + 两位小数，不截断', () {
    test('一万以上不再被截成整数（¥10000.99 → ¥10,000.99）', () {
      expect(formatMoney(10000.99), '10,000.99');
      expect(formatMoney(10000), '10,000.00');
      expect(formatMoney(1234567.891), '1,234,567.89');
      expect(formatCurrency(10000.99), '¥10,000.99');
    });

    test('千分位与小数位边界', () {
      expect(formatMoney(0), '0.00');
      expect(formatMoney(12.5), '12.50');
      expect(formatMoney(999.994), '999.99');
      expect(formatMoney(999.999), '1,000.00');
      expect(formatMoney(-1234.5), '-1,234.50');
      expect(formatMoney(999999.99), '999,999.99');
    });
  });

  group('饼图聚合口径：按数量合计', () {
    test('按 quantity 之和而非件数（30 个 + 2 瓶 → 32）', () {
      final items = [
        const _FakeItem(quantity: 30, category: '食材'),
        const _FakeItem(quantity: 2, category: '清洁'),
      ];
      expect(aggregateByCategory(items), {'食材': 30, '清洁': 2});
    });

    test('数量 ≤ 0 的物品不产生扇区', () {
      final items = [
        const _FakeItem(quantity: 0, category: '食材'),
        const _FakeItem(quantity: 3, category: '食材'),
      ];
      expect(aggregateByCategory(items), {'食材': 3});
      expect(aggregateByCategory([const _FakeItem(quantity: 0, category: 'x')]), isEmpty);
    });

    test('未分类 / 空分类保留在图例里，不再被剔掉', () {
      final items = [
        const _FakeItem(quantity: 3, category: '食材'),
        const _FakeItem(quantity: 2), // category 为空
        const _FakeItem(quantity: 4, category: '  '),
      ];
      expect(aggregateByCategory(items), {'食材': 3, '未分类': 6});
      expect(_total(aggregateByCategory(items)), 9);
    });
  });

  group('空间维度：找不到空间不再抛异常', () {
    const names = {'s0': '家', 's1': '厨房', 's2': '抽屉', 's3': '小格', 'x0': '别家'};
    const parents = <String, String?>{
      's0': null,
      's1': 's0',
      's2': 's1',
      's3': 's2',
      'x0': null,
    };

    test('孙空间上溯到顶层；空间不存在 / 为空归「未知位置」', () {
      final items = [
        const _FakeItem(quantity: 5, spaceId: 's3'), // 三层孙空间 → 上溯到「家」
        const _FakeItem(quantity: 2, spaceId: 'gone'), // 空间不存在
        const _FakeItem(quantity: 1), // spaceId 为空
        const _FakeItem(quantity: 4, spaceId: 'x0'), // 另一个顶层空间
      ];
      final agg = aggregateBySpace(items, names, parents);
      expect(agg, {'家': 5, '未知位置': 3, '别家': 4});
    });

    test('父子成环不死循环', () {
      const cycNames = {'a': 'A', 'b': 'B'};
      const cycParents = <String, String?>{'a': 'b', 'b': 'a'};
      expect(topLevelSpaceName('a', cycNames, cycParents), 'A');
      expect(
        _total(aggregateBySpace([const _FakeItem(quantity: 2, spaceId: 'a')], cycNames, cycParents)),
        2,
      );
    });

    test('二级空间分布含全部子空间（孙空间并入一级子空间）', () {
      final items = [
        const _FakeItem(quantity: 1, spaceId: 's0'), // 顶层自身
        const _FakeItem(quantity: 2, spaceId: 's1'), // 一级子空间
        const _FakeItem(quantity: 3, spaceId: 's2'), // 二级子空间
        const _FakeItem(quantity: 4, spaceId: 's3'), // 三级子空间
        const _FakeItem(quantity: 5, spaceId: 'x0'), // 不在该顶层子树内 → 不计
      ];
      final agg = aggregateSubSpace(items, 's0', names, parents);
      expect(agg, {'家': 1, '厨房': 9});
      expect(_total(agg), 10, reason: '各扇区合计 = 该顶层子树全部数量（1+2+3+4）');
    });
  });

  group('标签维度：多标签按每个标签各计一次', () {
    test('逗号分隔 + 去空白 + 去重；空标签归「无标签」', () {
      final items = [
        const _FakeItem(quantity: 4, tags: '厨房,清洁'),
        const _FakeItem(quantity: 2, tags: '厨房, 清洁 ,厨房'), // 重复与空白
        const _FakeItem(quantity: 1, tags: '   '),
        const _FakeItem(quantity: 3),
      ];
      expect(aggregateByTag(items), {'厨房': 6, '清洁': 6, '无标签': 4});
      // 合计可大于物品总数（多标签各计一次）
      expect(_total(aggregateByTag(items)), 16);
      expect(items.fold<int>(0, (s, e) => s + e.quantity), 10);
    });

    test('二级关联标签按数量合计；只有所选标签时归「无其他标签」', () {
      final items = [
        const _FakeItem(quantity: 3, tags: '厨房,清洁'),
        const _FakeItem(quantity: 2, tags: '厨房,收纳'),
        const _FakeItem(quantity: 5, tags: '厨房'),
        const _FakeItem(quantity: 7, tags: '卧室'), // 未命中
      ];
      expect(aggregateRelatedTags(items, '厨房'), {'清洁': 3, '收纳': 2});
      expect(
        aggregateRelatedTags([const _FakeItem(quantity: 5, tags: '厨房')], '厨房'),
        {'无其他标签': 5},
      );
      expect(aggregateRelatedTags([const _FakeItem(quantity: 5, tags: '卧室')], '厨房'), isEmpty);
    });
  });

  group('二级分类分布', () {
    test('按数量合计，缺二级归「未分类」；未分类一级也可下钻', () {
      final items = [
        const _FakeItem(quantity: 4, category: '食材', subcategoryId: 'sub1'),
        const _FakeItem(quantity: 1, category: '食材'),
        const _FakeItem(quantity: 2), // 未分类
      ];
      expect(
        aggregateSubcategory(items, '食材', {'sub1': '蔬菜'}),
        {'蔬菜': 4, '未分类': 1},
      );
      expect(aggregateSubcategory(items, '未分类', const {}), {'未分类': 2});
    });
  });

  group('stats_tab 源码口径断言（防回退）', () {
    final src = File('lib/pages/stats/stats_tab.dart').readAsStringSync();

    test('总价走 formatMoney，不再截断成整数', () {
      expect(src.contains('formatMoney(totalValue)'), isTrue);
      expect(src.contains('totalValue.toInt()'), isFalse);
    });

    test('未知空间不再抛异常，改走聚合兜底', () {
      expect(src.contains("throw Exception('Space not found')"), isFalse);
      expect(src.contains('aggregateBySpace('), isTrue);
      expect(src.contains('aggregateByTag('), isTrue);
    });

    test('饼图提示写明数量口径与多标签口径', () {
      expect(src.contains('按数量合计，混合单位仅供参考'), isTrue);
      expect(src.contains('多标签物品按每个标签各计一次'), isTrue);
    });
  });

  // v1.13.15 M1：统计口径统一排除回收站/垃圾桶（pending 待整理仍计入）
  group('M1 统计口径排除回收站/垃圾桶', () {
    test('excludedStatsSpaceIds 只收 recycle / trash', () {
      const spaces = [
        _FakeSpace('s-room', 'room'),
        _FakeSpace('s-pending', 'pending'),
        _FakeSpace('s-trash', 'trash'),
        _FakeSpace('s-recycle', 'recycle'),
      ];
      expect(excludedStatsSpaceIds(spaces), {'s-trash', 's-recycle'});
    });

    test('filterStatsItems：同家庭 + 排除 trash/recycle，pending 保留', () {
      final items = [
        const _FakeItem(quantity: 3, category: '食材', spaceId: 's-room'),
        const _FakeItem(quantity: 2, category: '食材', spaceId: 's-pending'),
        const _FakeItem(quantity: 1, category: '食材', spaceId: 's-trash'),
        const _FakeItem(quantity: 4, category: '食材', spaceId: 's-recycle'),
        const _FakeItem(quantity: 5, category: '食材', spaceId: 's-room', houseId: 'h2'),
      ];
      final scoped = filterStatsItems(
        items,
        houseId: 'h1',
        excludedSpaceIds: {'s-trash', 's-recycle'},
      );
      expect(scoped.map((e) => e.spaceId).toList(), ['s-room', 's-pending']);
      expect(_total(aggregateByCategory(scoped)), 5);
    });

    test('统计页统一走 helper（防回退）', () {
      for (final rel in [
        'lib/pages/stats/stats_tab.dart',
        'lib/pages/stats/declutter_page.dart',
        'lib/pages/stats/low_stock_items_page.dart',
        'lib/pages/stats/pending_value_items_page.dart',
        'lib/pages/stats/total_value_items_page.dart',
      ]) {
        final s = File(rel).readAsStringSync();
        expect(s.contains('excludedStatsSpaceIds('), isTrue, reason: rel);
      }
      for (final rel in [
        'lib/pages/stats/stats_tab.dart',
        'lib/pages/stats/declutter_page.dart',
        'lib/pages/stats/pending_value_items_page.dart',
        'lib/pages/stats/total_value_items_page.dart',
      ]) {
        final s = File(rel).readAsStringSync();
        expect(s.contains('filterStatsItems('), isTrue, reason: rel);
      }
    });

    test('今日价格卡补 houseId 与特殊空间过滤（M14 共用 helper）', () {
      final today = File('lib/pages/home/home_sections/today_summary.dart')
          .readAsStringSync();
      expect(today.contains('excludedStatsSpaceIds(spaceProvider.spaces)'), isTrue);
      final banner = File('lib/pages/home/home_sections/statistics_banner.dart')
          .readAsStringSync();
      expect(banner.contains('filterStatsItems('), isTrue);
      expect(
        File('lib/pages/home/home_tab.dart').readAsStringSync(),
        contains("import '../../domain/expiry_filter.dart';"),
      );
      // v1.15.0 A1：过期/临期判定统一走 domain/expiry_filter 的 scope helper
      final expiredPage =
          File('lib/pages/home/expired_items_page.dart').readAsStringSync();
      expect(expiredPage.contains('expiredItemsInScope('), isTrue);
      expect(expiredPage.contains('expiringItemsInScope('), isTrue);
      expect(today.contains('expiredItemsInScope('), isTrue);
      expect(today.contains('expiringItemsInScope('), isTrue);
      final stats =
          File('lib/pages/stats/stats_tab.dart').readAsStringSync();
      expect(stats.contains('expiredItemsInScope('), isTrue);
      expect(stats.contains('expiringItemsInScope('), isTrue);
    });
  });
}
