// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

import 'app_motion.dart';
import 'app_spacing.dart';

/// 形状族（v1.13.1 批次 2，M3 Expressive）。
///
/// 基于 Flutter 3.50.2 内置 [RoundedSuperellipseBorder]（曲率连续的超椭圆角）
/// 只替换核心卡与被裁切头图的角曲线族，**不改 `AppRadius` 数值**。
/// 卡片与头图须同族切换以避免角缝；其余 `Card` 按既有 `cardTheme` 渐进迁移。
abstract final class AppShape {
  /// 核心卡形状：与 `AppRadius` 数值一致的超椭圆角。
  /// [side] 仅用于页面级可选分界（如家庭选中行、错误态），默认无描边。
  static RoundedSuperellipseBorder card(
    BorderRadiusGeometry radius, {
    BorderSide side = BorderSide.none,
  }) =>
      RoundedSuperellipseBorder(borderRadius: radius, side: side);

  /// 胶囊形状（徽章 / 选中态终态）。
  static RoundedSuperellipseBorder get pill =>
      const RoundedSuperellipseBorder(
        borderRadius: BorderRadius.all(Radius.circular(AppRadius.pill)),
      );

  /// 顶角超椭圆裁切：用于网格卡全宽头图，与卡片上沿同族贴合。
  static BorderRadiusGeometry top(BorderRadiusGeometry radius) {
    final resolved = radius.resolve(TextDirection.ltr);
    return BorderRadius.vertical(top: resolved.topLeft);
  }
}

/// 选中态形状 morph（v1.13.1 批次 2）：未选 `md12` → 选中 `pill`，
/// 约 0.2s 走 [AppMotion.curve]；系统减弱动效时 `Duration.zero` 直达终态。
/// 形状本身成为选中态的第二线索（配合颜色变化，不单靠颜色）。
class AppShapeMorph extends StatelessWidget {
  const AppShapeMorph({
    super.key,
    required this.selected,
    required this.child,
    this.unselectedRadius = AppRadius.md,
    this.selectedRadius = AppRadius.pill,
    this.duration = const Duration(milliseconds: 200),
    this.selectedColor,
    this.unselectedColor,
  });

  final bool selected;
  final Widget child;
  final double unselectedRadius;
  final double selectedRadius;
  final Duration duration;
  final Color? selectedColor;
  final Color? unselectedColor;

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final begin = BorderRadius.circular(unselectedRadius);
    final end = BorderRadius.circular(selected ? selectedRadius : unselectedRadius);
    return TweenAnimationBuilder<BorderRadiusGeometry>(
      tween: Tween<BorderRadiusGeometry>(begin: begin, end: end),
      duration: disableAnimations ? Duration.zero : duration,
      curve: AppMotion.curve(context),
      builder: (context, radius, child) => Container(
        decoration: ShapeDecoration(
          color: selected ? selectedColor : unselectedColor,
          shape: AppShape.card(radius),
        ),
        child: child,
      ),
      child: child,
    );
  }
}
