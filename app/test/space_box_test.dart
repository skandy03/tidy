import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/api/spaces_api.dart';
import 'package:tidy/models/models.dart';

Map<String, dynamic> _spaceJson({bool? isBox, String? boxNo}) => {
      'id': 's1',
      'house_id': 'h1',
      'name': '搬家箱',
      'type': 'container',
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-01-01T00:00:00Z',
      if (isBox != null) 'is_box': isBox,
      if (boxNo != null) 'box_no': boxNo,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  test('Space.fromJson 解析 is_box / box_no，默认 false/null', () {
    final s = Space.fromJson(_spaceJson(isBox: true, boxNo: 'bx-7k2m'));
    expect(s.isBox, isTrue);
    expect(s.boxNo, 'bx-7k2m');
    expect(s.toJson()['is_box'], isTrue);
    expect(s.toJson()['box_no'], 'bx-7k2m');

    final plain = Space.fromJson(_spaceJson());
    expect(plain.isBox, isFalse);
    expect(plain.boxNo, isNull);
    expect(plain.toJson()['is_box'], isFalse);
    expect(plain.toJson()['box_no'], isNull);

    final untouched = s.copyWith(name: '新名字');
    expect(untouched.isBox, isTrue);
    expect(untouched.boxNo, 'bx-7k2m');
    final unmarked = s.copyWith(isBox: false);
    expect(unmarked.isBox, isFalse);
    expect(unmarked.boxNo, 'bx-7k2m'); // 取消标记保留箱号
  });

  test('buildSpaceUpdateBody：未传箱键则不含，传了才含', () {
    final base = buildSpaceUpdateBody(houseId: 'h1', name: '空间');
    expect(base.containsKey('is_box'), isFalse);
    expect(base.containsKey('box_no'), isFalse);

    final withBox = buildSpaceUpdateBody(
      houseId: 'h1', name: '空间', isBox: true, boxNo: 'BX-AB12',
    );
    expect(withBox['is_box'], isTrue);
    expect(withBox['box_no'], 'BX-AB12');

    final unmark = buildSpaceUpdateBody(
      houseId: 'h1', name: '空间', isBox: false, boxNo: 'BX-AB12',
    );
    expect(unmark['is_box'], isFalse);
    expect(unmark['box_no'], 'BX-AB12'); // 取消标记保留箱号
  });

  test('SpacesApi.genBoxNo 与 update 走真实请求并解析返回', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    Map<String, dynamic>? lastPutBody;
    server.listen((req) async {
      final content = await utf8.decodeStream(req);
      if (req.method == 'POST' && req.uri.path == '/api/spaces/s1/box-no') {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'box_no': 'BX-7K2M'}));
      } else if (req.method == 'PUT' && req.uri.path == '/api/spaces/s1') {
        lastPutBody = jsonDecode(content) as Map<String, dynamic>;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(_spaceJson(isBox: true, boxNo: 'BX-7K2M')));
      } else {
        req.response.statusCode = 404;
      }
      await req.response.close();
    });
    HttpOverrides.global = null;
    final api = ApiClient.instance;
    await api.setServerUrl('http://127.0.0.1:${server.port}');
    await api.setToken('test-token');
    final spacesApi = SpacesApi(api);
    try {
      final code = await spacesApi.genBoxNo('s1');
      expect(code, 'BX-7K2M');

      final updated = await spacesApi.update(
        's1', houseId: 'h1', name: '搬家箱', isBox: true, boxNo: 'BX-7K2M',
      );
      expect(updated.isBox, isTrue);
      expect(updated.boxNo, 'BX-7K2M');
      expect(lastPutBody!['is_box'], isTrue);
      expect(lastPutBody!['box_no'], 'BX-7K2M');

      // 不带箱键的 PUT：请求体不含 is_box / box_no
      await spacesApi.update('s1', houseId: 'h1', name: '搬家箱');
      expect(lastPutBody!.containsKey('is_box'), isFalse);
      expect(lastPutBody!.containsKey('box_no'), isFalse);
    } finally {
      await server.close(force: true);
    }
  });
}
