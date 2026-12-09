import 'package:flutter/material.dart';

import '../theme/app_text.dart';
import '../theme/app_spacing.dart';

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

  /// 可选动作（如「去录入」「刷新」）。
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool compact;

  /// true：占满可用空间并居中（页面级）；false：只渲染卡片本身（区块内）。
  final bool expand;

  const EmptyStateView({
    super.key,
    required this.title,
    this.message,
    this.icon = Icons.inventory_2_outlined,
    this.actionLabel,
    this.onAction,
    this.compact = false,
    this.expand = true,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final card = Card(
      color: colorScheme.surfaceContainerLow,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: EdgeInsets.all(compact ? AppSpacing.lg : AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // 24dp 图标置于 48dp 圆：图标用 outline（语义上的静默色），
            // 圆底 surface 保证任何模式下 ≥3:1 图形对比度。
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: colorScheme.surface,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 24, color: colorScheme.outline),
            ),
            SizedBox(height: compact ? AppSpacing.sm : AppSpacing.md),
            Text(
              title,
              textAlign: TextAlign.center,
              style: AppText.titleMedium(context).copyWith(
                    color: colorScheme.onSurface,
                  ),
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
              SizedBox(height: compact ? AppSpacing.md : AppSpacing.lg),
              FilledButton.tonalIcon(
                onPressed: onAction,
                icon: const Icon(Icons.arrow_forward_outlined, size: 18),
                label: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );

    if (!expand) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: compact ? 8 : 12),
        child: card,
      );
    }

    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.all(compact ? 12 : 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: card,
        ),
      ),
    );
  }
}
