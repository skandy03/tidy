import 'package:flutter/material.dart';

/// 紧凑滑动按钮。
///
/// flutter_slidable 内置的 SlidableAction 在按钮宽度不足时会自动隐藏 label，
/// 网格卡片较窄时只剩色块，看不出具体操作。本组件强制「图标 + 文字」纵向排列。
///
/// 视觉契约（redesign-vision.md §4.9）：文字 ≥12sp、图标 outlined 20dp、
/// 命中区 ≥48dp、每个动作有自解释语义标签（颜色不得是唯一编码）。
class SlidableActionButton extends StatelessWidget {
  const SlidableActionButton({
    super.key,
    required this.onPressed,
    required this.backgroundColor,
    this.foregroundColor = Colors.white,
    this.icon,
    this.label,
    this.semanticsLabel,
    this.borderRadius = BorderRadius.zero,
    this.flex = 1,
  });

  /// 与 flutter_slidable 的 SlidableActionCallback 签名一致。
  final void Function(BuildContext context) onPressed;
  final Color backgroundColor;
  final Color foregroundColor;
  final IconData? icon;
  final String? label;

  /// 读屏动作名，如「减少数量」「彻底删除，无法撤销」。
  final String? semanticsLabel;
  final BorderRadius borderRadius;
  final int flex;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      flex: flex,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: borderRadius,
        ),
        child: Semantics(
          button: true,
          label: semanticsLabel ?? label,
          child: InkWell(
            onTap: () => onPressed(context),
            borderRadius: borderRadius,
            // 命中区撑满 action pane 高度，且设 48dp 下限（视觉可更窄）。
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: SizedBox.expand(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon != null) ...[
                      Icon(icon, color: foregroundColor, size: 20),
                      const SizedBox(height: 2),
                    ],
                    if (label != null)
                      Text(
                        label!,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        // 11px → 12sp，满足最小可读字号
                        style: TextStyle(color: foregroundColor, fontSize: 12),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
