// v1.15.0 A5（R6，裁决 A）：min_client_version 版本比对纯函数 + health 解析。
//
// 口径：低于最低版本 → 弹「请升级 App」（可跳过、每次启动提示）；
// 旧服务端缺字段 / 非法串 → 宽容跳过；不做 426 硬拒。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/domain/version_gate.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // 本地假服务器走真实网络：关闭测试绑定的 400 拦截
  HttpOverrides.global = null;

  group('parseSemver', () {
    test('常见写法都能解析', () {
      expect(parseSemver('1.15.0'), [1, 15, 0]);
      expect(parseSemver('v1.15.0'), [1, 15, 0]);
      expect(parseSemver(' 1.15.0 '), [1, 15, 0]);
      expect(parseSemver('1.15'), [1, 15, 0]);
      expect(parseSemver('1.15.0+123'), [1, 15, 0]);
      expect(parseSemver('1.15.0-beta.1'), [1, 15, 0]);
    });

    test('非法串返回 null', () {
      expect(parseSemver(''), isNull);
      expect(parseSemver('abc'), isNull);
      expect(parseSemver('1.x.0'), isNull);
      expect(parseSemver('1..0'), isNull);
      expect(parseSemver('1.15.0.1'), isNull);
    });
  });

  group('isClientOutdated', () {
    test('1.14.3 < 1.15.0 → 提示升级', () {
      expect(
        isClientOutdated(clientVersion: '1.14.3', minClientVersion: '1.15.0'),
        isTrue,
      );
    });

    test('同版本 / 更高客户端 → 不提示', () {
      expect(
        isClientOutdated(clientVersion: '1.15.0', minClientVersion: '1.15.0'),
        isFalse,
      );
      expect(
        isClientOutdated(clientVersion: '1.16.0', minClientVersion: '1.15.0'),
        isFalse,
      );
    });

    test('缺字段 / 空串 / 非法串 → 宽容跳过', () {
      for (final min in <String?>[null, '', '   ', 'abc', '1.x.0']) {
        expect(
          isClientOutdated(clientVersion: '1.14.3', minClientVersion: min),
          isFalse,
          reason: 'min_client_version=$min 不应误报',
        );
      }
    });

    test('客户端版本串非法 → 跳过', () {
      expect(
        isClientOutdated(clientVersion: 'dev', minClientVersion: '1.15.0'),
        isFalse,
      );
    });
  });

  group('/api/health 解析 min_client_version', () {
    Future<HttpServer> serve(String body) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        req.response.headers.contentType = ContentType.json;
        req.response.write(body);
        await req.response.close();
      });
      return server;
    }

    test('带字段 → 解析出来', () async {
      final server = await serve(jsonEncode({
        'status': 'ok',
        'min_client_version': '1.15.0',
      }));
      try {
        final r = await ApiClient.instance
            .checkHealthAt('http://127.0.0.1:${server.port}');
        expect(r.ok, isTrue);
        expect(r.minClientVersion, '1.15.0');
      } finally {
        await server.close(force: true);
      }
    });

    test('旧服务端无该字段 → null（宽容跳过）', () async {
      final server = await serve(jsonEncode({'status': 'ok'}));
      try {
        final r = await ApiClient.instance
            .checkHealthAt('http://127.0.0.1:${server.port}');
        expect(r.ok, isTrue);
        expect(r.minClientVersion, isNull);
      } finally {
        await server.close(force: true);
      }
    });

    test('非 JSON 响应 → null 且连接仍判成功', () async {
      final server = await serve('OK');
      try {
        final r = await ApiClient.instance
            .checkHealthAt('http://127.0.0.1:${server.port}');
        expect(r.ok, isTrue);
        expect(r.minClientVersion, isNull);
      } finally {
        await server.close(force: true);
      }
    });
  });

  test('落点守卫：main.dart 启动比对 min_client_version，引导可跳过', () {
    final mainSrc = File('lib/main.dart').readAsStringSync();
    expect(mainSrc, contains('isClientOutdated('));
    expect(mainSrc, contains('minClientVersion: health.minClientVersion'));
    expect(mainSrc, contains("'请升级 App'"));
    expect(mainSrc, contains('暂不升级，继续使用'));
    expect(mainSrc, contains('_upgradeDismissed = true;'));
    final apiSrc = File('lib/api/api_client.dart').readAsStringSync();
    expect(apiSrc, contains("body['min_client_version']"));
  });
}
