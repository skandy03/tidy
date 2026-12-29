// v1.13.14 第 1 项（P1，§3-A 统计旅程）：统计/低库存/待购/断舍离/今日价格卡
// 一律按全量物品（allItemsSnapshot）统计，不再受首页搜索词/筛选影响；
// 仅「首页列表多选/全选」保留筛选后列表。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  String readRel(String rel) {
    // flutter test 工作目录为 app/，相对 lib/ 直读
    final f = File(rel);
    if (!f.existsSync()) {
      fail('文件不存在：$rel');
    }
    return f.readAsStringSync();
  }

  test('ItemProvider 暴露只读 allItemsSnapshot', () {
    final src = readRel('lib/providers/item_provider.dart');
    expect(src, contains('List<Item> get allItemsSnapshot'));
    expect(src, contains('unmodifiable'));
    expect(src, contains('v1.13.14 第 1 项'));
  });

  test('统计 / 低库存 / 待购 / 断舍离 / 今日价格卡改读 allItemsSnapshot', () {
    expect(readRel('lib/pages/stats/stats_tab.dart'),
        contains('itemProvider.allItemsSnapshot'));
    expect(readRel('lib/pages/stats/stats_tab.dart'),
        contains('不受首页搜索/筛选影响'));
    expect(readRel('lib/pages/stats/declutter_page.dart'),
        contains('itemProvider.allItemsSnapshot'));
    expect(readRel('lib/pages/stats/low_stock_items_page.dart'),
        contains('itemProvider.allItemsSnapshot'));
    expect(readRel('lib/pages/stats/pending_value_items_page.dart'),
        contains('itemProvider.allItemsSnapshot'));
    expect(readRel('lib/pages/stats/total_value_items_page.dart'),
        contains('itemProvider.allItemsSnapshot'));
    expect(readRel('lib/pages/home/home_sections/today_summary.dart'),
        contains('_buildPriceStatCards(context, itemProvider.allItemsSnapshot,'));
    // v1.13.15 M14：价格卡补 houseId + 排除回收站/垃圾桶
    expect(readRel('lib/pages/home/home_sections/today_summary.dart'),
        contains('excludedStatsSpaceIds(spaceProvider.spaces)'));
  });

  test('统计页不再直读筛选后 items；首页多选/全选保留 items 口径', () {
    final statsTab = readRel('lib/pages/stats/stats_tab.dart');
    expect(statsTab, isNot(contains('final items = itemProvider.items;')));

    final homeTab = readRel('lib/pages/home/home_tab.dart');
    expect(homeTab, contains('_selectAll(itemProvider.items)'));
  });
}
