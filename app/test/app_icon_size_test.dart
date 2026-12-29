// ignore_for_file: deprecated_member_use
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/theme/app_icon_size.dart';

void main() {
  group('AppIconSize（v1.13.2 批次 3）', () {
    test('尺寸阶梯与 §3.3 逐位一致（v1.14.3 扩至全档）', () {
      expect(AppIconSize.micro, 12);
      expect(AppIconSize.badge, 14);
      expect(AppIconSize.xs, 16);
      expect(AppIconSize.sm, 18);
      expect(AppIconSize.md, 20);
      expect(AppIconSize.lg, 24);
      expect(AppIconSize.action, 28);
      expect(AppIconSize.section, 32);
      expect(AppIconSize.feature, 36);
      expect(AppIconSize.notice, 40);
      expect(AppIconSize.empty, 48);
      expect(AppIconSize.placeholder, 56);
      expect(AppIconSize.display, 64);
      expect(AppIconSize.qr, 80);
    });

    test('全库 Icon(..., size:) 无裸数字残留（含阶梯外）', () {
      var root = Directory.current;
      while (!File('${root.path}${Platform.pathSeparator}lib${Platform.pathSeparator}theme${Platform.pathSeparator}app_icon_size.dart')
          .existsSync()) {
        final parent = root.parent;
        if (parent.path == root.path) {
          fail('未找到 app/lib/theme/app_icon_size.dart');
        }
        root = parent;
      }
      final iconRe = RegExp(r'\bIcon\([^;]*?\)', dotAll: true);
      // v1.14.3 R23② 反向收紧：任意 size: 数字字面量一律判违规
      final sizeRe = RegExp(r'(?<![\w.])size:\s*\d');
      final violations = <String>[];
      for (final file in Directory('${root.path}${Platform.pathSeparator}lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))) {
        final src = file.readAsStringSync();
        for (final m in iconRe.allMatches(src)) {
          if (sizeRe.hasMatch(m.group(0)!)) {
            final line = src.substring(0, m.start).split('\n').length;
            violations.add('${file.path}:$line');
          }
        }
      }
      expect(violations, isEmpty, reason: 'Icon size 仍有裸数字: $violations');
    });
  });
}
