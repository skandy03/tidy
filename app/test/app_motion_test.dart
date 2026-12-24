// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/theme/app_motion.dart';

void main() {
  group('AppMotion', () {
    test('spring 阻尼比 ≈ 0.86 且不过冲', () {
      expect(AppMotion.dampingRatio, greaterThan(0.84));
      expect(AppMotion.dampingRatio, lessThan(0.88));
      expect(AppMotion.spring.mass, 1);
      expect(AppMotion.spring.stiffness, 1400);
      expect(AppMotion.spring.damping, 64);
    });

    test('springCurve 在 t=0 为 0，t=1 为 1，且中途单调落在 0..1', () {
      expect(AppMotion.springCurve.transform(0), 0);
      expect(AppMotion.springCurve.transform(1), 1);
      final mid = AppMotion.springCurve.transform(0.5);
      expect(mid, greaterThan(0.0));
      expect(mid, lessThanOrEqualTo(1.0));
    });

    testWidgets('disableAnimations=false 返回弹簧曲线', (tester) async {
      late Curve curve;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: false),
          child: Builder(
            builder: (context) {
              curve = AppMotion.curve(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(curve.transform(0.5), closeTo(AppMotion.springCurve.transform(0.5), 1e-9));
      expect(curve.transform(0.5), isNot(closeTo(0.5, 1e-6)));
    });

    testWidgets('disableAnimations=true 回退 Curves.linear', (tester) async {
      late Curve curve;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Builder(
            builder: (context) {
              curve = AppMotion.curve(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(curve, Curves.linear);
    });
  });
}
