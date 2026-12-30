import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/utils/settings_search.dart';

void main() {
  test('v1.15.0 V6：空查询恒匹配', () {
    expect(settingsEntryMatches('', ['系统设置']), isTrue);
    expect(settingsEntryMatches('   ', ['系统设置']), isTrue);
  });

  test('标题 / 解释 / 关键词任一命中即可', () {
    const fields = ['备份与恢复', '数据备份 · AI 与扫码配置备份', '备份 恢复 导出 导入 迁移 配置'];
    expect(settingsEntryMatches('备份', fields), isTrue);
    expect(settingsEntryMatches('导出', fields), isTrue);
    expect(settingsEntryMatches('恢复', fields), isTrue);
    expect(settingsEntryMatches('扫码', fields), isTrue);
    expect(settingsEntryMatches('蓝牙', fields), isFalse);
  });

  test('大小写不敏感', () {
    expect(settingsEntryMatches('ai', ['AI 设置', '大模型 API 配置']), isTrue);
    expect(settingsEntryMatches('API', ['AI 设置', '大模型 api 配置']), isTrue);
  });

  test('查询两端空白被裁掉', () {
    expect(settingsEntryMatches('  备份  ', ['备份与恢复']), isTrue);
  });

  test('源码守卫：设置卡有搜索框、空结果提示与清除入口', () {
    final src =
        File('lib/pages/profile/profile_tab.dart').readAsStringSync();
    expect(src.contains('_settingsEntries('), isTrue);
    expect(src.contains('搜索设置项'), isTrue);
    expect(src.contains('没有匹配'), isTrue);
    expect(src.contains('void _clearSettingsSearch()'), isTrue);
    expect(src.contains('class _SettingsEntry'), isTrue);
    expect(src.contains('settingsEntryMatches(query'), isTrue);
    expect(src.contains('_settingsSearchController.dispose()'), isTrue);
  });
}
