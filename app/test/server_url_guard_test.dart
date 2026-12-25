import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/utils/server_url_guard.dart';

void main() {
  test('私网 IPv4 与回环不提示', () {
    for (final url in [
      'http://192.168.1.10:8630',
      'http://10.0.0.5:8630',
      'http://172.16.0.1:8630',
      'http://172.31.255.254:8630',
      'http://127.0.0.1:8630',
      'http://169.254.1.2:8630',
      'http://localhost:8630',
    ]) {
      expect(publicHttpWarning(url), isNull, reason: url);
      expect(isPublicHttpUrl(url), isFalse, reason: url);
    }
  });

  test('Tailscale CGNAT 段不提示', () {
    expect(publicHttpWarning('http://100.64.0.1:8630'), isNull);
    expect(publicHttpWarning('http://100.127.255.1:8630'), isNull);
  });

  test('IPv6 回环 / ULA / 链路本地不提示', () {
    for (final url in [
      'http://[::1]:8630',
      'http://[fd00::1]:8630',
      'http://[fc00::1]:8630',
      'http://[fe80::1]:8630',
    ]) {
      expect(publicHttpWarning(url), isNull, reason: url);
    }
  });

  test('公网 IP 与域名 http 提示', () {
    for (final url in [
      'http://8.8.8.8:8630',
      'http://1.2.3.4:8630',
      'http://tidy.example.com:8630',
    ]) {
      expect(publicHttpWarning(url), contains('公网 HTTP 会明文传输登录凭证'),
          reason: url);
      expect(isPublicHttpUrl(url), isTrue, reason: url);
    }
  });

  test('https 恒不提示', () {
    expect(publicHttpWarning('https://tidy.example.com:8630'), isNull);
    expect(publicHttpWarning('https://8.8.8.8:8630'), isNull);
  });
}
