import 'package:flutter/material.dart';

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
      // 错误态走语义色 errorContainer，不再用橙色硬编码（深色模式不适配）
      color: colorScheme.errorContainer,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colorScheme.error.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: EdgeInsets.all(compact ? 16 : 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(icon,
                size: compact ? 28 : 40, color: colorScheme.error),
            SizedBox(height: compact ? 8 : 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: compact ? 13 : 15,
                fontWeight: FontWeight.w600,
                color: colorScheme.onErrorContainer,
              ),
            ),
            if (detail != null && detail!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                detail!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: colorScheme.onErrorContainer.withValues(alpha: 0.8),
                  height: 1.4,
                ),
              ),
            ],
            if (onRetry != null || (secondaryLabel != null && onSecondary != null)) ...[
              SizedBox(height: compact ? 10 : 16),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (onRetry != null)
                    FilledButton.icon(
                      onPressed: onRetry,
                      icon: const Icon(Icons.refresh, size: 18),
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
