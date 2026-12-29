import 'package:flutter/material.dart';

import '../theme/app_text.dart';
import '../theme/app_spacing.dart';
import '../theme/app_shape.dart';
import '../theme/app_icon_size.dart';

/// 破坏性 / 可逆操作的统一二次确认框（§2.3 / §4.8）。
///
/// - 标题 titleLarge、正文 bodyMedium；正文必须已由调用方列出受影响对象与数量。
/// - 危险操作 danger=true：主按钮 error/onError。语义附注默认「无法撤销」，
///   可恢复的危险动作（如移至回收站）传 `dangerNote` 覆盖为「可在回收站找回」
///   （v1.8.4 J 组：颜色与「扔掉」按钮统一为 error，语义仍如实描述可恢复性）。
/// - 取消为默认焦点（TextButton 置于 actions 首位，M3 对话框默认焦点在首按钮）。
/// - 返回 true=确认 / false=取消 / null=被系统返回关闭（三者等价视为未确认）。
Future<bool?> showActionConfirmDialog({
  required BuildContext context,
  required String title,
  required String message,
  required String confirmLabel,
  bool danger = false,
  String? dangerNote,
}) {
  final colorScheme = Theme.of(context).colorScheme;
  return showDialog<bool>(
    context: context,
    // v1.8.3 B2：观感对齐 M3 默认对话框——正文/按钮字号提档 + 最小宽 280，
    // 解决真机反馈「确认框字小、框小」。
    builder: (ctx) => AlertDialog(
      // v1.14.2 R23①：与全局核心卡同族超椭圆形状
      shape: AppShape.card(const BorderRadius.all(Radius.circular(AppRadius.lg))),
      // v1.14.3 R23⑦（§4.8）：危险确认框补 40dp 圆底 + 24dp error 前置图标
      title: danger
          ? Row(
              children: [
                Container(
                  width: AppIconSize.notice,
                  height: AppIconSize.notice,
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerLow,
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: Icon(
                      Icons.error_outlined,
                      size: AppIconSize.lg,
                      color: colorScheme.error,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: Text(title, style: AppText.titleLarge(ctx))),
              ],
            )
          : Text(title, style: AppText.titleLarge(ctx)),
      content: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 280),
        child: Text(
          message,
          style: AppText.bodyLarge(ctx).copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      actions: [
        TextButton(
          // 模态打开后默认焦点落在「取消」，满足 P0-2 / §2.3 验收项
          autofocus: true,
          onPressed: () => Navigator.pop(ctx, false),
          style: TextButton.styleFrom(
            textStyle: AppText.bodyLarge(ctx),
          ),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: FilledButton.styleFrom(
            backgroundColor: danger ? colorScheme.error : null,
            foregroundColor: danger ? colorScheme.onError : null,
            minimumSize: const Size(0, 48),
            textStyle: AppText.bodyLarge(ctx),
          ),
          child: Text(
            confirmLabel,
            semanticsLabel:
                danger ? '$confirmLabel，${dangerNote ?? '无法撤销'}' : null,
          ),
        ),
      ],
    ),
  );
}
