// v1.13.13 第 5 项（F2/A8）：Android 平台面与邀请码剪贴板守卫。
//
// 静态断言（manifest 权限集合 / NSC 口径 / 外链统一入口 / 剪贴板定时器）
// + 纯函数单测（明文闸放行私网、拒绝公网 http；外链协议 + 明文双白名单）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/utils/external_link.dart';
import 'package:tidy/utils/network_policy.dart';

void main() {
  group('v1.13.13 第 5 项：Android 平台面静态断言', () {
    final manifest =
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    final nsc = File('android/app/src/main/res/xml/network_security_config.xml')
        .readAsStringSync();

    test('manifest 不再声明未使用的两条权限，核心权限保留', () {
      expect(manifest.contains('android.permission.FOREGROUND_SERVICE'), isFalse);
      expect(
        manifest.contains('android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS'),
        isFalse,
      );
      for (final p in [
        'INTERNET',
        'CAMERA',
        'POST_NOTIFICATIONS',
        'RECEIVE_BOOT_COMPLETED',
        'BLUETOOTH_SCAN',
        'BLUETOOTH_CONNECT',
      ]) {
        expect(manifest.contains('android.permission.$p'), isTrue, reason: p);
      }
      expect(
        manifest.contains('android:networkSecurityConfig="@xml/network_security_config"'),
        isTrue,
      );
    });

    test('NSC 保留全局明文放行（局域网动态 IP），不做全局 false 误配', () {
      expect(nsc.contains('<base-config cleartextTrafficPermitted="true"'), isTrue);
      expect(nsc.contains('cleartextTrafficPermitted="false"'), isFalse);
    });

    test('所有外链跳转统一走 external_link.dart 闸门，lib 内不再直接 canLaunchUrl/launchUrl', () {
      final offenders = <String>[];
      for (final e in Directory('lib').listSync(recursive: true)) {
        if (e is! File || !e.path.endsWith('.dart')) continue;
        final src = e.readAsStringSync();
        final isGate = e.path.replaceAll('\\', '/').endsWith('lib/utils/external_link.dart');
        if (isGate) continue;
        // 只抓「直接调用」url_launcher 的顶层函数；`_launchUrl(` 是各页的私有包装，不算
        final directCall =
            RegExp(r'(^|[^_A-Za-z])canLaunchUrl\(').hasMatch(src) ||
                RegExp(r'(^|[^_A-Za-z])launchUrl\(').hasMatch(src);
        if (directCall) {
          offenders.add(e.path);
        }
      }
      expect(offenders, isEmpty, reason: offenders.join(', '));
    });

    test('邀请码复制后有 60 秒剪贴板清除定时器与尽快粘贴提示', () {
      final src =
          File('lib/pages/profile/house_members_page.dart').readAsStringSync();
      expect(src.contains('Duration(seconds: 60)'), isTrue);
      expect(src.contains('_inviteClipboardTimer = Timer('), isTrue);
      expect(src.contains("ClipboardData(text: '')"), isTrue);
      expect(src.contains('复制后请尽快粘贴'), isTrue);
      expect(src.contains('didChangeAppLifecycleState'), isTrue);
    });
  });

  group('v1.13.13 第 5 项：明文闸纯函数', () {
    test('放行私网 / 回环 / CGNAT / ULA / 链路本地 / localhost 的 http', () {
      for (final url in [
        'http://10.0.0.5:8630',
        'http://172.16.0.1:8630',
        'http://172.31.255.254:8630',
        'http://192.168.1.10:8630',
        'http://127.0.0.1:8630',
        'http://169.254.1.2:8630',
        'http://100.64.0.1:8630',
        'http://100.127.255.1:8630',
        'http://localhost:8630',
        'http://nas.local:8630',
        'http://[::1]:8630',
        'http://[fd00::1]:8630',
        'http://[fe80::1]:8630',
      ]) {
        expect(isCleartextAllowed(Uri.parse(url)), isTrue, reason: url);
        expect(isRequestSchemeAllowed(Uri.parse(url)), isTrue, reason: url);
      }
    });

    test('拒绝公网 http，https 恒放行', () {
      for (final url in [
        'http://8.8.8.8:8630',
        'http://1.2.3.4:8630',
        'http://tidy.example.com:8630',
        'http://172.32.0.1:8630',
        'http://192.169.1.1:8630',
      ]) {
        expect(isCleartextAllowed(Uri.parse(url)), isFalse, reason: url);
        expect(isRequestSchemeAllowed(Uri.parse(url)), isFalse, reason: url);
      }
      expect(
        isRequestSchemeAllowed(Uri.parse('https://tidy.example.com')),
        isTrue,
      );
      expect(
        isCleartextAllowed(Uri.parse('https://tidy.example.com')),
        isFalse,
      );
    });

    test('remote_image_guard 仍对外导出 isPrivateAddress（兼容既有调用方）', () {
      final src = File('lib/utils/remote_image_guard.dart').readAsStringSync();
      expect(
        src.contains("export 'network_policy.dart' show isPrivateAddress"),
        isTrue,
      );
      expect(isPrivateAddress(InternetAddress('192.168.1.10')), isTrue);
      expect(isPrivateAddress(InternetAddress('8.8.8.8')), isFalse);
    });
  });

  group('v1.13.13 第 5 项：外链双白名单', () {
    test('仅放行 http / https / mailto', () {
      expect(externalLinkRejectReason('https://github.com/skandy03/tidy'), isNull);
      expect(externalLinkRejectReason('http://192.168.1.10:8630/x'), isNull);
      expect(externalLinkRejectReason('mailto:a@b.com'), isNull);
      expect(externalLinkRejectReason('tel:10086'), '不支持的链接');
      expect(externalLinkRejectReason('sms:10086'), '不支持的链接');
      expect(
        externalLinkRejectReason('intent://scan/#Intent;scheme=zxing;end'),
        '不支持的链接',
      );
      expect(externalLinkRejectReason('javascript:alert(1)'), '不支持的链接');
      expect(externalLinkRejectReason('tidy://join?c=ABC123'), '不支持的链接');
    });

    test('http 复用同一明文闸：公网 http 拒绝，私网 http 放行', () {
      expect(
        externalLinkRejectReason('http://tidy.example.com/a'),
        cleartextBlockedMessage,
      );
      expect(
        externalLinkRejectReason('http://8.8.8.8/a'),
        cleartextBlockedMessage,
      );
      expect(externalLinkRejectReason('http://192.168.1.10/a'), isNull);
    });

    test('assumeHttps：裸域名按 https 补全', () {
      expect(
        externalLinkRejectReason('github.com/skandy03/tidy', assumeHttps: true),
        isNull,
      );
      expect(
        externalLinkRejectReason('github.com/skandy03/tidy'),
        '不支持的链接',
      );
    });
  });
}
