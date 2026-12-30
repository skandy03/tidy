// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// v1.13.11 第 12 项（a11y）：全局 MediaQuery 适配。
///
/// - 字体缩放钳到 [maxTextScaleFactor]（1.3 倍）——超大字号下卡片与按钮不溢出；
/// - `boldText` / `highContrast` 原样透传：系统无障碍开关必须生效。
///   （`copyWith` 本来就会保留，这里显式写死，避免以后改成 `MediaQueryData(...)`
///   重建时静默丢掉这两个开关。）
const double maxTextScaleFactor = 1.3;

/// 纯函数：钳制字体缩放并透传无障碍开关（供单测直接断言）。
MediaQueryData clampTextScaling(MediaQueryData data) => data.copyWith(
      textScaler: data.textScaler.clamp(maxScaleFactor: maxTextScaleFactor),
      boldText: data.boldText,
      highContrast: data.highContrast,
    );

/// MaterialApp.builder：钳制字体缩放，并在系统 highContrast 时
/// 一处把 outlineVariant 提升为 outline（覆盖 33 处淡描边，4.14/4.20:1）。
Widget a11yMediaQueryBuilder(BuildContext context, Widget? child) {
  final clamped = clampTextScaling(MediaQuery.of(context));
  Widget content = child!;
  if (clamped.highContrast) {
    final theme = Theme.of(context);
    content = Theme(
      data: theme.copyWith(
        colorScheme: theme.colorScheme.copyWith(
          outlineVariant: theme.colorScheme.outline,
        ),
      ),
      child: content,
    );
  }
  return MediaQuery(data: clamped, child: content);
}
