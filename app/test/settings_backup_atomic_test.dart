import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:tidy/providers/settings_provider.dart';
import 'package:tidy/services/settings_backup_service.dart';
import 'package:tidy/utils/prefs_namespace.dart';

/// v1.13.12 第 8 项（F7）：设置备份补全 + 导入原子性。
void main() {
  test('导出补全：版本号 2、extras 五段、购物清单整组', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'list_view_mode': 'grid',
      'enable_loans': false,
      'expiring_threshold_days': 5,
      'preserve_exif': true,
      'thermal_printer_mac': 'AA:BB',
      'shopping:alice:h1:manual_items': '[{"name":"牛奶","qty":2}]',
    });
    final jsonStr = await SettingsBackupService().exportSettings();
    final data = jsonDecode(jsonStr) as Map<String, dynamic>;

    expect(data['version'], SettingsBackupService.currentVersion);
    expect(data['version'], 2);
    final extras = data['extras'] as Map<String, dynamic>;
    expect(extras.keys.toSet(), {'reminders', 'display', 'modules', 'thermal', 'image'});
    expect((extras['display'] as Map)['list_view_mode'], 'grid');
    expect((extras['modules'] as Map)['enable_loans'], false);
    expect((extras['reminders'] as Map)['expiring_threshold_days'], 5);
    expect((extras['image'] as Map)['preserve_exif'], true);
    expect((extras['thermal'] as Map)['thermal_printer_mac'], 'AA:BB');
    final shopping = data['shoppingList'] as Map<String, dynamic>;
    expect(shopping['shopping:alice:h1:manual_items'], '[{"name":"牛奶","qty":2}]');
  });

  test('高版本备份整包拒绝，原设置不变', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{'serverUrl': 'https://old'});
    final (ok, msg, _, _) = await SettingsBackupService().importSettings(jsonEncode({
      'version': 99,
      'serverUrl': 'https://new',
    }));
    expect(ok, isFalse);
    expect(msg, contains('更新版本'));

    final prefs = await NamespacedPrefs.getInstance();
    expect(prefs.getString('serverUrl'), 'https://old');
    expect(prefs.getString(SettingsBackupService.keyImportedAt), isNull);
  });

  test('旧版备份（缺 version / 缺新段）照常兼容导入', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{'list_view_mode': 'list'});
    final (ok, _, _, _) = await SettingsBackupService().importSettings(jsonEncode({
      'serverUrl': 'https://legacy',
      'barcode': {'provider': 'apizero'},
    }));
    expect(ok, isTrue);

    final prefs = await NamespacedPrefs.getInstance();
    expect(prefs.getString('serverUrl'), 'https://legacy');
    // 缺新段 → 本地现值保留
    expect(prefs.getString('list_view_mode'), 'list');
    expect(prefs.getString(SettingsBackupService.keyImportedAt), isNotNull);
  });

  test('非法类型整包拒绝：先写的段也不落盘，原 prefs 不变', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'serverUrl': 'https://old',
      'barcode_api_provider': 'apizero',
      'list_view_mode': 'list',
    });
    final (ok, msg, _, _) = await SettingsBackupService().importSettings(jsonEncode({
      'version': 2,
      'serverUrl': 'https://hacked',
      'barcode': {'provider': 'apibyte'},
      'extras': {
        'display': {'list_view_mode': {'bad': 'type'}},
      },
    }));
    expect(ok, isFalse);
    expect(msg, contains('导入失败'));

    final prefs = await NamespacedPrefs.getInstance();
    expect(prefs.getString('serverUrl'), 'https://old');
    expect(prefs.getString('barcode_api_provider'), 'apizero');
    expect(prefs.getString('list_view_mode'), 'list');
    expect(prefs.getString(SettingsBackupService.keyImportedAt), isNull);
  });

  test('导入后显示/模块/提醒内存态刷新（SettingsProvider 重读 prefs）', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'list_view_mode': 'list',
      'enable_loans': true,
      'expiring_threshold_days': 7,
    });
    final provider = SettingsProvider();
    await provider.init();
    expect(provider.listViewMode, 'list');
    expect(provider.enableLoans, isTrue);
    expect(provider.expiringThresholdDays, 7);

    final (ok, _, _, _) = await SettingsBackupService().importSettings(jsonEncode({
      'version': 2,
      'extras': {
        'display': {'list_view_mode': 'grid', 'data_saver_mode': true},
        'modules': {'enable_loans': false, 'enable_inventory': false},
        'reminders': {'expiring_threshold_days': 3},
      },
      'shoppingList': {
        'shopping:alice:h1:manual_items': '[{"name":"牛奶","qty":2}]',
        'shopping:alice:h1:checked_only_ids': ['it1'],
      },
    }));
    expect(ok, isTrue);

    // 页面侧导入成功后会调用 init() 重载内存态，这里直接验证重载结果
    await provider.init();
    expect(provider.listViewMode, 'grid');
    expect(provider.dataSaverMode, isTrue);
    expect(provider.enableLoans, isFalse);
    expect(provider.expiringThresholdDays, 3);

    final prefs = await NamespacedPrefs.getInstance();
    expect(prefs.getString('shopping:alice:h1:manual_items'), '[{"name":"牛奶","qty":2}]');
    expect(prefs.getStringList('shopping:alice:h1:checked_only_ids'), ['it1']);
  });
}
