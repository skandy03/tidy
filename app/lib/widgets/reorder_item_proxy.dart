import 'package:flutter/material.dart';

/// ReorderableListView 拖拽代理：透明 Material + 阴影。
///
/// Flutter 默认代理把被拖条目包进一层不透明白色 Material(elevation)，
/// 条目内部的透明留白（如卡片底部的 Padding）会露出白底，
/// 表现为"拖动时条目下方多出一条白色"（真机实测）。
/// 透明 Material 只保留阴影，不垫白底。
///
/// 签名与 ReorderItemProxyDecorator 一致，可直接作 proxyDecorator 传入。
Widget reorderItemProxy(Widget child, int index, Animation<double> animation) {
  return AnimatedBuilder(
    animation: animation,
    builder: (context, _) => Material(
      elevation: 6.0 * Curves.easeInOut.transform(animation.value),
      color: Colors.transparent,
      shadowColor: Colors.black26,
      child: child,
    ),
    child: child,
  );
}
