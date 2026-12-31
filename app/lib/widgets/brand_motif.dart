import 'package:flutter/widgets.dart';

/// v1.15.3 B2/A5：品牌母题单色线稿（与 logo 同源）。
///
/// 从 assets/logo_brand.png / assets/logo_dark.png 源图描摹（<=12 锚点）：
/// 罐盖 RRect(29,17,42,18,r9) + 罐身 RRect(21,jarTop,57,47,r14) + 对勾 3 点；
/// v1.15.4 F4-①：jarTop = 35 + 3.42 + strokeWidth，盖/身可见间隙恒等官方
/// 黄金比 3.42 单位（v1.15.3 名义间隙 2 被居中描边 4~6 重叠归零）。
/// 仅单色描边，不填色、不引入渐变与第二品牌色；primary 覆盖率 <=15%、彩色 <=3。
/// 默认 [BrandMotifVariant.none]，读屏时整体排除语义（图形不朗读）。
enum BrandMotifVariant { none, jar, jarCheck }

class BrandMotif extends StatelessWidget {
  final BrandMotifVariant variant;
  final double size;
  final Color color;
  final double strokeWidth;

  const BrandMotif({
    super.key,
    this.variant = BrandMotifVariant.none,
    this.size = 64,
    required this.color,
    this.strokeWidth = 4.0,
  });

  @override
  Widget build(BuildContext context) {
    if (variant == BrandMotifVariant.none) return const SizedBox.shrink();
    return Semantics(
      excludeSemantics: true,
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: BrandMotifPainter(
            variant: variant,
            color: color,
            strokeWidth: strokeWidth,
          ),
        ),
      ),
    );
  }
}

class BrandMotifPainter extends CustomPainter {
  final BrandMotifVariant variant;
  final Color color;
  final double strokeWidth;

  const BrandMotifPainter({
    required this.variant,
    required this.color,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (variant == BrandMotifVariant.none) return;
    final s = size.width / 100.0;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..color = color
      ..strokeWidth = strokeWidth * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final lid = RRect.fromRectAndRadius(
      Rect.fromLTWH(29 * s, 17 * s, 42 * s, 18 * s),
      Radius.circular(9 * s),
    );
    // v1.15.4 F4-①：盖底(35) + 官方间隙 3.42 + 描边宽 —— 居中描边不再吃掉间隙
    final jarTop = 35 + 3.42 + strokeWidth;
    final jar = RRect.fromRectAndRadius(
      Rect.fromLTWH(21 * s, jarTop * s, 57 * s, 47 * s),
      Radius.circular(14 * s),
    );
    canvas.drawRRect(lid, paint);
    canvas.drawRRect(jar, paint);
    if (variant == BrandMotifVariant.jarCheck) {
      final check = Path()
        ..moveTo(37 * s, 61 * s)
        ..lineTo(50 * s, 72 * s)
        ..lineTo(62 * s, 50 * s);
      canvas.drawPath(check, paint);
    }
  }

  @override
  bool shouldRepaint(covariant BrandMotifPainter oldDelegate) =>
      oldDelegate.variant != variant ||
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth;
}
