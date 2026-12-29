// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../theme/app_spacing.dart';
import '../theme/app_text.dart';
import '../theme/app_icon_size.dart';

/// v1.13.12 第 9 项：统一兜底页。
///
/// 未知路由（onUnknownRoute）与无效深链共用：此前未知路由直接抛异常、
/// 无效邀请链接没有任何反馈，用户只看到「点了没反应」。
class FallbackPage extends StatelessWidget {
  final String title;
  final String message;

  /// 附加说明（未知路由时为路由名，便于排查）。
  final String? detail;

  const FallbackPage({
    super.key,
    required this.title,
    required this.message,
    this.detail,
  });

  /// 未知路由兜底。
  factory FallbackPage.unknownRoute(String? routeName) => FallbackPage(
        title: '页面不存在',
        message: '找不到要打开的页面，可能是版本不一致或链接已失效。',
        detail: routeName,
      );

  /// 无效邀请链接兜底。
  factory FallbackPage.invalidLink({String? message}) => FallbackPage(
        title: '邀请链接无效',
        message: message ?? '邀请码格式不正确或已过期，请让屋主重新生成二维码后再扫。',
      );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.link_off_rounded, size: AppIconSize.placeholder, color: cs.onSurfaceVariant),
              const SizedBox(height: AppSpacing.lg),
              Text(
                message,
                textAlign: TextAlign.center,
                style: AppText.bodyMedium(context),
              ),
              if (detail != null && detail!.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  detail!,
                  textAlign: TextAlign.center,
                  style: AppText.bodySmall(context)
                      .copyWith(color: cs.onSurfaceVariant),
                ),
              ],
              const SizedBox(height: AppSpacing.xl),
              FilledButton(
                onPressed: () => Navigator.of(context).maybePop(),
                child: const Text('返回'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
