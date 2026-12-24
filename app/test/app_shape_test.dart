// ignore_for_file: deprecated_member_use
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/theme/app_shape.dart';
import 'package:tidy/theme/app_spacing.dart';
import 'package:tidy/theme/app_theme.dart';

void main() {
  group('AppShape', () {
    test('card 沿用 AppRadius 数值且为超椭圆形状', () {
      final shape = AppShape.card(BorderRadius.circular(AppRadius.lg));
      expect(shape, isA<RoundedSuperellipseBorder>());
      final resolved = shape.borderRadius.resolve(TextDirection.ltr);
      expect(resolved.topLeft, const Radius.circular(AppRadius.lg));
    });

    test('pill 半径为 AppRadius.pill', () {
      final resolved = AppShape.pill.borderRadius.resolve(TextDirection.ltr);
      expect(resolved.topLeft, const Radius.circular(AppRadius.pill));
    });

    test('top 只保留顶角，底角为 0', () {
      final top = AppShape.top(
        BorderRadius.vertical(top: const Radius.circular(AppRadius.lg)),
      ).resolve(TextDirection.ltr);
      expect(top.topLeft, const Radius.circular(AppRadius.lg));
      expect(top.bottomLeft, Radius.zero);
      expect(top.bottomRight, Radius.zero);
    });

    testWidgets('AppShapeMorph 选中态直达终态且 disableAnimations 无动画', (tester) async {
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: const AppShapeMorph(
            selected: true,
            child: SizedBox(width: 40, height: 24),
          ),
        ),
      );
      final decoration = tester.widget<Container>(
        find.descendant(of: find.byType(AppShapeMorph), matching: find.byType(Container)),
      ).decoration as ShapeDecoration;
      expect(decoration.shape, isA<RoundedSuperellipseBorder>());
      final radius = (decoration.shape as RoundedSuperellipseBorder)
          .borderRadius
          .resolve(TextDirection.ltr);
      expect(radius.topLeft, const Radius.circular(AppRadius.pill));
    });

    test('cardTheme.shape 浅/深两态均为超椭圆（v1.13.2 批次 2）', () {
      for (final brightness in Brightness.values) {
        final theme = AppTheme.build(brightness);
        expect(theme.cardTheme.shape, isA<RoundedSuperellipseBorder>());
        final radius = (theme.cardTheme.shape! as RoundedSuperellipseBorder)
            .borderRadius
            .resolve(TextDirection.ltr);
        expect(radius.topLeft, const Radius.circular(AppRadius.lg));
      }
    });

    test('全库 Card 自身无显式 RoundedRectangleBorder 残留（v1.13.2 批次 2）', () {
      var root = Directory.current;
      while (!File('${root.path}${Platform.pathSeparator}lib${Platform.pathSeparator}theme${Platform.pathSeparator}app_theme.dart')
          .existsSync()) {
        final parent = root.parent;
        if (parent.path == root.path) {
          fail('未找到 app/lib/theme/app_theme.dart');
        }
        root = parent;
      }
      final violations = <String>[];
      for (final file in Directory('${root.path}${Platform.pathSeparator}lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))) {
        final src = file.readAsStringSync();
        final offset = RegExp(r'\bCard\s*\(').allMatches(src);
        for (final m in offset) {
          // 仅检查 Card( 到顶层 child: 之间的参数区，避免误判卡内子 widget
          var depth = 0;
          var childAt = -1;
          for (var i = m.end; i < src.length; i++) {
            final ch = src[i];
            if (ch == '(') {
              depth++;
            } else if (ch == ')') {
              if (depth == 0) break;
              depth--;
            } else if (depth == 0 && ch == 'c' && src.startsWith('child:', i)) {
              childAt = i;
              break;
            }
          }
          final head = src.substring(m.end, childAt < 0 ? src.length : childAt);
          if (head.contains('RoundedRectangleBorder')) {
            final line = src.substring(0, m.start).split('\n').length;
            violations.add('${file.path}:$line');
          }
        }
      }
      expect(violations, isEmpty, reason: 'Card 自身仍显式使用 RRB: $violations');
    });
  });
}
