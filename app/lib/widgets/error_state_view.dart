import 'package:flutter/material.dart';

import '../theme/app_text.dart';
import '../theme/app_spacing.dart';
import '../theme/app_shape.dart';
import '../theme/app_icon_size.dart';
import '../utils/network_policy.dart';

/// 公共归类逻辑：网络/超时→固定文案，含中文→原样，纯英文技术串→[fallback]。
/// 原始串始终 debugPrint 留排查线索。
String _friendlyClassify(String raw, {required String fallback}) {
  void log() {
    debugPrint('[ErrorStateView] 原始错误: $raw');
  }

  // v1.14.3 第 8 组：先识别具体握手子类型，避免端口无 TLS 被误报成网络抖动
  final handshakeHint = classifyHandshakeError(raw);
  if (handshakeHint != null) {
    log();
    return handshakeHint;
  }

  const networkMarkers = [
    'SocketException',
    'Failed host lookup',
    'Connection refused',
    'Connection reset',
    'Network is unreachable',
    'HandshakeException',
    'CertificateException',
  ];
  for (final m in networkMarkers) {
    if (raw.contains(m)) {
      log();
      return '网络连接失败，请检查网络后重试';
    }
  }
  if (raw.contains('TimeoutException') || raw.contains('timed out')) {
    log();
    return '连接超时，请稍后重试';
  }
  // 含 CJK 字符视为已友好化的服务端消息
  if (raw.contains(RegExp(r'[\u4e00-\u9fff]'))) {
    return raw;
  }
  log();
  return fallback;
}

/// 把上游传来的 `error.toString()` 归类为固定友好串；已友好的服务端消息原样保留。
///
/// 用于「列表/页面加载」语境：网络类异常（Socket/握手/域名解析等）→ 固定网络文案；
/// 超时类 → 固定超时文案；其余含中文视为服务端已友好化消息（ApiException.toString
/// 即 message）原样展示；纯英文技术串（FormatException/TypeError 等）→ 加载兜底文案。
String friendlyErrorDetail(String raw) =>
    _friendlyClassify(raw, fallback: '加载失败，请下拉重试');

/// [friendlyErrorDetail] 的「动作类失败」版本（上传/删除/重命名/裁剪/标记等）。
///
/// 分类规则相同，但英文技术串兜底改用中性动作文案，避免出现
/// 「上传失败：加载失败，请下拉重试」这类语境错位的串。
String friendlyActionDetail(String raw) =>
    _friendlyClassify(raw, fallback: '操作失败，请稍后重试');

/// 轻量友好错误提示：把 raw（通常是 `error.toString()`）经 [friendlyActionDetail]
/// 归类后弹 SnackBar。用于「一行提示即可」的动作失败场景（D 批 P2-1），
/// 避免把 SocketException/FormatException 等英文技术串直接怼到用户。
///
/// [prefix] 保留调用方上下文（如「上传失败：」），无则只显示友好详情。
void showFriendlyError(BuildContext context, String raw, {String? prefix}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final friendly = friendlyActionDetail(raw);
  messenger
    ..removeCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(prefix == null || prefix.isEmpty ? friendly : '$prefix$friendly'),
      ),
    );
}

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
      shape: AppShape.card(
        BorderRadius.circular(AppRadius.lg),
        // v1.15.3 C4：错误态风险项描边加深至 outline
        side: BorderSide(color: colorScheme.outline),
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
              child: Icon(icon, size: AppIconSize.lg, color: colorScheme.error),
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
                // 上游传 error.toString()：此处归类为友好串，原始异常 debugPrint 留痕
                friendlyErrorDetail(detail!),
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
                      icon: const Icon(Icons.refresh_outlined, size: AppIconSize.sm),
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
