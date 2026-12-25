import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/api/loans_api.dart';

void main() {
  test('LoansApi.list 与 extend 均带本地时区偏移', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final seen = <Uri>[];
    final bodies = <String>[];
    server.listen((req) async {
      seen.add(req.uri);
      final sb = BytesBuilder();
      await for (final chunk in req) {
        sb.add(chunk);
      }
      bodies.add(utf8.decode(sb.takeBytes()));
      req.response.headers.contentType = ContentType.json;
      req.response.write(req.uri.path.endsWith('/extend')
          ? jsonEncode({
              'id': 'l1', 'house_id': 'h1', 'item_id': 'i1',
              'borrower_name_snapshot': '张三', 'quantity': 1,
              'returned_quantity': 0, 'loaned_at': '2026-12-25T10:00:00Z',
              'due_date': '2026-12-30', 'loaned_by': 'admin', 'status': 'active',
            })
          : jsonEncode([]));
      await req.response.close();
    });
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    final api = ApiClient.instance;
    await api.setServerUrl('http://127.0.0.1:${server.port}');
    await api.setToken('test-token');
    final loans = LoansApi(api);
    final expected = DateTime.now().timeZoneOffset.inMinutes.toString();
    try {
      await loans.list('h1', overdue: true);
      await loans.extend('h1', 'l1', dueDate: '2026-12-30', note: '延期');
      expect(seen.length, 2);
      expect(seen[0].queryParameters['tz_offset_minutes'], expected);
      expect(seen[0].queryParameters['overdue'], 'true');
      final body = jsonDecode(bodies[1]) as Map<String, dynamic>;
      expect(body['tz_offset_minutes'], DateTime.now().timeZoneOffset.inMinutes);
      expect(body['due_date'], '2026-12-30');
      expect(body['note'], '延期');
    } finally {
      await server.close(force: true);
    }
  });
}
