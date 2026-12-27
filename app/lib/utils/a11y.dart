import 'package:flutter/widgets.dart';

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

/// MaterialApp.builder：把钳制后的 MediaQuery 包在整棵树上。
Widget a11yMediaQueryBuilder(BuildContext context, Widget? child) => MediaQuery(
      data: clampTextScaling(MediaQuery.of(context)),
      child: child!,
    );
