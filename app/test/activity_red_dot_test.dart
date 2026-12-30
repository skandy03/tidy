// v1.15.0 A4（G15，裁决 C）：家庭动态红点时机。
//
// 旧行为：进页 _loadAll 就把 activity_last_seen_<houseId> 写成当前最大 log id，
// 「我的」页红点在用户还没读完动态时就灭了。
// 现行为：只有「滚到底」或显式点 AppBar「标已读」才写 last_seen。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/pages/profile/family_activity_page.dart';
import 'package:tidy/providers/house_provider.dart';
import 'package:tidy/providers/server_settings_provider.dart';
import 'package:tidy/services/prefs_store.dart';
import 'package:tidy/utils/prefs_namespace.dart';

const String _houseId = 'h1';
const String _seenKey = 'activity_last_seen_$_houseId';

/// 造 count 条动态：id 由 count 递减到 1（服务端倒序），target_name 各不相同
/// 以免被 _aggregate 的 5 分钟合并吃掉。
List<Map<String, dynamic>> _logs(int count) {
  final base = DateTime.utc(2026, 1, 1, 8, 0, 0);
  return List.generate(count, (i) {
    final id = count - i;
    return <String, dynamic>{
      'id': id,
      'user_id': 'u2',
      'action': 'item_add',
      'summary': '添加了 物品$id',
      'target_name': '物品$id',
      'created_at': base.add(Duration(minutes: i)).toIso8601String(),
    };
  });
}

Future<HttpServer> _fakeServer(List<Map<String, dynamic>> logs) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final path = req.uri.path;
    req.response.headers.contentType = ContentType.json;
    if (path == '/api/houses') {
      req.response.write(jsonEncode([
        {
          'id': _houseId,
          'name': '测试家',
          'is_default': true,
          'my_role': 'owner',
          'created_at': '2026-01-01T00:00:00Z',
          'updated_at': '2026-01-02T00:00:00Z',
        }
      ]));
    } else if (path == '/api/houses/$_houseId/members') {
      req.response.write(jsonEncode([
        {
          'user_id': 'u1',
          'username': 'alice',
          'role': 'owner',
          'display_name': 'Alice',
        }
      ]));
    } else if (path == '/api/houses/$_houseId/activity') {
      final limit =
          int.tryParse(req.uri.queryParameters['limit'] ?? '50') ?? 50;
      req.response.write(jsonEncode(logs.take(limit).toList()));
    } else if (path == '/api/categories') {
      req.response.write(jsonEncode([
        {
          'id': 'cat1',
          'name': '分类',
          'sort_order': 0,
          'created_at': '2026-01-01T00:00:00Z',
        }
      ]));
    } else {
      req.response.write('[]');
    }
    await req.response.close();
  });
  return server;
}

/// 真实网络 I/O 与 fake-async 交替推进：runAsync 让 socket 事件落地，
/// pump 把 fake 区的微任务排干（页面加载链有多段串行 await）。
Future<void> _settle(WidgetTester tester, {int rounds = 14}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 40));
    });
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _pumpPage(
  WidgetTester tester, {
  required List<Map<String, dynamic>> logs,
}) async {
  final server = (await tester.runAsync(() => _fakeServer(logs)))!;
  addTearDown(() async {
    // HttpClient 的空闲连接定时器（15s）挂在 fake 时钟上，推进时钟让它跑掉，
    // 否则 postTest 的 !timersPending 断言会失败。
    await tester.pump(const Duration(seconds: 20));
    await tester.runAsync(() async => server.close(force: true));
  });

  late ServerSettingsProvider settings;
  late HouseProvider house;
  await tester.runAsync(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'serverUrl': 'http://127.0.0.1:${server.port}',
      'token': 'tk',
      'username': 'alice',
    });
    final api = ApiClient.instance;
    settings = ServerSettingsProvider(api, PrefsStore());
    await settings.init();
    house = HouseProvider(api);
    await house.init();
  });
  expect(house.isOwner, isTrue);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ServerSettingsProvider>.value(value: settings),
        ChangeNotifierProvider<HouseProvider>.value(value: house),
      ],
      child: const MaterialApp(
        home: FamilyActivityPage(houseId: _houseId, houseName: '测试家'),
      ),
    ),
  );
  await _settle(tester);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // 本地假服务器走真实网络：关闭测试绑定的 400 拦截
  HttpOverrides.global = null;

  testWidgets('进页不再写 last_seen：还没读完红点不灭', (tester) async {
    await _pumpPage(tester, logs: _logs(3));
    final prefs = await NamespacedPrefs.getInstance();
    expect(prefs.getInt(_seenKey), isNull);
  });

  testWidgets('点「标已读」才写 last_seen（= 已加载最大 id）', (tester) async {
    await _pumpPage(tester, logs: _logs(3));
    await tester.tap(find.text('标已读'));
    await _settle(tester, rounds: 4);

    final prefs = await NamespacedPrefs.getInstance();
    expect(prefs.getInt(_seenKey), 3);
    expect(find.text('已标为已读'), findsOneWidget);
  });

  testWidgets('滚到底才写 last_seen（未滚动前不写）', (tester) async {
    await _pumpPage(tester, logs: _logs(30));
    final prefs = await NamespacedPrefs.getInstance();
    expect(prefs.getInt(_seenKey), isNull, reason: '未滚动到底前不该写 last_seen');

    // 30 条动态远超一屏：连续拖到底
    for (var i = 0; i < 8; i++) {
      await tester.drag(find.byType(ListView).last, const Offset(0, -800));
      await tester.pump();
    }
    await _settle(tester, rounds: 3);

    expect(prefs.getInt(_seenKey), 30);
  });

  test('源码守卫：last_seen 写入口只剩 _markActivitySeen（进页不再写）', () {
    final src = File('lib/pages/profile/family_activity_page.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    expect('activity_last_seen_'.allMatches(src).length, 1);
    expect(src.contains("await prefs.setInt('activity_last_seen_"), isTrue);
    expect(src.contains('Future<void> _markActivitySeen()'), isTrue);
    expect(src.contains("'标已读'"), isTrue);
  });
}
