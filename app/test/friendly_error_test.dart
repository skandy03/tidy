import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/widgets/error_state_view.dart';

/// v1.13.0 D：异常口径统一（P2-1）。
///
/// [friendlyErrorDetail] 是「列表/页面加载」语境的四分支归类；
/// [friendlyActionDetail] 是「动作类失败」语境（上传/删除/裁剪/标记…），
/// 仅英文技术串的兜底文案不同。两者都必须把英文技术串转成固定中文文案，
/// 并且绝不能把原始异常直接怼给用户。
void main() {
  group('friendlyErrorDetail 四分支（加载语境）', () {
    test('网络类异常 → 固定网络文案', () {
      expect(
        friendlyErrorDetail('SocketException: Connection failed (OS Error: Connection refused), address = 10.0.0.5'),
        '网络连接失败，请检查网络后重试',
      );
      expect(
        friendlyErrorDetail('HandshakeException: Handshake failed'),
        '网络连接失败，请检查网络后重试',
      );
      expect(
        friendlyErrorDetail('Failed host lookup: "nas.local"'),
        '网络连接失败，请检查网络后重试',
      );
    });

    test('超时类异常 → 固定超时文案', () {
      expect(
        friendlyErrorDetail('TimeoutException after 0:00:20.000000: Future not completed'),
        '连接超时，请稍后重试',
      );
      expect(friendlyErrorDetail('timed out while reading socket'), '连接超时，请稍后重试');
    });

    test('含中文的服务端消息（ApiException.toString 即 message）原样保留', () {
      expect(friendlyErrorDetail('服务器拒绝：库存不足'), '服务器拒绝：库存不足');
      expect(
        friendlyErrorDetail('需要蓝牙权限才能搜索热敏打印机，请在系统设置中开启'),
        '需要蓝牙权限才能搜索热敏打印机，请在系统设置中开启',
      );
    });

    test('纯英文技术串 → 加载兜底文案（不泄露技术细节）', () {
      expect(friendlyErrorDetail('FormatException: Invalid number'), '加载失败，请下拉重试');
      expect(friendlyErrorDetail('Bad state: 未找到可写 BLE 特征'), 'Bad state: 未找到可写 BLE 特征');
    });
  });

  group('friendlyActionDetail 四分支（动作语境）', () {
    test('纯英文技术串 → 中性动作兜底（不出现「加载/下拉重试」）', () {
      expect(friendlyActionDetail('FormatException: Invalid number'), '操作失败，请稍后重试');
      expect(
        friendlyActionDetail('PlatformException(FileSelectorException, null, null, null)'),
        '操作失败，请稍后重试',
      );
      expect(friendlyActionDetail('TypeError: Null is not a subtype of int'), '操作失败，请稍后重试');
    });

    test('网络/超时分支与加载语境一致', () {
      expect(friendlyActionDetail('SocketException: Connection refused'), '网络连接失败，请检查网络后重试');
      expect(friendlyActionDetail('TimeoutException after 0:00:20.000000'), '连接超时，请稍后重试');
    });

    test('中文服务端消息原样保留', () {
      expect(friendlyActionDetail('参数校验失败：维护标签超过 20 字'), '参数校验失败：维护标签超过 20 字');
    });
  });

  group('v1.14.3 第 8 组：TLS 握手异常按子类型分流', () {
    test('WRONG_VERSION_NUMBER → 端口未启用 HTTPS', () {
      const raw = 'HandshakeException: Connection terminated during handshake: '
          'WRONG_VERSION_NUMBER(tls_record.cc:127)';
      const expected = '该端口未启用 HTTPS 或对端协议不匹配，请检查反向代理与端口配置';
      expect(friendlyErrorDetail(raw), expected);
      expect(friendlyActionDetail(raw), expected);
    });

    test('CERTIFICATE_VERIFY_FAILED → 证书校验失败', () {
      const raw = 'HandshakeException: Handshake error in client: '
          'CERTIFICATE_VERIFY_FAILED';
      const expected = 'HTTPS 证书校验失败，请确认地址与证书是否匹配';
      expect(friendlyErrorDetail(raw), expected);
      expect(friendlyActionDetail(raw), expected);
    });

    test('泛 Handshake failed 仍落原通用网络文案', () {
      expect(
        friendlyErrorDetail('HandshakeException: Handshake failed'),
        '网络连接失败，请检查网络后重试',
      );
    });
  });

  group('v1.13.13 第 4 项：401 兜底文案', () {
    test('服务端无 detail 的 401 → 登录已失效，请重新登录', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        req.response.statusCode = 401;
        await req.response.close();
      });
      HttpOverrides.global = null;
      SharedPreferences.setMockInitialValues({});
      final api = ApiClient.instance;
      await api.setServerUrl('http://127.0.0.1:${server.port}');
      await api.setToken('t');
      try {
        await expectLater(
          api.get('/api/items'),
          throwsA(isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.message, 'message', '登录已失效，请重新登录')),
        );
      } finally {
        await server.close(force: true);
      }
    });
  });
}
