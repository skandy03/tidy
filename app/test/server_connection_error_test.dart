// v1.14.3 第 8 组：连接页改地址清旧红字 + 握手分类 + 公网明文白名单零变更。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/utils/network_policy.dart';

Directory _appRoot() {
  var root = Directory.current;
  while (!File('${root.path}${Platform.pathSeparator}lib'
      '${Platform.pathSeparator}utils${Platform.pathSeparator}network_policy.dart')
      .existsSync()) {
    final parent = root.parent;
    if (parent.path == root.path) fail('未找到 app/lib');
    root = parent;
  }
  return Directory('${root.path}${Platform.pathSeparator}lib');
}

void main() {
  test('公网明文闸与 Tailscale 白名单口径不变', () {
    expect(isRequestSchemeAllowed(Uri.parse('http://[2408:823d::1]:8630')), isFalse);
    expect(isRequestSchemeAllowed(Uri.parse('https://[2408:823d::1]:8630')), isTrue);
    expect(isRequestSchemeAllowed(Uri.parse('http://100.64.0.1:8630')), isTrue);
    expect(isRequestSchemeAllowed(Uri.parse('http://192.168.1.10:8630')), isTrue);
    expect(cleartextBlockedMessage, contains('公网地址必须使用 HTTPS'));
  });

  test('classifyHandshakeError 仅对具体握手子类型返回文案', () {
    expect(classifyHandshakeError('SocketException: Connection refused'), isNull);
    expect(classifyHandshakeError('HandshakeException: Handshake failed'), isNull);
    expect(
      classifyHandshakeError('HandshakeException: WRONG_VERSION_NUMBER(tls_record.cc:127)'),
      '该端口未启用 HTTPS 或对端协议不匹配，请检查反向代理与端口配置',
    );
    expect(
      classifyHandshakeError('HandshakeException: CERTIFICATE_VERIFY_FAILED'),
      'HTTPS 证书校验失败，请确认地址与证书是否匹配',
    );
    expect(
      classifyHandshakeError('CertificateException: Expired certificate'),
      'HTTPS 证书校验失败，请确认地址与证书是否匹配',
    );
  });

  test('改地址同时清 _testResult 与 _error，健康检查复用分类函数', () {
    final src = File(
      '${_appRoot().path}${Platform.pathSeparator}pages'
      '${Platform.pathSeparator}profile${Platform.pathSeparator}server_settings_page.dart',
    ).readAsStringSync();
    final idx = src.indexOf('onChanged: (_) {');
    expect(idx, greaterThan(0));
    final block = src.substring(idx, idx + 320);
    expect(block, contains('_testResult = null'));
    expect(block, contains('_error = null'));

    final api = File(
      '${_appRoot().path}${Platform.pathSeparator}api${Platform.pathSeparator}api_client.dart',
    ).readAsStringSync();
    expect(api, contains('classifyHandshakeError(e.toString())'));
  });
}
