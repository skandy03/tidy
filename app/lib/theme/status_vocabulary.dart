// 全库统一 import flutter/material（SDK 3.47 起提示改用 material_ui，属全局既有基线）。
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'app_colors.dart';

/// v1.15.0 V7：状态色调——只映射 M3 role 与 AppColors.warning，不新增颜色字段。
enum StatusTone { danger, warning, info, neutral }

/// v1.15.0 V7：一种状态的三要素（文案 / 图标 / 色调）+ 读屏短语。
@immutable
class StatusSpec {
  const StatusSpec({
    required this.label,
    required this.icon,
    required this.tone,
    required this.semantics,
  });

  final String label;
  final IconData icon;
  final StatusTone tone;

  /// 读屏短语：颜色与图标不是唯一线索，状态必须能被读出来。
  final String semantics;
}

/// v1.15.0 V7：五种状态词表（已过期 / 临期 / 借出 / 待购 / 盘点）。
///
/// 页面不得再写死这些状态字面量；颜色走 [foreground] / [background]。
abstract final class StatusVocabulary {
  static const StatusSpec expired = StatusSpec(
    label: '已过期',
    icon: Icons.error_outline,
    tone: StatusTone.danger,
    semantics: '已过期',
  );
  static const StatusSpec expiring = StatusSpec(
    label: '临期',
    icon: Icons.schedule_outlined,
    tone: StatusTone.warning,
    semantics: '即将过期',
  );
  static const StatusSpec loaned = StatusSpec(
    label: '借出中',
    icon: Icons.arrow_outward_outlined,
    tone: StatusTone.info,
    semantics: '借出中',
  );
  static const StatusSpec toBuy = StatusSpec(
    label: '待购',
    icon: Icons.shopping_cart_outlined,
    tone: StatusTone.warning,
    semantics: '待购',
  );
  static const StatusSpec counting = StatusSpec(
    label: '盘点中',
    icon: Icons.fact_check_outlined,
    tone: StatusTone.info,
    semantics: '盘点进行中',
  );

  /// 全部五态（顺序固定，守卫测试按此断言）。
  static const List<StatusSpec> all = <StatusSpec>[
    expired,
    expiring,
    loaned,
    toBuy,
    counting,
  ];

  /// 前景色（文字 / 图标）。
  static Color foreground(BuildContext context, StatusTone tone) {
    final cs = Theme.of(context).colorScheme;
    switch (tone) {
      case StatusTone.danger:
        return cs.error;
      case StatusTone.warning:
        return AppColors.of(context).warning;
      case StatusTone.info:
        return cs.onTertiaryContainer;
      case StatusTone.neutral:
        return cs.onSurfaceVariant;
    }
  }

  /// 承托底色。
  static Color background(BuildContext context, StatusTone tone) {
    final cs = Theme.of(context).colorScheme;
    switch (tone) {
      case StatusTone.danger:
        return cs.errorContainer;
      case StatusTone.warning:
        return cs.surfaceContainerLow;
      case StatusTone.info:
        return cs.tertiaryContainer;
      case StatusTone.neutral:
        return cs.surfaceContainerLow;
    }
  }
}
