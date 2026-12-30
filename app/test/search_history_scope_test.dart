// v1.15.0 A6（G16 后半）：搜索历史写入时机与作用域。
//
// 旧行为：防抖落定即写（边打字边入库，半截词也存）；键为账号级 → 换家庭串历史。
// 现行为：只在「提交 / 点历史项 / 失焦」三态写；键带 houseId，走 house: 作用域。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/utils/prefs_namespace.dart';

String _src(String rel) => File(rel)
    .readAsStringSync()
    .replaceAll('\r\n', '\n');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('键作用域：home_search_history_<houseId> 落到 house:', () {
    expect(
      PrefsNamespace.keyFor('home_search_history_h1'),
      'house:home_search_history_h1',
    );
    // 键名已带 houseId，不同家庭天然不同键
    expect(
      PrefsNamespace.keyFor('home_search_history_h1') ==
          PrefsNamespace.keyFor('home_search_history_h2'),
      isFalse,
    );
  });

  test('存储隔离：两个家庭的历史互不干扰', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setStringList('home_search_history_h1', <String>['电池']);
    await prefs.setStringList('home_search_history_h2', <String>['牛奶']);

    expect(prefs.getStringList('home_search_history_h1'), <String>['电池']);
    expect(prefs.getStringList('home_search_history_h2'), <String>['牛奶']);

    final raw = await SharedPreferences.getInstance();
    expect(raw.containsKey('house:home_search_history_h1'), isTrue);
    expect(raw.containsKey('house:home_search_history_h2'), isTrue);
    expect(raw.containsKey('home_search_history'), isFalse,
        reason: '不再写账号级裸键');
  });

  test('登出：house: 作用域的历史一并清掉', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setStringList('home_search_history_h1', <String>['电池']);
    await prefs.clearAccount();

    final raw = await SharedPreferences.getInstance();
    expect(raw.containsKey('house:home_search_history_h1'), isFalse);
  });

  test('写入时机：防抖落定不再写历史，三态入口都在', () {
    final filter = _src('lib/pages/home/home_sections/search_filter.dart');
    final debounce =
        RegExp(r'void _applySearchDebounced\(String value\) \{[\s\S]*?\n  \}')
            .firstMatch(filter);
    expect(debounce, isNotNull);
    expect(debounce!.group(0)!.contains('_addSearchHistory'), isFalse,
        reason: '中间词不入库：防抖落定不得写历史');
    expect(filter.contains('onSubmitted: _submitSearch'), isTrue);
    expect(filter.contains('void _onSearchFocusLost()'), isTrue);
    expect(filter.contains(r'_kSearchHistoryPref}_$houseId'), isTrue);
    // 三态之一：点历史项仍写（_applyHistoryQuery 内）
    expect(filter.contains('_addSearchHistory(q);'), isTrue);

    final home = _src('lib/pages/home/home_tab.dart');
    expect(home.contains('_searchFocus.addListener(_onSearchFocusLost);'), isTrue);
    expect(home.contains('_searchFocus.removeListener(_onSearchFocusLost);'),
        isTrue);
    expect(home.contains('_syncSearchHistoryScope();'), isTrue);

    final ns = _src('lib/utils/prefs_namespace.dart');
    expect(ns.contains("'home_search_history_',"), isTrue);
  });
}
