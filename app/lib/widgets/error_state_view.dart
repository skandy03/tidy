import 'package:flutter/material.dart';

import '../theme/app_text.dart';
import '../theme/app_spacing.dart';

/// 统一的错误态展示：居中的错误色卡片 + 说明 + 可选「重试 / 次级操作」。
///
/// 用法：
/// - 整页失败：`ErrorStateView(message: '未能加载家庭信息', onRetry: ...)`
/// - 区块内失败：`ErrorStateView(compact: true, expand: false, ...)`
class ErrorStateView extends StatelessWidget {
  final String message;
  final String? detail;
  final VoidCallback? onRetry;
  final String retryLabel;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;
  final IconData icon;
  final bool compact;

  /// true：占满可用空间并居中（页面级）；false：只渲染卡片本身（表单/列表区块内）。
  final bool expand;

  const ErrorStateView({
    super.key,
    required this.message,
    this.detail,
    this.onRetry,
    this.retryLabel = '重试',
    this.secondaryLabel,
    this.onSecondary,
    this.icon = Icons.wifi_off_rounded,
    this.compact = false,
    this.expand = true,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final card = Card(
      // §4.6：错误态不再用橙色/整块红底，改中性 L2 底 + error 图标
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
            // 24dp error 图标置于 48dp 圆（L2），不用橙色、不用整块红底
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: colorScheme.surface,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 24, color: colorScheme.error),
            ),
            SizedBox(height: compact ? AppSpacing.sm : AppSpacing.md),
            Text(
              message,
              textAlign: TextAlign.center,
              style: AppText.titleMedium(context).copyWith(
                    color: colorScheme.onSurface,
                  ),
            ),
            if (detail != null && detail!.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm - AppSpacing.xs),
              Text(
                detail!,
                textAlign: TextAlign.center,
                style: AppText.bodyMedium(context).copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
              ),
            ],
            if (onRetry != null || (secondaryLabel != null && onSecondary != null)) ...[
              SizedBox(height: compact ? AppSpacing.md : AppSpacing.lg),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  // 恢复类操作用 primary，不用 error
                  if (onRetry != null)
                    FilledButton.icon(
                      onPressed: onRetry,
                      icon: const Icon(Icons.refresh_outlined, size: 18),
                      label: Text(retryLabel),
                    ),
                  if (secondaryLabel != null && onSecondary != null)
                    TextButton(
                      onPressed: onSecondary,
                      child: Text(secondaryLabel!),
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

/// 轻量失败提示（SnackBar + 可选重试），用于不适合整块错误态的场景。
class RetrySnackBar {
  static void show(BuildContext context, String message, {VoidCallback? onRetry}) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 4),
          action: onRetry == null
              ? null
              : SnackBarAction(label: '重试', onPressed: onRetry),
        ),
      );
  }
}
