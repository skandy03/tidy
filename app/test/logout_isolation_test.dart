import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/models/models.dart';
import 'package:tidy/providers/ai_provider.dart';
import 'package:tidy/providers/server_settings_provider.dart';
import 'package:tidy/services/logout_cleanup.dart';
import 'package:tidy/services/prefs_store.dart';

/// v1.13.11 第 10 项（F7）：登出 / 换账号本地数据隔离。
///
/// 旧行为：logout 只清 token/username，本机 AI/扫码 Key、已读状态、搜索历史、
/// 购物清单勾选、lastHouseId 全保留，且登出后停在主界面——换账号整套串号。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Map<String, Object> fullSeed() => <String, Object>{
        // 登录凭证与地址
        'serverUrl': 'https://nas.example.com',
        'token': 'tk-alice',
        'username': 'alice',
        // 个人态：AI
        'ai_providers_json': '[{"id":"p1","api_key":"sk-alice"}]',
        'ai_models_json': '[]',
        'default_chat_model_id': 'm1',
        'default_vision_model_id': 'm2',
        'ai_chat_candidates': '["p1:m1"]',
        'ai_vision_candidates': '["p1:m2"]',
        // 个人态：扫码 / 图书
        'barcode_api_key_apizero': 'bz-alice',
        'barcode_api_provider': 'apizero',
        'barcode_cache_v1': '{}',
        'book_svc_url': 'https://book.example.com',
        // 个人态：提醒去重
        'last_immediate_notification_date': '2026-12-27',
        'daily_summary_last_body': '今日巡检',
        'daily_summary_tz_version': 'Asia/Shanghai',
        // 个人态：搜索历史 / 购物清单 / 上次家庭
        'home_search_history': '["电池"]',
        'shopping_list_manual_items': '[{"name":"酱油"}]',
        'shopping_list_restock_mode': 'auto',
        'shopping_list_checked_only_ids': '["i1"]',
        'lastHouseId': 'h-alice',
        // 个人态：houseId 前缀键
        'activity_last_seen_h-alice': '2026-12-27T10:00:00Z',
        'category_fix_done_h-alice': true,
        // 设备级偏好：不得被清
        'home_display_mode': 'expire',
        'item_templates_v1': '[]',
        'thermal_printer_mac': 'AA:BB:CC:DD:EE:FF',
        'enable_expire_notification': true,
      };

  test('登出清理：个人态键全清，house 前缀键按前缀清，设备级偏好保留', () async {
    SharedPreferences.setMockInitialValues(fullSeed());
    await LogoutCleanup.run();

    final prefs = await SharedPreferences.getInstance();
    for (final k in LogoutCleanup.keys) {
      expect(prefs.containsKey(k), isFalse, reason: '个人态键应被清: $k');
    }
    expect(prefs.containsKey('activity_last_seen_h-alice'), isFalse);
    expect(prefs.containsKey('category_fix_done_h-alice'), isFalse);
    // 设备级偏好保留（这台机器怎么用，与账号无关）
    expect(prefs.getString('home_display_mode'), 'expire');
    expect(prefs.getString('item_templates_v1'), '[]');
    expect(prefs.getString('thermal_printer_mac'), 'AA:BB:CC:DD:EE:FF');
    expect(prefs.getBool('enable_expire_notification'), isTrue);
  });

  test('登出后：凭证清空、AI 配置无残留 Key、档案 token 清空但账号保留', () async {
    SharedPreferences.setMockInitialValues(fullSeed());
    final api = ApiClient.instance;
    final provider = ServerSettingsProvider(api, PrefsStore());
    await provider.init();
    expect(provider.isConfigured, isTrue);

    await provider.logout();

    final prefs = await SharedPreferences.getInstance();
    expect(api.token, isEmpty);
    expect(prefs.getString('token'), isNull);
    expect(prefs.getString('username'), isNull);
    // AI 配置页回到「无 Key」状态：换了账号不该沿用别人的 Key
    expect(prefs.getString('ai_providers_json'), isNull);
    expect(prefs.getString('default_chat_model_id'), isNull);
    final ai = AiProviderProvider(PrefsStore());
    await ai.init();
    expect(ai.providers.every((p) => p.apiKey.isEmpty), isTrue,
        reason: '清理后重新初始化不得带出上一个账号的 Key');
    // 档案：token 清空，账号标识保留（同服务器双账号各自一条档案）
    final profiles = await PrefsStore().loadServerProfiles();
    expect(profiles.length, 1);
    expect(profiles.first.token, isEmpty);
    expect(profiles.first.username, 'alice');
  });

  test('同服务器双账号档案并存且互不串（档案键带账号后缀）', () async {
    final alice = ServerProfile(
      label: '家里 NAS',
      url: 'https://nas.example.com',
      username: 'alice',
      token: 'tk-alice',
      lastUsed: DateTime(2026, 12, 20),
    );
    final bob = ServerProfile(
      label: '家里 NAS（小号）',
      url: 'https://nas.example.com/',
      username: 'bob',
      token: 'tk-bob',
      lastUsed: DateTime(2026, 12, 21),
    );
    // 键带账号后缀：同地址不同账号不再互相覆盖（尾部斜杠也不影响判等）
    expect(alice.key == bob.key, isFalse);

    SharedPreferences.setMockInitialValues(<String, Object>{
      'serverUrl': 'https://nas.example.com',
      'token': 'tk-alice',
      'username': 'alice',
      'serverProfiles': jsonEncode([alice.toJson(), bob.toJson()]),
    });
    final api = ApiClient.instance;
    final provider = ServerSettingsProvider(api, PrefsStore());
    await provider.init();

    expect(provider.profiles.length, 2, reason: '双账号档案必须并存');
    expect(provider.currentProfile?.username, 'alice');

    await provider.switchTo(bob);
    expect(api.token, 'tk-bob');
    expect(provider.username, 'bob');
    expect(provider.currentProfile?.username, 'bob');

    // 切走后 alice 档案仍在，且她的 token 未被 bob 的覆盖
    final profiles = await PrefsStore().loadServerProfiles();
    final aliceBack =
        profiles.firstWhere((p) => p.username == 'alice', orElse: () => alice);
    expect(aliceBack.token, 'tk-alice');
  });

  test('登出发 onLoggedOut 信号，且 isConfigured=false（根落到登录页分支）', () async {
    SharedPreferences.setMockInitialValues(fullSeed());
    final provider = ServerSettingsProvider(ApiClient.instance, PrefsStore());
    await provider.init();

    var fired = 0;
    provider.onLoggedOut.addListener(() => fired++);
    await provider.logout();

    expect(fired, 1, reason: '登出必须通知根状态机回登录页');
    expect(provider.isConfigured, isFalse);
    expect(provider.username, isEmpty);
  });
}
