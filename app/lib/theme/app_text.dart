import 'package:flutter/material.dart';

import '../domain/expiry_semantics.dart';
import 'app_colors.dart';

/// 用户可见文案单一出口（v1.14.2 G7）：真实入口名为「我的 → 服务器连接」，
/// 避免错误提示指向不存在的「服务器设置」。
abstract final class AppCopy {
  static const String serverConnectionEntry = '服务器连接';
  static const String serverConnectionHint =
      '请检查服务器连接后重试，或到「我的 → $serverConnectionEntry」确认地址。';
}

/// 9 级具名排版 role + 专用过期文字（redesign-vision.md §2.1；v1.8.3 补 M3 标准
/// bodyLarge 16sp 档，供对话框正文等需要提档的场景；v1.11.7 补 titleSmall 门面，
/// 供分组标题等弱一档的场景，定义见 AppTheme.textTheme）。
///
/// 页面禁止裸写 `TextStyle(fontSize:)` / `Text(height:)`；各级样式与中文行高
/// 集中在 [AppTheme.textTheme] 定义一次，这里只按 role 取用。
class AppText {
  const AppText._();

  static TextStyle displaySmall(BuildContext context) =>
      Theme.of(context).textTheme.displaySmall!;
  static TextStyle headlineMedium(BuildContext context) =>
      Theme.of(context).textTheme.headlineMedium!;
  static TextStyle titleLarge(BuildContext context) =>
      Theme.of(context).textTheme.titleLarge!;
  static TextStyle titleMedium(BuildContext context) =>
      Theme.of(context).textTheme.titleMedium!;
  static TextStyle titleSmall(BuildContext context) =>
      Theme.of(context).textTheme.titleSmall!;
  static TextStyle bodyLarge(BuildContext context) =>
      Theme.of(context).textTheme.bodyLarge!;
  static TextStyle bodyMedium(BuildContext context) =>
      Theme.of(context).textTheme.bodyMedium!;
  static TextStyle bodySmall(BuildContext context) =>
      Theme.of(context).textTheme.bodySmall!;
  static TextStyle labelSmall(BuildContext context) =>
      Theme.of(context).textTheme.labelSmall!;

  /// 统一过期文字：14sp（bodyMedium 行高），字重按 level 派生——
  /// expired / today 用 w600，其余 w400；颜色同样按 level 从 colorToken 取。
  ///
  /// 字重不作为 ExpiryInfo 的第 4 个数据字段，label 自解释 + semanticsLabel
  /// 保证「颜色 / 字重不是唯一线索」。
  static Widget expiry(
    BuildContext context,
    String text, {
    required ExpiryLevel level,
    String? semanticsLabel,
    Color? color,
    TextAlign? textAlign,
    int maxLines = 1,
  }) {
    final scheme = Theme.of(context).colorScheme;
    late final Color effectiveColor;
    if (color != null) {
      effectiveColor = color;
    } else if (level == ExpiryLevel.expired) {
      effectiveColor = scheme.error;
    } else if (level == ExpiryLevel.today || level == ExpiryLevel.soon) {
      effectiveColor = AppColors.of(context).warning;
    } else {
      // later / unknown：中性陈述，禁用绿色。
      effectiveColor = scheme.onSurfaceVariant;
    }

    final fontWeight = (level == ExpiryLevel.expired || level == ExpiryLevel.today)
        ? FontWeight.w600
        : FontWeight.w400;

    final label = semanticsLabel ?? '过期状态：$text';
    return Semantics(
      label: label,
      child: Text(
        text,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: maxLines == 1 ? TextOverflow.ellipsis : null,
        style: bodyMedium(context).copyWith(
              color: effectiveColor,
              fontWeight: fontWeight,
            ),
      ),
    );
  }

  /// v1.13.1 批次 1：统计数字等宽单入口（tabular figures）。
  ///
  /// 统计卡、金额、计数等数字统一走这里，滚动/刷新时不左右跳动；
  /// 与其余 role 一致的取样式方式，只叠加 `fontFeatures`。
  static TextStyle statNumber(
    BuildContext context, {
    TextStyle? base,
  }) {
    final style = base ?? Theme.of(context).textTheme.headlineMedium!;
    return style.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
  }

  /// 按 ExpiryInfo.colorToken 取色，供需要单独 TextStyle 的消费方使用。
  static Color expiryColor(BuildContext context, String colorToken) {
    final scheme = Theme.of(context).colorScheme;
    if (colorToken == 'error') return scheme.error;
    if (colorToken == 'warning') return AppColors.of(context).warning;
    return scheme.onSurfaceVariant;
  }
}
