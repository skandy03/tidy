// v1.15.0 A4（G13）：通知点按关联物品已不存在时的明确反馈 + 失效通知可一键清理。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/pages/notification/notification_page.dart';
import 'package:tidy/providers/item_provider.dart';
import 'package:tidy/providers/loan_provider.dart';
import 'package:tidy/providers/notification_provider.dart';
import 'package:tidy/providers/server_settings_provider.dart';
import 'package:tidy/services/prefs_store.dart';

/// 真实网络 I/O 与 fake-async 交替推进。
Future<void> _settle(WidgetTester tester, {int rounds = 12}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 40));
    });
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // 本地假服务器走真实网络：关闭测试绑定的 400 拦截
  HttpOverrides.global = null;

  Future<HttpServer> fakeServer(List<Map<String, dynamic>> store) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final path = req.uri.path;
      req.response.headers.contentType = ContentType.json;
      if (req.method == 'GET' && path == '/api/notifications') {
        req.response.write(jsonEncode(store));
      } else if (req.method == 'PUT' && path.endsWith('/read')) {
        final id = path.split('/')[3];
        for (final n in store) {
          if (n['id'] == id) n['is_read'] = true;
        }
        final hit = store.firstWhere((n) => n['id'] == id);
        req.response.write(jsonEncode(hit));
      } else if (req.method == 'DELETE' &&
          path.startsWith('/api/notifications/')) {
        final id = path.split('/').last;
        store.removeWhere((n) => n['id'] == id);
        req.response.write('{}');
      } else {
        req.response.write('[]');
      }
      await req.response.close();
    });
    return server;
  }

  testWidgets('点失效通知：SnackBar 明确反馈，且可一键删除该通知', (tester) async {
    final store = <Map<String, dynamic>>[
      {
        'id': 'n1',
        'title': '过期提醒：牛奶',
        'body': '已过期 3 天',
        'type': 'expire',
        'item_id': 'gone',
        'is_read': false,
        'created_at': '2026-01-01T00:00:00Z',
      }
    ];
    final server = (await tester.runAsync(() => fakeServer(store)))!;
    addTearDown(() async {
      // 让 HttpClient 空闲连接定时器在 fake 时钟里跑掉（否则 postTest 报 pending timer）
      await tester.pump(const Duration(seconds: 20));
      await tester.runAsync(() async => server.close(force: true));
    });

    late NotificationProvider notifications;
    late ItemProvider items;
    late LoanProvider loans;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'serverUrl': 'http://127.0.0.1:${server.port}',
        'token': 'tk',
        'username': 'alice',
      });
      final api = ApiClient.instance;
      final settings = ServerSettingsProvider(api, PrefsStore());
      await settings.init();
      notifications = NotificationProvider(api);
      await notifications.loadNotifications();
      // 没有任何物品 → 通知里的 item_id 必然查不到（模拟物品已被删）
      items = ItemProvider(api);
      loans = LoanProvider(api);
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<NotificationProvider>.value(
              value: notifications),
          ChangeNotifierProvider<ItemProvider>.value(value: items),
          ChangeNotifierProvider<LoanProvider>.value(value: loans),
        ],
        child: const MaterialApp(home: NotificationPage()),
      ),
    );
    await tester.pump();
    expect(find.text('过期提醒：牛奶'), findsOneWidget);

    await tester.tap(find.text('过期提醒：牛奶'));
    await _settle(tester);

    // ① 明确反馈，不再静默
    expect(find.text('关联物品已不存在'), findsOneWidget);
    // ② 失效通知可一键清理
    expect(find.text('删除该通知'), findsOneWidget);

    await tester.tap(find.text('删除该通知'));
    await _settle(tester);

    expect(notifications.notifications, isEmpty);
    expect(find.text('暂无消息通知'), findsOneWidget);
  });
}
