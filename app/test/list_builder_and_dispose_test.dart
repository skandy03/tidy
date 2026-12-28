// v1.13.14 第 6 项（P2，§3-E.6 / 7 / 8）：列表长尾与资源回收。
//
// 静态断言，钉住四件事：
// 1) 数据驱动的长列表走 ListView.builder 懒加载（此前一次性构造全部子控件）；
// 2) 录入表单 7 个 controller 在 dispose 里对称释放（此前从未释放）；
// 3) 首页外层不再整页监听 ItemProvider（改物品只重建列表区）；
// 4) 根页 Tab 按需构建 + 返回拦截。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  String readRel(String rel) {
    final f = File(rel);
    if (!f.existsSync()) {
      fail('文件不存在：$rel');
    }
    return f.readAsStringSync();
  }

  /// 统计 lib 下某段源码的出现次数（跳过注释行，避免注释里的示例误计）。
  int countInLib(String needle, {List<String> skipLines = const []}) {
    var n = 0;
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      for (final line in entity.readAsLinesSync()) {
        final t = line.trim();
        if (t.startsWith('//') || t.startsWith('*')) continue;
        if (skipLines.any((s) => line.contains(s))) continue;
        if (line.contains(needle)) n++;
      }
    }
    return n;
  }

  test('长列表改懒加载：10 处数据驱动 ListView 全部走 builder', () {
    const files = [
      'lib/pages/stats/declutter_page.dart',
      'lib/pages/space/space_sections/breadcrumb_browser.dart',
      'lib/pages/profile/family_activity_page.dart',
      'lib/pages/qr/qr_print_center_page.dart',
      'lib/pages/space/space_hierarchy_page.dart',
      'lib/pages/inventory/inventory_check_page.dart',
      'lib/pages/inventory/inventory_session_page.dart',
      'lib/pages/loan/loan_detail_page.dart',
      'lib/pages/add/item_form_page.dart',
      'lib/pages/profile/backup_transfer_page.dart',
    ];
    for (final f in files) {
      expect(readRel(f), contains('ListView.builder('), reason: '$f 应改懒加载');
    }
    // 旧的一次性构造写法不再出现
    expect(
      readRel('lib/pages/stats/declutter_page.dart'),
      isNot(contains('...candidates.map((c) => _buildCandidateCard')),
    );
    expect(
      readRel('lib/pages/space/space_sections/breadcrumb_browser.dart'),
      isNot(contains('...currentSpaceItems.map((item) => _buildItemCard')),
    );
    expect(
      readRel('lib/pages/inventory/inventory_check_page.dart'),
      isNot(contains('...items.map((item) => _buildItemRow')),
    );
    // 全库非 builder 的 ListView( 不超过 30 处（本项前 41 → 31 → 30）
    expect(
      countInLib('ListView(', skipLines: [
        'ListView.builder',
        'ListView.separated',
        'ListView.custom',
        'ReorderableListView',
      ]),
      lessThanOrEqualTo(30),
    );
  });

  test('录入表单：7 个 controller 在 dispose 对称释放', () {
    final src = readRel('lib/pages/add/item_form_page.dart');
    expect(src, contains('void dispose() {'));
    for (final c in const [
      '_nameController',
      '_quantityController',
      '_unitController',
      '_priceController',
      '_totalPriceController',
      '_noteController',
      '_lowStockThresholdController',
    ]) {
      expect(src, contains('$c.dispose();'), reason: '$c 未释放');
    }
    expect(src, contains('super.dispose();'));
  });

  test('首页：外层只监听 SpaceProvider，不再整页重建', () {
    final src = readRel('lib/pages/home/home_tab.dart');
    expect(src, contains('return Consumer<SpaceProvider>('));
    expect(src, isNot(contains('return Consumer2<SpaceProvider, ItemProvider>(')));
    expect(src, contains('final itemProvider = context.read<ItemProvider>();'));
  });

  test('根页：Tab 按需构建 + 返回拦截', () {
    final src = readRel('lib/pages/home_page.dart');
    expect(src, contains('_tabBuilt'));
    expect(src, contains('_tabBuilt[i] ? _tabs[i] : const SizedBox.shrink()'));
    expect(src, contains('return PopScope('));
    expect(src, contains('canPop: _currentIndex == 0'));
    expect(src, contains('_selectTab(0)'));
  });

  test('shrinkWrap 不增加：全库 ≤ 14 处（本项前 15）', () {
    expect(countInLib('shrinkWrap: true'), lessThanOrEqualTo(14));
    // 父级 Expanded 已紧约束的那处冗余已去掉
    expect(
      readRel('lib/pages/item/detail_sections/move_actions.dart'),
      isNot(contains('shrinkWrap: true')),
    );
  });
}
