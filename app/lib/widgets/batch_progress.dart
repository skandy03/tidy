import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// 批量操作进度 SnackBar。
///
/// 用法：
/// ```dart
/// final progress = showBatchProgress(messenger, label: '删除中', total: items.length);
/// final (ok, failed) = await provider.deleteItems(
///   items, onProgress: (done, total) => progress.value = done);
/// hideBatchProgress(messenger);
/// messenger.showSnackBar(SnackBar(content: Text('...')));
/// ```
ValueNotifier<int> showBatchProgress(
  ScaffoldMessengerState messenger, {
  required String label,
  required int total,
}) {
  final notifier = ValueNotifier<int>(0);
  messenger
    ..clearSnackBars()
    ..showSnackBar(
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
  return notifier;
}

/// 隐藏批量进度 SnackBar 并释放 notifier。
void hideBatchProgress(ScaffoldMessengerState messenger, ValueNotifier<int> notifier) {
  messenger.clearSnackBars();
  notifier.dispose();
}
