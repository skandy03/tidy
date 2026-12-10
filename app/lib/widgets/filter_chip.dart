import 'package:flutter/material.dart';

import '../theme/app_spacing.dart';
import '../theme/app_text.dart';

/// 全库统一的筛选 Chip（v1.7.18 P5：从首页 _buildCategoryChip 抽出共享）。
///
/// 首页分类/标签行与统计页饼图维度切换共用，保证：
/// - 32dp pill 命中区（#148 P6：36→32 只收竖直，水平 12 不动）
/// - 12 水平内边距
/// - 未选 surfaceContainerLow + outlineVariant 描边，选中 primaryContainer + primary
/// - bodySmall w500，无对钩（区别于 M3 ChoiceChip 默认样式）
class AppFilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const AppFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          // 不用 alignment（有界约束下 Container 会撑满可用宽——打印中心 Wrap 曾竖排成一列，F7）；
          // Row(mainAxisSize.min) 收缩到内容宽，高度由 constraints 锁死并垂直居中。
          constraints: const BoxConstraints(minHeight: 32, maxHeight: 32),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: selected
                ? colorScheme.primaryContainer
                : colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            border: Border.all(
              color: selected ? colorScheme.primary : colorScheme.outlineVariant,
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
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
    );
  }
}
