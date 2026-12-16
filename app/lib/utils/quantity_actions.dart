import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../providers/item_provider.dart';
import '../widgets/error_state_view.dart';

/// v1.8.4 J 组：±1 快捷数量调整的统一入口（反馈收敛，替换 5 页双份实现）。
///
/// - 按下立即给轻触感（不等网络返回，感知优先）；
/// - 成功后 SnackBar「数量 N → M」（时长 1.2s，不打断浏览）；
/// - 减至被服务端自动回收的场景提示「已移入回收站」；
/// - 失败时透出错误（此前 5 页均静默吞掉失败，点了没反应更无法归因）。
///
/// 口径说明：库存 ≤1 的 -1 不进入本函数——各调用点先弹「移至回收站」确认
/// （danger=true 红色主按钮），确认后才走 moveToRecycleBin。
Future<void> quickAdjustQuantity(
  BuildContext context,
  dynamic item, // Item（home_tab 传 dynamic，此处不强转）
  ItemProvider provider, {
  required int delta, // +1 或 -1
}) async {
  HapticFeedback.selectionClick();
  final before = (item.quantity as num?)?.toInt() ?? 0;
  try {
    if (delta > 0) {
      await provider.incrementQuantity(item);
    } else {
      await provider.decrementQuantity(item);
    }
    if (!context.mounted) return;
    if (delta < 0 && before <= 1) {
      // 服务端原子语义：减至 0 自动移入垃圾桶并重置为 1
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已移入回收站，可在回收站找回')),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('数量 $before → ${before + delta}'),
        duration: const Duration(milliseconds: 1200),
      ),
    );
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyErrorDetail(e.toString()))),
      );
    }
  }
}
