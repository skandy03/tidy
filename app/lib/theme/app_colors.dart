import 'package:flutter/material.dart';

/// 主题扩展色：全局唯一新增的颜色字段是 [warning]。
///
/// 设计契约（redesign-vision.md §1.1 / §4.1.1）：
/// - 其余颜色一律直接读 Material 3 [ColorScheme] 的标准 role，不另建常量，避免双源。
/// - 明令禁止 success / danger / warningContainer / green / orange 字段。
/// - `warning` 只做文字 / 图标色，容器用 `surfaceContainerLow` 承托。
///
/// 三组必须 pin 死的 HEX（error / warning / onSurfaceVariant）中，error 与
/// onSurfaceVariant 由 [AppTheme] 写进 ColorScheme，warning 由本扩展承载。
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({required this.warning});

  /// Light / Dark 的 warning 值（冻结色板 §1.2，逐位一致）。
  static const AppColors light = AppColors(warning: Color(0xFF9A5B00));
  static const AppColors dark = AppColors(warning: Color(0xFFFFB74D));

  /// `today` / `soon` 过期文字色、未配置提示点色。
  final Color warning;

  /// 从主应用 Theme 取本扩展。
  ///
  /// 主应用的 4 处 MaterialApp 均由 [AppTheme.build] 注册了本扩展，正常路径下
  /// 一定非 null；此处对未注册树（如极早期过渡帧）给 light 兜底，保证调用方
  /// 永远拿到非 null，避免 `!` 在边缘路径崩溃。
  static AppColors of(BuildContext context) {
    return Theme.of(context).extension<AppColors>() ?? light;
  }

  /// L1 卡面底（§1.3）：light = surface (#FAFAF7)，dark = surfaceContainerLow
  /// (#1E221E)，与 AppTheme.build 中 cardTheme.color 逐位一致。
  /// 可点摘要卡 / 未选 Chip / 卡片统一走本入口，禁止直接拿
  /// `surfaceContainerLow` 承托 L1 卡面（浅色态会与 L0 页面底同色而隐形）。
  static Color cardSurface(BuildContext context) {
    final theme = Theme.of(context);
    return theme.brightness == Brightness.light
        ? theme.colorScheme.surface
        : theme.colorScheme.surfaceContainerLow;
  }

  @override
  AppColors copyWith({Color? warning}) {
    return AppColors(warning: warning ?? this.warning);
  }

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    return AppColors(
      warning: Color.lerp(warning, other.warning, t)!,
    );
  }
}
