import 'package:flutter/material.dart';

import '../theme/app_text.dart';
import '../theme/app_spacing.dart';
import '../theme/app_icon_size.dart';
import 'brand_motif.dart';

/// 统一的空态展示：居中的中性卡片 + 说明 + 可选动作。
///
/// 收口全库手写「大图标 + 一行灰字」空态（P2-9），与 [ErrorStateView] 同骨架：
/// 24dp 图标置于 48dp 圆（L2 surface），中性 outline 色不再各页自选
/// （修掉 filled 图标在浅灰圆上 1.6:1 不达标之类的问题）。
///
/// 用法：
/// - 页面级：`EmptyStateView(icon: Icons.event_busy_outlined, title: '暂无已过期的物品')`
/// - 区块内：`EmptyStateView(expand: false, compact: true, ...)`
class EmptyStateView extends StatelessWidget {
  final String title;

  /// 补充说明（怎么才能不空），可为空。
  final String? message;
  final IconData icon;

  /// v1.15.3 A5/B2：品牌单色线稿变体；默认 none 保持管理类空态功能图标。
  final BrandMotifVariant motif;

  /// 可选动作（如「去录入」「刷新」）。
  final String? actionLabel;
  final VoidCallback? onAction;

  /// v1.16 V1-5 §4.2：可选次动作（如「清除筛选」），默认 null 零影响。
  final String? secondaryActionLabel;
  final VoidCallback? onSecondaryAction;
  final bool compact;

  /// true：占满可用空间并居中（页面级）；false：只渲染卡片本身（区块内）。
  final bool expand;

  const EmptyStateView({
    super.key,
    required this.title,
    this.message,
    this.icon = Icons.inventory_2_outlined,
    this.motif = BrandMotifVariant.none,
    this.actionLabel,
    this.onAction,
    this.secondaryActionLabel,
    this.onSecondaryAction,
    this.compact = false,
    this.expand = true,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    // v1.7.16 C1 规格对齐 §4.5（对齐 home_tab 空态样板）：
    // 页面级 96dp 圆（primaryContainer 底）+ 64dp 图标 + titleLarge + 实心按钮；
    // compact（区块内/弹层内）保持 48dp 小规格，避免小空间被大圆撑爆。
    final circleSize = compact ? 48.0 : 96.0;
    final iconSize = compact ? 24.0 : 64.0;
    final circleColor = compact ? colorScheme.surface : colorScheme.primaryContainer;
    final iconColor = compact ? colorScheme.outline : colorScheme.onPrimaryContainer;
    // v1.7.25 P2-1：删本地 color + 手写 shape，继承全局 cardTheme
    // （浅色 surface / 深色 surfaceContainerLow、radius AppRadius.lg），
    // 修掉浅色下卡底与页面 L0 同色 1.00:1；96dp/64dp/titleLarge 图形规格不动。
    final card = Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: EdgeInsets.all(compact ? AppSpacing.lg : AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // 图标语义：页面级 primaryContainer（主动引导），compact outline（静默）
            Container(
              width: circleSize,
              height: circleSize,
              decoration: BoxDecoration(
                color: circleColor,
                shape: BoxShape.circle,
              ),
              child: motif == BrandMotifVariant.none
                  ? Icon(icon, size: iconSize, color: iconColor)
                  : BrandMotif(
                      variant: motif,
                      size: iconSize,
                      color: iconColor,
                      strokeWidth: compact ? 5.0 : 4.0,
                    ),
            ),
            SizedBox(height: compact ? AppSpacing.sm : AppSpacing.xl),
            Text(
              title,
              textAlign: TextAlign.center,
              style: (compact ? AppText.titleMedium(context) : AppText.titleLarge(context))
                  .copyWith(color: colorScheme.onSurface),
            ),
            if (message != null && message!.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm - AppSpacing.xs),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: AppText.bodyMedium(context).copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
              ),
            ],
            if (actionLabel != null && onAction != null) ...[
              SizedBox(height: compact ? AppSpacing.md : AppSpacing.xl),
              // v1.16 V1-5 §4.2：次动作（Outlined）在主动作前，双动作时
              // 主引导仍收尾；单动作 Row 不改变原布局。
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (secondaryActionLabel != null &&
                      onSecondaryAction != null) ...[
                    OutlinedButton(
                      onPressed: onSecondaryAction,
                      child: Text(secondaryActionLabel!),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                  ],
                  if (compact)
                    FilledButton.tonalIcon(
                      onPressed: onAction,
                      icon: const Icon(Icons.arrow_forward_outlined,
                          size: AppIconSize.sm),
                      label: Text(actionLabel!),
                      // v1.16 V1-1c：tonal 保留 secondaryContainer。
                      style: FilledButton.styleFrom(
                        backgroundColor: colorScheme.secondaryContainer,
                        foregroundColor: colorScheme.onSecondaryContainer,
                      ),
                    )
                  else
                    FilledButton.icon(
                      onPressed: onAction,
                      icon: const Icon(Icons.arrow_forward_outlined,
                          size: AppIconSize.sm),
                      label: Text(actionLabel!),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );

    if (!expand) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: compact ? AppSpacing.sm : AppSpacing.md),
        child: card,
      );
    }

    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.all(compact ? AppSpacing.md : AppSpacing.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: card,
        ),
      ),
    );
  }
}
