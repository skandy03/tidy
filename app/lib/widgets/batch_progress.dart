import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// 每个正在进行的批量进度对应的 SnackBar 句柄。
/// 不再用 clearSnackBars() 清空队列——那会误删刚刚的校验失败等无关消息（§4.2）。
final Map<ValueNotifier<int>, ScaffoldFeatureController<SnackBar, SnackBarClosedReason>>
    _progressBars = {};

/// 批量操作进度 SnackBar（≤3 件轻量场景沿用）。
///
/// 用法：
/// ```dart
/// final progress = showBatchProgress(messenger, label: '删除中', total: items.length);
/// final (ok, failed) = await provider.deleteItems(
///   items, onProgress: (done, total) => progress.value = done);
/// hideBatchProgress(messenger, progress);
/// messenger.showSnackBar(SnackBar(content: Text('...')));
/// ```
/// 函数签名保持不变（调用点共 6 处，无需改动）。
ValueNotifier<int> showBatchProgress(
  ScaffoldMessengerState messenger, {
  required String label,
  required int total,
}) {
  final notifier = ValueNotifier<int>(0);
  final controller = messenger.showSnackBar(
    SnackBar(
      duration: const Duration(minutes: 5),
      content: ValueListenableBuilder<int>(
        valueListenable: notifier,
        builder: (_, done, __) => Row(
          children: [
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                total > 0 ? '$label ${done > total ? total : done}/$total' : '$label…',
              ),
            ),
          ],
        ),
      ),
    ),
  );
  _progressBars[notifier] = controller;
  // SnackBar 自动关闭（5 分钟超时/被顶掉）时回收句柄；主动 hide 的会先
  // remove，这里 identical 判断拿不到就跳过，避免二次 dispose。
  controller.closed.then((_) {
    if (identical(_progressBars[notifier], controller)) {
      _progressBars.remove(notifier);
      notifier.dispose();
    }
  });
  return notifier;
}

/// 只关闭本条进度 SnackBar 并释放 notifier。
void hideBatchProgress(ScaffoldMessengerState messenger, ValueNotifier<int> notifier) {
  final controller = _progressBars.remove(notifier);
  if (controller != null) {
    // 对已自动关闭的 SnackBar 再调 close 是无害 no-op（内部有动画状态守卫）
    controller.close();
    notifier.dispose();
  }
}
