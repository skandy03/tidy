import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/providers/family_barcode_provider.dart';
import 'package:tidy/services/barcode_service.dart';

String _domesticOk(String name) => jsonEncode({
      'code': 0,
      'data': {'barcode': '6901234567892', 'found': true, 'name': name},
    });

String _domesticMiss() => jsonEncode({
      'code': 0,
      'data': {'barcode': '6901234567892', 'found': false},
    });

http.Response jsonResp(String body) => http.Response.bytes(
      utf8.encode(body), 200,
      headers: const {'Content-Type': 'application/json; charset=utf-8'});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  tearDown(() {
    BarcodeService.client = http.Client();
  });

  Future<BarcodeResult> invoke({
    required http.Client mock,
    required bool useLocal,
    required bool useServer,
    required bool serverAvailable,
    required Future<Map<String, dynamic>?> Function(String) proxyCall,
    String provider = 'apizero',
    String backupProvider = 'none',
    bool intlMasterEnabled = false,
  }) {
    BarcodeService.client = mock;
    return BarcodeService.queryBarcodeDual(
      barcode: '6901234567892',
      useLocal: useLocal,
      useServer: useServer,
      provider: provider,
      backupProvider: backupProvider,
      apiKey: '',
      backupApiKey: '',
      intlMasterEnabled: intlMasterEnabled,
      intlEnabled: false,
      upcEnabled: false,
      serverAvailable: serverAvailable,
      proxyCall: proxyCall,
    );
  }

  test('双勾：本机命中不调 proxy；本机未命中转 proxy 并映射字段', () async {
    var localCalls = 0;
    var proxyCalls = 0;
    final localMock = MockClient((req) async {
      localCalls++;
      return jsonResp(_domesticOk('本机商品'));
    });
    final r1 = await invoke(
      mock: localMock,
      useLocal: true,
      useServer: true,
      serverAvailable: true,
      proxyCall: (code) async {
        proxyCalls++;
        return null;
      },
    );
    expect(r1.found, isTrue);
    expect(r1.source, 'local:apizero');
    expect(proxyCalls, 0);

    final missMock = MockClient((req) async {
      localCalls++;
      return jsonResp(_domesticMiss());
    });
    final r2 = await invoke(
      mock: missMock,
      useLocal: true,
      useServer: true,
      serverAvailable: true,
      proxyCall: (code) async {
        proxyCalls++;
        return {
          'found': true,
          'source': 'off',
          'name': '服务端商品',
          'brand': 'B',
          'manufacturer': 'M',
          'spec': '500g',
          'price': 12.5,
          'category': '食品',
          'description': 'D',
          'image_url': 'https://img/a.jpg',
        };
      },
    );
    expect(r2.found, isTrue);
    expect(r2.source, 'server:off');
    expect(r2.name, '服务端商品');
    expect(r2.brand, 'B');
    expect(r2.manufacturer, 'M');
    expect(r2.spec, '500g');
    expect(r2.price, 12.5);
    expect(r2.category, '食品');
    expect(r2.description, 'D');
    expect(r2.imageUrl, 'https://img/a.jpg');
    expect(proxyCalls, 1);
    expect(localCalls, 2);
  });

  test('单勾：仅本机 / 仅服务器 / 服务器不可用', () async {
    var localCalls = 0;
    var proxyCalls = 0;
    final mock = MockClient((req) async {
      localCalls++;
      return jsonResp(_domesticOk('本机商品'));
    });
    final r1 = await invoke(
      mock: mock, useLocal: true, useServer: false, serverAvailable: true,
      proxyCall: (code) async {
        proxyCalls++;
        return {'found': true, 'source': 'off', 'name': 'X'};
      },
    );
    expect(r1.source, 'local:apizero');
    expect(proxyCalls, 0);

    final r2 = await invoke(
      mock: mock, useLocal: false, useServer: true, serverAvailable: true,
      proxyCall: (code) async {
        proxyCalls++;
        return {'found': true, 'source': 'upcitemdb', 'name': 'UPC'};
      },
    );
    expect(r2.source, 'server:upcitemdb');
    expect(localCalls, 1);  // 本机 http 调用次数不变

    final r3 = await invoke(
      mock: mock, useLocal: false, useServer: true, serverAvailable: false,
      proxyCall: (code) async {
        proxyCalls++;
        return null;
      },
    );
    expect(r3.found, isFalse);
    expect(r3.source, 'none');
    expect(proxyCalls, 1);
  });

  test('serverAvailable=false 双勾：本机落空后不调 proxy', () async {
    var proxyCalls = 0;
    final mock = MockClient((req) async => jsonResp(_domesticMiss()));
    final r = await invoke(
      mock: mock, useLocal: true, useServer: true, serverAvailable: false,
      proxyCall: (code) async {
        proxyCalls++;
        return {'found': true, 'source': 'off'};
      },
    );
    expect(r.found, isFalse);
    expect(r.source, 'none');
    expect(proxyCalls, 0);
  });

  test('badgeText / badgeLabel 服务端全表', () {
    expect(BarcodeSources.badgeText('server:off'), '服务端·OFF');
    expect(BarcodeSources.badgeText('server:upcitemdb'), '服务端·UPCitemdb');
    expect(BarcodeSources.badgeText('server:apizero'), '服务端·apizero');
    expect(BarcodeSources.badgeText('server:apizero-pro'), '服务端·apizero-pro');
    expect(BarcodeSources.badgeText('server:apibyte'), '服务端·apibyte');
    expect(BarcodeSources.badgeText('server:rollapi'), '服务端·rollapi');
    expect(BarcodeSources.badgeText('server:beauty'), '服务端·美妆');
    expect(BarcodeSources.badgeText('server:products'), '服务端·日用品');
    expect(BarcodeSources.badgeText('server:petfood'), '服务端·宠物');
    expect(BarcodeSources.badgeLabel('server:off'), 'off');
    expect(BarcodeSources.badgeLabel('none'), isNull);
  });

  test('FamilyBarcodeProvider.load 解析脱敏配置；404 视为未配置', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var return404 = false;
    server.listen((req) async {
      if (return404 || !req.uri.path.endsWith('/barcode-config')) {
        req.response.statusCode = 404;
        req.response.write('{}');
        await req.response.close();
        return;
      }
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({
        'house_id': 'h1',
        'is_owner': true,
        'primary': 'apizero',
        'backup': 'apibyte',
        'intl_enabled': true,
        'upc_enabled': false,
        'keys': {'apizero': '******', 'apibyte': ''},
        'has_key': {'apizero': true, 'apibyte': false},
        'configured': true,
        'updated_at': '2026-12-23T00:00:00Z',
      }));
      await req.response.close();
    });
    // TestWidgetsFlutterBinding 默认把所有真实 HTTP 请求打回 400；本机回环测试临时解除
    HttpOverrides.global = null;
    final api = ApiClient.instance;
    await api.setServerUrl('http://127.0.0.1:${server.port}');
    await api.setToken('test-token');
    final fp = FamilyBarcodeProvider(api);
    try {
      await fp.load('h1');
      expect(fp.configured, isTrue);
      expect(fp.isOwner, isTrue);
      expect(fp.backup, 'apibyte');
      expect(fp.hasKey['apizero'], isTrue);
      expect(fp.hasKey['apibyte'], isFalse);

      return404 = true;
      await fp.load('h1');
      expect(fp.configured, isFalse);
      expect(fp.hasKey, isEmpty);
    } finally {
      await server.close(force: true);
    }
  });
}
