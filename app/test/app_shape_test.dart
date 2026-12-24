// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/theme/app_shape.dart';
import 'package:tidy/theme/app_spacing.dart';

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
  });
}
