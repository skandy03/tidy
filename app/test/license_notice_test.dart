// v1.13.14 第 12 项（P2，§4-B 零迁移切片）：工程合规快赢。
//
// 静态断言，钉住四件事：
// 1) 随包分发的 Noto Sans SC 属 SIL OFL-1.1，许可证全文必须在第三方声明里（分发合规）；
// 2) pub 主依赖清单补齐（此前缺 8 个），且不再有过期的 file_picker 行；
// 3) Gradle 发行包带官方 SHA-256，pubspec 的 SDK 声明与 lock 对齐；
// 4) 应用内有「开源许可」入口（showLicensePage）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  String readRel(String rel) {
    final f = File(rel);
    if (!f.existsSync()) {
      fail('文件不存在：$rel');
    }
    return f.readAsStringSync();
  }

  test('OFL-1.1 全文存在（Noto Sans SC 随包分发合规）', () {
    final src = readRel('../THIRD_PARTY_NOTICES.md');
    expect(src, contains('SIL OPEN FONT LICENSE Version 1.1 - 26 February 2007'));
    expect(src, contains('PREAMBLE'));
    expect(src, contains('PERMISSION & CONDITIONS'));
    expect(src, contains('TERMINATION'));
    expect(src, contains('DISCLAIMER'));
    expect(src, contains('NotoSansSC-Regular.ttf'));
    // 上游致谢保留（不因改名/合规调整而丢）
    expect(src, contains('wxnan/NestBack'));
    expect(src, contains('AGPL-3.0'));
  });

  test('pub 主依赖清单补齐 8 个缺失项，无过期 file_picker 行', () {
    final src = readRel('../THIRD_PARTY_NOTICES.md');
    for (final pkg in const [
      'image_cropper',
      'qr_flutter',
      'xml',
      'file_selector',
      'printing',
      'pdf',
      'app_links',
      'flutter_blue_plus',
    ]) {
      expect(src, contains('| $pkg |'), reason: '声明清单缺 $pkg');
    }
    expect(src, isNot(contains('| file_picker |')));
    // AndroidX / ML Kit 条款
    expect(src, contains('AndroidX'));
    expect(src, contains('ML Kit'));
  });

  test('Gradle 发行包校验和 + SDK 声明与 lock 对齐', () {
    final props = readRel(
        'android/gradle/wrapper/gradle-wrapper.properties');
    final m = RegExp(r'^distributionSha256Sum=([0-9a-f]{64})$', multiLine: true)
        .firstMatch(props);
    expect(m, isNotNull, reason: '缺 distributionSha256Sum 或格式不对');
    expect(props, contains('gradle-9.3.1-all.zip'));

    final pubspec = readRel('pubspec.yaml');
    expect(pubspec, contains("sdk: '>=3.14.0 <4.0.0'"));
    expect(pubspec, contains("flutter: '>=3.47.0'"));

    final lock = readRel('pubspec.lock');
    expect(lock, contains('dart: ">=3.14.0 <4.0.0"'));
    expect(lock, contains('flutter: ">=3.47.0"'));
  });

  test('应用内「开源许可」入口（showLicensePage）', () {
    final src = readRel('lib/pages/profile/about_app_page.dart');
    expect(src, contains("title: const Text('开源许可')"));
    expect(src, contains('showLicensePage('));
    expect(src, contains("applicationLegalese: 'AGPL-3.0'"));
  });
}
