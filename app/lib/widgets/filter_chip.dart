import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_text.dart';
import '../theme/app_icon_size.dart';

/// 全库统一的筛选 Chip（v1.7.18 P5：从首页 _buildCategoryChip 抽出共享）。
///
/// 首页分类/标签行与统计页饼图维度切换共用，保证：
/// - 视觉 32dp pill（v1.9.2 F1：36 是 v1.8.4 的折中值，对齐 M3 ChoiceChip 收敛
///   到 32；首页当年容器 SizedBox(height:40) 未随 32→40 同步才是割裂根源）
/// - 命中区 48dp（vertical 8 padding + HitTestBehavior.opaque，契约 §4.3/P4）
/// - 10 水平内边距
/// - 未选 L1 卡面（AppColors.cardSurface）+ outlineVariant 描边，选中 primaryContainer + primary
/// - bodySmall w500，无对钩（区别于 M3 ChoiceChip 默认样式）
class AppFilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  /// v1.14.3 R23⑥：兼容原 ActionChip/FilterChip 的前置图标（仅在需要时传入）。
  final IconData? prefixIcon;

  const AppFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.prefixIcon,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      // v1.15.4 W4：视觉仍是 32dp pill，外层 GestureDetector 继续兜住 48dp 命中区；
      // 内层 Material + InkWell 负责水波纹（裁剪在 pill 内，不会溢出到上下 8dp 命中带）。
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          // 命中区撑到 48：视觉 32 + 上下各 8；不用 alignment（有界约束下
          // Container 会撑满可用宽——打印中心 Wrap 曾竖排成一列，F7）；
          // Row(mainAxisSize.min) 收缩到内容宽，高度由 constraints 锁死并垂直居中。
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: Material(
            color: selected
                ? colorScheme.primaryContainer
                : AppColors.cardSurface(context),
            shape: StadiumBorder(
              side: BorderSide(
                color: selected ? colorScheme.primary : colorScheme.outlineVariant,
                width: 1,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              customBorder: const StadiumBorder(),
              child: Container(
                constraints: const BoxConstraints(minHeight: 32, maxHeight: 32),
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (prefixIcon != null) ...[
                      Icon(prefixIcon, size: AppIconSize.xs, color: colorScheme.onSurfaceVariant),
                      const SizedBox(width: AppSpacing.xs),
                    ],
                    Text(
                      label,
                      style: AppText.bodySmall(context).copyWith(
                            color: selected
                                ? colorScheme.onPrimaryContainer
                                : colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w500,
                          ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
