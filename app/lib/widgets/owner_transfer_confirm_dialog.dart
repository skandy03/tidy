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
      // v1.11.8 N6：防抖——verify await 期间主按钮可连点重复提交，
      // 加提交中标记（按钮禁用 + 显示进度），onSubmitted 也走同一闸。
      var submitting = false;
      return StatefulBuilder(
        builder: (ctx, setState) {
          Future<void> doSubmit() async {
            if (submitting) return;
            final password = controller.text;
            if (password.trim().isEmpty) {
              setState(() => error = '请输入登录密码');
              return;
            }
            setState(() {
              error = null;
              submitting = true;
            });
            String? err;
            try {
              err = await verify(password);
            } catch (e) {
              err = friendlyErrorDetail(e.toString());
            }
            if (err == null) {
              if (ctx.mounted) Navigator.pop(ctx, true);
            } else {
              if (ctx.mounted) {
                setState(() {
                  error = err;
                  submitting = false;
                });
              }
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
                  // v1.14.0 F3-B3.1：可见后果清单，避免只说一句「失去权限」
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    '• 立即降为让位前角色，失去屋主管理与删除权限\n'
                    '• 当前登录凭证失效，需重新登录\n'
                    '• 不可自行撤销，需新屋主再次转移回来',
                    style: AppText.bodySmall(ctx).copyWith(color: Theme.of(ctx).colorScheme.error),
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
              // v1.14.0 F3-B3.1：提交中锁取消，防止密码校验途中关闭弹窗造成状态歧义
              TextButton(
                onPressed: submitting ? null : () => Navigator.pop(ctx, false),
                child: const Text('取消'),
              ),
              // v1.11.8 N6：主按钮补 danger 语义标签——读屏要能听出
              // 「确认转移」意味着失去管理权限且不可撤销。
              Semantics(
                button: true,
                label: '确认转移屋主给$targetName，转移后将失去管理权限且不可撤销',
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: Theme.of(ctx).colorScheme.error,
                    foregroundColor: Theme.of(ctx).colorScheme.onError,
                    minimumSize: const Size(0, 48),
                  ),
                  onPressed: submitting ? null : doSubmit,
                  child: submitting
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('确认转移'),
                ),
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
