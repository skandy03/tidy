import 'package:flutter/material.dart';

import '../theme/app_text.dart';
import '../theme/app_spacing.dart';
import 'error_state_view.dart';

/// v1.9.1：屋主转移的登录密码二次确认弹窗。
///
/// - 密文输入框、默认焦点在密码框、danger 红色主按钮（仿 danger_confirm_dialog 风格）
/// - [verify] 传入用户输入的密码，返回 null 表示校验通过（弹窗关闭）；
///   返回字符串表示错误（弹窗保持、就地显示错误文案，可重试）
/// - 密码只在内存比对：controller 在弹窗关闭时 dispose，不缓存、不写日志
/// - 返回 true=转移成功、false/null=取消
Future<bool?> showOwnerTransferConfirmDialog({
  required BuildContext context,
  required String targetName,
  required Future<String?> Function(String password) verify,
}) async {
  final controller = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) {
      String? error;
      return StatefulBuilder(
        builder: (ctx, setState) {
          Future<void> doSubmit() async {
            final password = controller.text;
            if (password.trim().isEmpty) {
              setState(() => error = '请输入登录密码');
              return;
            }
            setState(() => error = null);
            String? err;
            try {
              err = await verify(password);
            } catch (e) {
              err = friendlyErrorDetail(e.toString());
            }
            if (err == null) {
              if (ctx.mounted) Navigator.pop(ctx, true);
            } else {
              setState(() => error = err);
            }
          }

          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
            title: Text('转移屋主给「$targetName」', style: AppText.titleLarge(ctx)),
            content: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 280),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '转移后你将立即失去管理权限并需要重新登录。请输入你的登录密码确认这是本人操作：',
                    style: AppText.bodyMedium(ctx).copyWith(color: Theme.of(ctx).colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  TextField(
                    controller: controller,
                    obscureText: true,
                    autofocus: true,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: '登录密码',
                      prefixIcon: const Icon(Icons.lock_outline),
                      errorText: error,
                      border: const OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => doSubmit(),
                  ),
                ],
              ),
            ),
            actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(ctx).colorScheme.error,
                  foregroundColor: Theme.of(ctx).colorScheme.onError,
                  minimumSize: const Size(0, 48),
                ),
                onPressed: doSubmit,
                child: const Text('确认转移'),
              ),
            ],
          );
        },
      );
    },
  );
  controller.dispose();
  return ok;
}
