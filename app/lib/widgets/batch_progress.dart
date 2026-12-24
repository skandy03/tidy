import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../theme/app_spacing.dart';

/// 批量操作进度句柄。
///
/// 统一两种展示模式（视觉契约 redesign-vision.md §4.7）：
/// - **total > 3**：顶部线性进度（Overlay 承载，不遮挡列表），带计数与「取消」；
/// - **total ≤ 3**：轻量 SnackBar，沿用旧行为，无取消按钮。
///
/// 取消语义：[cancel] 只置位标志；真正的中断由调用方把 [shouldContinue]
/// 传给 provider 批量方法（deleteItems/moveItems），循环内每个物品前检查。
/// 已完成的物品不受影响，结束后的汇总 SnackBar 会体现部分完成数。
class BatchProgressHandle {
  BatchProgressHandle._(
    this.done,
    void Function() onDismiss,
  ) : _onDismiss = onDismiss;

  /// 已完成数。旧调用点兼容写法：`progress.update(d)` 或 `progress.done.value = d`。
  final ValueNotifier<int> done;

  final ValueNotifier<bool> _cancelled = ValueNotifier<bool>(false);
  bool get isCancelled => _cancelled.value;
  bool Function() get shouldContinue => () => !_cancelled.value;

  /// SnackBar 模式的关闭句柄（overlay 模式为 null）。
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _snackController;
  void Function() _onDismiss;
  bool _dismissed = false;
  bool _notifiersDisposed = false;

  /// 更新已完成数。
  void update(int value) => done.value = value;

  /// 请求取消剩余物品的处理。
  void cancel() => _cancelled.value = true;

  /// 收起进度 UI。幂等，可安全重复调用。
  ///
  /// overlay 模式：立即移除并释放 notifier；
  /// SnackBar 模式：发起关闭（有退出动画），notifier 在动画结束后释放。
  void dismiss() {
    if (_dismissed) return;
    _dismissed = true;
    _onDismiss();
    if (_snackController == null) {
      _disposeNotifiers();
    }
  }

  void _disposeNotifiers() {
    if (_notifiersDisposed) return;
    _notifiersDisposed = true;
    _cancelled.dispose();
    done.dispose();
  }
}

final Map<BatchProgressHandle, OverlayEntry> _overlayEntries = {};

/// 批量操作进度。
///
/// 用法：
/// ```dart
/// final progress = showBatchProgress(context, label: '删除中', total: items.length);
/// final (ok, failed) = await provider.deleteItems(
///   items,
///   onProgress: (done, total) => progress.update(done),
///   shouldContinue: progress.shouldContinue,
/// );
/// progress.dismiss();
/// messenger.showSnackBar(SnackBar(content: Text('已删除 $ok 个')));
/// ```
/// 注意：传页面 State 自身的 [context]（确认弹窗 pop 后仍有效）；
/// 句柄必须在 await 前取好。
BatchProgressHandle showBatchProgress(
  BuildContext context, {
  required String label,
  required int total,
}) {
  final handle = BatchProgressHandle._(ValueNotifier<int>(0), () {});

  if (total > 3) {
    // 顶部线性进度：挂 root Overlay，浮在 AppBar 之上，不遮挡列表
    final overlay = Overlay.of(context, rootOverlay: true);
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: _BatchTopProgress(
          handle: handle,
          label: label,
          total: total,
        ),
      ),
    );
    overlay.insert(entry);
    _overlayEntries[handle] = entry;
    handle._onDismiss = () {
      final e = _overlayEntries.remove(handle);
      if (e != null && e.mounted) e.remove();
    };
  } else {
    final messenger = ScaffoldMessenger.of(context);
    final controller = messenger.showSnackBar(
      SnackBar(
        duration: const Duration(minutes: 5),
        content: ValueListenableBuilder<int>(
          valueListenable: handle.done,
          builder: (_, d, __) => Row(
            children: [
              const SizedBox(
                width: AppSpacing.lg,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(
                  total > 0
                      ? '$label ${d > total ? total : d}/$total'
                      : '$label…',
                ),
              ),
            ],
          ),
        ),
      ),
    );
    handle._snackController = controller;
    handle._onDismiss = () {
      // 对已自动关闭的 SnackBar 再调 close 是无害 no-op（内部有动画状态守卫）
      controller.close();
    };
    // 退出动画期间 builder 仍在监听，必须等 closed 再释放 notifier
    controller.closed.then((_) => handle._disposeNotifiers());
  }
  return handle;
}

/// 顶部线性进度条（§4.7：轨道 4dp 底 L2、指示条 primary、计数 bodySmall、
/// 取消 TextButton onSurfaceVariant；弹层允许 elevation 1-2）。
class _BatchTopProgress extends StatelessWidget {
  const _BatchTopProgress({
    required this.handle,
    required this.label,
    required this.total,
  });

  final BatchProgressHandle handle;
  final String label;
  final int total;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      bottom: false,
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.only(top: AppSpacing.sm, left: AppSpacing.lg, right: AppSpacing.lg),
          child: Material(
            color: scheme.surface,
            elevation: 2,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 4, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // 轨道 4dp，L2 底由 trackColor 承担
                        ValueListenableBuilder<bool>(
                          valueListenable: handle._cancelled,
                          builder: (_, cancelled, __) =>
                              ValueListenableBuilder<int>(
                            valueListenable: handle.done,
                            builder: (_, d, ___) {
                              final clamped = d.clamp(0, total);
                              return ClipRRect(
                                borderRadius: BorderRadius.circular(AppRadius.xxs),
                                child: LinearProgressIndicator(
                                  value: total > 0 ? clamped / total : null,
                                  minHeight: 4,
                                  backgroundColor: scheme.surfaceContainerLow,
                                  valueColor:
                                      AlwaysStoppedAnimation<Color>(scheme.primary),
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 6),
                        ValueListenableBuilder<bool>(
                          valueListenable: handle._cancelled,
                          builder: (_, cancelled, __) =>
                              ValueListenableBuilder<int>(
                            valueListenable: handle.done,
                            builder: (_, d, ___) => Text(
                              cancelled
                                  ? '$label 已取消（${d.clamp(0, total)}/$total 件已完成）'
                                  : '$label ${d.clamp(0, total)}/$total 件',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  ValueListenableBuilder<bool>(
                    valueListenable: handle._cancelled,
                    builder: (_, cancelled, __) => TextButton(
                      onPressed: cancelled ? null : handle.cancel,
                      style: TextButton.styleFrom(
                        foregroundColor: scheme.onSurfaceVariant,
                        visualDensity: VisualDensity.compact,
                        minimumSize: const Size(64, 48),
                      ),
                      child: Text(cancelled ? '已取消' : '取消'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
