// v1.13.11 第 13 项（F2 资损）：远程图片下载守卫。
//
// 覆盖「扫码/图书候选 image_url 直接下载即上传」收紧后的三件事：
// 仅 https 公网、≤5MB、JPEG/PNG/WebP 魔数。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tidy/utils/remote_image_guard.dart';

Uint8List _jpeg() => Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]);
Uint8List _png() => Uint8List.fromList(
    [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2]);
Uint8List _webp() => Uint8List.fromList(
    [0x52, 0x49, 0x46, 0x46, 9, 0, 0, 0, 0x57, 0x45, 0x42, 0x50, 1]);
Uint8List _html() => Uint8List.fromList('<html>nope</html>'.codeUnits);

void main() {
  group('1. 仅接受 https 公网地址', () {
    test('https 公网放行', () {
      expect(isAllowedRemoteImageUrl('https://img.alicdn.com/a.jpg'), isTrue);
      expect(isAllowedRemoteImageUrl('https://8.8.8.8/a.png'), isTrue);
      expect(isAllowedRemoteImageUrl('https://book.doubanio.com/x.webp'), isTrue);
    });

    test('http / 内网 / 回环 / 链路本地 / 局域网域名一律拒绝', () {
      final bad = <String>[
        'http://img.alicdn.com/a.jpg', // 明文 http
        'http://192.168.1.10:8001/cover.jpg', // 内网 NAS
        'https://192.168.1.10/cover.jpg',
        'https://10.0.0.5/a.jpg',
        'https://172.20.3.4/a.jpg',
        'https://127.0.0.1/a.jpg',
        'https://localhost/a.jpg',
        'https://nas.local/a.jpg',
        'https://[::1]/a.jpg',
        'https://169.254.1.1/a.jpg',
        'https://100.64.1.1/a.jpg',
        '/relative/path.jpg',
        '',
      ];
      for (final url in bad) {
        expect(isAllowedRemoteImageUrl(url), isFalse, reason: url);
      }
    });
  });

  group('G8 绕过收口', () {
    test('FQDN 尾点与 userInfo 一律拒绝', () {
      for (final url in <String>[
        'https://localhost./a.jpg',
        'https://nas.local./a.jpg',
        'https://img.aliyun.internal./a.jpg',
        'https://user@img.alicdn.com/a.jpg',
        'https://user:pass@img.alicdn.com/a.jpg',
      ]) {
        expect(isAllowedRemoteImageUrl(url), isFalse, reason: url);
      }
    });

    test('302 跳内网被拒（只发过首跳一次请求）', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        return http.Response('', 302, headers: {
          'location': 'http://192.168.1.10/cover.jpg',
        });
      });
      await expectLater(
        fetchRemoteImage('https://img.example.com/a.jpg', client: client),
        throwsA(isA<RemoteImageRejected>()),
      );
      expect(calls, 1, reason: '不得跟随到内网地址');
    });

    test('302 跳公网 https 且 200 图片：手动跟随成功', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        if (req.url.path == '/a.jpg') {
          return http.Response('', 302, headers: {
            'location': 'https://cdn.example.com/real.jpg',
          });
        }
        return http.Response.bytes(_jpeg(), 200);
      });
      final img = await fetchRemoteImage(
          'https://img.example.com/a.jpg', client: client);
      expect(img.ext, 'jpg');
      expect(calls, 2);
    });

    test('重定向超过 5 跳被拒', () async {
      final client = MockClient((req) async => http.Response('', 302, headers: {
            'location': 'https://img.example.com/loop.jpg',
          }));
      await expectLater(
        fetchRemoteImage('https://img.example.com/a.jpg', client: client),
        throwsA(predicate((e) =>
            e is RemoteImageRejected && e.reason.contains('重定向次数过多'))),
      );
    });

    test('源码守卫：禁止自动跟随重定向', () {
      expect(
        File('lib/utils/remote_image_guard.dart').readAsStringSync(),
        contains('request.followRedirects = false;'),
      );
    });
  });

  group('2. 魔数校验', () {
    test('JPEG / PNG / WebP 识别', () {
      expect(sniffImageFormat(_jpeg()), 'jpg');
      expect(sniffImageFormat(_png()), 'png');
      expect(sniffImageFormat(_webp()), 'webp');
    });

    test('HTML / 截断 / 空字节不认', () {
      expect(sniffImageFormat(_html()), isNull);
      expect(sniffImageFormat(Uint8List.fromList([0xFF, 0xD8])), isNull);
      expect(sniffImageFormat(Uint8List(0)), isNull);
    });
  });

  group('3. 下载守卫', () {
    test('非法 URL 直接拒绝，且不发请求', () async {
      var called = false;
      final client = MockClient((req) async {
        called = true;
        return http.Response.bytes(_jpeg(), 200);
      });
      await expectLater(
        fetchRemoteImage('http://192.168.1.10/a.jpg', client: client),
        throwsA(isA<RemoteImageRejected>()),
      );
      expect(called, isFalse, reason: '内网地址不应发起请求');
    });

    test('Content-Length 超 5MB 直接拒绝', () async {
      final client = MockClient((req) async =>
          http.Response.bytes(Uint8List(maxRemoteImageBytes + 1), 200));
      await expectLater(
        fetchRemoteImage('https://img.example.com/big.jpg', client: client),
        throwsA(predicate((e) => e is RemoteImageRejected && e.reason.contains('5MB'))),
      );
    });

    test('未声明长度时按流式累计拦截（超 5MB）', () async {
      final chunk = Uint8List(1024 * 1024);
      chunk.setRange(0, 8, _png());
      final client = MockClient.streaming((req, bodyStream) async {
        return http.StreamedResponse(
          http.ByteStream(Stream.fromIterable(List.filled(6, chunk))),
          200,
        );
      });
      await expectLater(
        fetchRemoteImage('https://img.example.com/stream.png', client: client),
        throwsA(predicate((e) => e is RemoteImageRejected && e.reason.contains('5MB'))),
      );
    });

    test('非图片内容（HTML）拒绝', () async {
      final client = MockClient((req) async => http.Response.bytes(_html(), 200));
      await expectLater(
        fetchRemoteImage('https://img.example.com/x.jpg', client: client),
        throwsA(predicate((e) => e is RemoteImageRejected && e.reason.contains('JPEG'))),
      );
    });

    test('正常 PNG 返回字节与扩展名', () async {
      final client = MockClient((req) async => http.Response.bytes(_png(), 200));
      final image = await fetchRemoteImage('https://img.example.com/ok.png', client: client);
      expect(image.ext, 'png');
      expect(image.bytes.length, _png().length);
    });

    test('非 200 拒绝', () async {
      final client = MockClient((req) async => http.Response('nope', 404));
      await expectLater(
        fetchRemoteImage('https://img.example.com/404.jpg', client: client),
        throwsA(predicate((e) => e is RemoteImageRejected && e.reason.contains('404'))),
      );
    });
  });
}
