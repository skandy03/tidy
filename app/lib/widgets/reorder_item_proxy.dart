import 'package:flutter/material.dart';
import '../theme/app_spacing.dart';

/// ReorderableListView 拖拽代理（v1.9.10 A5 视觉统一）。
///
/// 历史上用 elevation 6 + `Colors.black26` 阴影制造抬升，违反视觉契约
/// 「层级靠色阶、不靠阴影」「不得出现手写黑半透」。改为：
/// - 容器 `surfaceContainerLow` 承托（深浅自适应，不露白底）；
/// - 1dp `outline` 描边提供抬升线索（outlineVariant 对比低，故用 outline）；
/// - elevation / shadowColor 归零。
/// 保留 [animation] 驱动描边淡入，维持拖拽动画手感（行为语义不变）。
///
/// 签名与 ReorderItemProxyDecorator 一致，可直接作 proxyDecorator 传入。
/// 当前 3 个管理页（属性/分类/标签）复用本函数，改此处即统一覆盖。
Widget reorderItemProxy(Widget child, int index, Animation<double> animation) {
  return AnimatedBuilder(
    animation: animation,
    builder: (context, _) {
      final scheme = Theme.of(context).colorScheme;
      return Material(
        elevation: 0,
        shadowColor: Colors.transparent,
        color: scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          side: BorderSide(color: scheme.outline, width: 1),
        ),
        child: child,
      );
    },
    child: child,
  );
}
