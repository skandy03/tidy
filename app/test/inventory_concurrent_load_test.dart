// v1.13.15 G16：loadSessions 与 loadMyAssignments 并发（Future.wait）时各自独立代次，
// 会话列表结果不再被后完成的另一条加载链作废。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/providers/inventory_provider.dart';

void main() {
  test('Future.wait 并发加载：会话列表与我的分派都保留，互不作废', () async {
    final sessionsGate = Completer<void>();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    const house = 'h1';
    server.listen((req) async {
      final path = req.uri.path;
      req.response.headers.contentType = ContentType.json;
      if (path == '/api/houses/$house/inventory/sessions') {
        await sessionsGate.future;
        req.response.write(jsonEncode([
          {
            'id': 'sess_1',
            'house_id': house,
            'space_id': 'sp_1',
            'title': '厨房盘点',
            'status': 'active',
            'created_by': 'u1',
            'created_at': '2026-01-01T00:00:00Z',
          }
        ]));
      } else if (path == '/api/houses/$house/inventory/assignments/mine') {
        req.response.write(jsonEncode([
          {
            'id': 'asg_1',
            'session_id': 'sess_1',
            'house_id': house,
            'assignee_user_id': 'u1',
            'space_id': 'sp_1',
            'expected_item_ids': [],
            'total_count': 2,
            'found_count': 1,
            'missing_count': 0,
            'skipped_count': 0,
            'status': 'in_progress',
          }
        ]));
      } else {
        req.response.write('[]');
      }
      await req.response.close();
    });

    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    final api = ApiClient.instance;
    await api.setServerUrl('http://127.0.0.1:${server.port}');
    await api.setToken('test-token');

    final inv = InventoryProvider(api);
    try {
      final fSessions = inv.loadSessions(house);
      final fAssignments = inv.loadMyAssignments(house);
      // 分派先回来，再放行会话列表（旧实现下会话结果会被分派的代次作废）
      await fAssignments;
      expect(inv.myAssignments.length, 1);
      sessionsGate.complete();
      await fSessions;
      expect(inv.sessions.length, 1);
      expect(inv.sessions.first.title, '厨房盘点');
      expect(inv.myAssignments.length, 1);
      expect(inv.error, isNull);
    } finally {
      if (!sessionsGate.isCompleted) sessionsGate.complete();
      await server.close(force: true);
    }
  });
}
