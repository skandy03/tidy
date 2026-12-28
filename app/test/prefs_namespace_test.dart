// v1.13.14 第 11 项（P2，§3-F F7）：SharedPreferences 三作用域命名空间与一次性迁移。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/services/logout_cleanup.dart';
import 'package:tidy/utils/prefs_namespace.dart';

const alice = PrefsIdentity(serverUrl: 'https://nas-a.example', accountKey: 'alice');
const bob = PrefsIdentity(serverUrl: 'https://nas-a.example', accountKey: 'bob');
const aliceOtherServer =
    PrefsIdentity(serverUrl: 'https://nas-b.example', accountKey: 'alice');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('三作用域键名', () {
    test('device / account / house 分桶互不重叠', () {
      expect(PrefsNamespace.keyFor('home_display_mode'), 'dev:home_display_mode');
      expect(PrefsNamespace.scopeOf('home_display_mode'), PrefsScope.device);

      expect(PrefsNamespace.keyFor('ai_providers_json', identity: alice),
          '${PrefsNamespace.accountPrefixOf(alice)}ai_providers_json');
      expect(PrefsNamespace.scopeOf('ai_providers_json'), PrefsScope.account);

      expect(PrefsNamespace.keyFor('activity_last_seen_h1'),
          'house:activity_last_seen_h1');
      expect(PrefsNamespace.scopeOf('category_fix_done_h2'), PrefsScope.house);
    });

    test('账号 / 服务器任一变化都换命名空间，且不泄露明文', () {
      final a = PrefsNamespace.keyFor('ai_providers_json', identity: alice);
      final b = PrefsNamespace.keyFor('ai_providers_json', identity: bob);
      final c = PrefsNamespace.keyFor('ai_providers_json', identity: aliceOtherServer);
      expect({a, b, c}.length, 3);
      for (final k in {a, b, c}) {
        expect(k, isNot(contains('alice')));
        expect(k, isNot(contains('nas-a')));
      }
    });

    test('已带命名空间与 shopping: 键幂等返回', () {
      expect(PrefsNamespace.keyFor('dev:home_display_mode'), 'dev:home_display_mode');
      expect(PrefsNamespace.keyFor('acc:deadbeef|1234:token'), 'acc:deadbeef|1234:token');
      expect(PrefsNamespace.keyFor('house:activity_last_seen_h1'),
          'house:activity_last_seen_h1');
      expect(PrefsNamespace.keyFor('shopping:u1:h1:checked'),
          'shopping:u1:h1:checked');
    });
  });

  group('读写隔离与一次性迁移', () {
    test('同账号换服务器 / 换账号读不到对方个人态，设备级共享', () async {
      final raw = await SharedPreferences.getInstance();
      await NamespacedPrefs(raw, alice).setString('ai_providers_json', 'alice-data');
      await NamespacedPrefs(raw, bob).setString('ai_providers_json', 'bob-data');
      expect(NamespacedPrefs(raw, alice).getString('ai_providers_json'), 'alice-data');
      expect(NamespacedPrefs(raw, bob).getString('ai_providers_json'), 'bob-data');
      expect(NamespacedPrefs(raw, aliceOtherServer).getString('ai_providers_json'), isNull);

      await NamespacedPrefs(raw, alice).setString('home_display_mode', 'expire');
      expect(NamespacedPrefs(raw, bob).getString('home_display_mode'), 'expire');
    });

    test('旧裸键一次性迁移：读旧键 → 写新键 → 清旧键', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'serverUrl': 'https://nas-a.example',
        'username': 'alice',
        'ai_providers_json': 'legacy-ai',
        'enable_expire_notification': true,
        'activity_last_seen_h1': '2026-12-28',
      });
      final raw = await SharedPreferences.getInstance();
      final migrated = await PrefsNamespace.migrateLegacyAll(raw);
      expect(migrated, 5);

      final nsKey = PrefsNamespace.keyFor('ai_providers_json', identity: alice);
      expect(raw.getString(nsKey), 'legacy-ai');
      expect(raw.containsKey('ai_providers_json'), isFalse);
      expect(raw.getBool('dev:enable_expire_notification'), isTrue);
      expect(raw.containsKey('enable_expire_notification'), isFalse);
      expect(raw.getString('house:activity_last_seen_h1'), '2026-12-28');

      // 再跑一次幂等，不重复计数
      expect(await PrefsNamespace.migrateLegacyAll(raw), 0);
    });

    test('未走启动迁移时，读旧键仍透明回落并顺带迁移', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'barcode_api_key_apizero': 'sk-legacy',
      });
      final raw = await SharedPreferences.getInstance();
      final prefs = NamespacedPrefs(raw, alice);
      expect(prefs.getString('barcode_api_key_apizero'), 'sk-legacy');
      // 异步迁移落盘后旧键清理
      await Future<void>.delayed(Duration.zero);
      expect(raw.getString(
          '${PrefsNamespace.accountPrefixOf(alice)}barcode_api_key_apizero'),
          'sk-legacy');
      expect(raw.containsKey('barcode_api_key_apizero'), isFalse);
    });

    test('登出只清账号级 / 家庭级，设备级保留', () async {
      final raw = await SharedPreferences.getInstance();
      final prefs = NamespacedPrefs(raw, alice);
      await prefs.setString('ai_providers_json', 'alice-ai');
      await prefs.setString('home_display_mode', 'expire');
      await prefs.setString('thermal_printer_mac', 'AA:BB');
      await prefs.setString('activity_last_seen_h1', 'seen');
      await prefs.setString('serverUrl', 'https://nas-a.example');
      await prefs.setString('username', 'alice');

      await LogoutCleanup.run(cancelNotifications: false);

      expect(raw.containsKey('${PrefsNamespace.accountPrefixOf(alice)}ai_providers_json'),
          isFalse);
      expect(raw.containsKey('house:activity_last_seen_h1'), isFalse);
      expect(raw.getString('dev:home_display_mode'), 'expire');
      expect(raw.getString('dev:thermal_printer_mac'), 'AA:BB');
      expect(raw.getString('dev:serverUrl'), 'https://nas-a.example');
      expect(raw.getString('dev:username'), 'alice');
    });
  });

  group('全量接入点', () {
    test('app/lib 全部调用点走 NamespacedPrefs，设置页标注作用域', () {
      final lib = Directory('lib');
      var naked = <String>[];
      for (final entity in lib.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final p = entity.path.replaceAll('\\', '/');
        if (p.endsWith('utils/prefs_namespace.dart')) continue;
        if (entity.readAsStringSync().contains('SharedPreferences.getInstance()')) {
          naked.add(p);
        }
      }
      expect(naked, isEmpty, reason: '仍有裸 SharedPreferences 入口: $naked');

      final page = File('lib/pages/profile/server_connection_page.dart').readAsStringSync();
      expect(page, contains("'仅本设备'"));
      expect(page, contains('仅隐藏本机入口，服务端不拦截'));
      expect(page, contains('仅隐藏入口'));
    });
  });
}
