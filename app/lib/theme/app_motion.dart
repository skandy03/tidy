// ignore_for_file: deprecated_member_use
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart' show SpringSimulation;

/// 动效 token（redesign-vision.md §3.5；v1.13.1 批次 1 新增）。
///
/// 全库微交互统一经 [AppMotion] 单弹簧入口：快速到位、不过冲（M3 Expressive
/// 观感）；系统「减弱动态效果」开启时回退 [Curves.linear] 直达终态。
///
/// 只换曲线源，不改既有动效时长与目标值。
class AppMotion {
  const AppMotion._();

  /// 单弹簧参数：阻尼比 ≈ 0.86（见 [dampingRatio]），临界欠阻尼、无回弹。
  static const SpringDescription spring = SpringDescription(
    mass: 1,
    stiffness: 1400,
    damping: 64,
  );

  /// 精确阻尼比 = damping / (2 * sqrt(mass * stiffness)) ≈ 0.855。
  static double get dampingRatio =>
      spring.damping / (2 * math.sqrt(spring.mass * spring.stiffness));

  /// 单弹簧曲线（0→1 的 `Curve.transform` 走 [spring] 模拟）。
  static Curve get springCurve => _SpringCurve(spring);

  /// 微交互曲线：减弱动态效果时 [Curves.linear]，否则 [springCurve]。
  static Curve curve(BuildContext context) {
    return MediaQuery.of(context).disableAnimations
        ? Curves.linear
        : springCurve;
  }
}

/// 把 [SpringDescription] 适配为 [Curve]：对归一化 t ∈ [0,1] 以弹簧模拟
/// 求值（归一化时间 0..1 映射为 0..0.5s 模拟时长，快速到位）。
class _SpringCurve extends Curve {
  const _SpringCurve(this.spring);

  final SpringDescription spring;

  @override
  double transformInternal(double t) {
    if (t <= 0) return 0;
    if (t >= 1) return 1;
    final sim = SpringSimulation(spring, 0, 1, 0);
    final v = sim.x(t * 0.5);
    return v.clamp(0.0, 1.0).toDouble();
  }
}
