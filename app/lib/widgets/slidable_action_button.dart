import 'package:flutter/material.dart';

/// 紧凑滑动按钮。
///
/// flutter_slidable 内置的 SlidableAction 在按钮宽度不足时会自动隐藏 label，
/// 网格卡片较窄（每按钮约 30~40dp）时只剩色块，看不出具体操作。
/// 本组件强制以「图标 + 文字」纵向排列，窄区域下也能看清。
/// 构造参数与 SlidableAction 常用参数保持一致，可直接替换。
class SlidableActionButton extends StatelessWidget {
  const SlidableActionButton({
    super.key,
    required this.onPressed,
    required this.backgroundColor,
    this.foregroundColor = Colors.white,
    this.icon,
    this.label,
    this.borderRadius = BorderRadius.zero,
    this.flex = 1,
  });

  /// 与 flutter_slidable 的 SlidableActionCallback 签名一致。
  final void Function(BuildContext context) onPressed;
  final Color backgroundColor;
  final Color foregroundColor;
  final IconData? icon;
  final String? label;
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
        child: InkWell(
          onTap: () => onPressed(context),
          borderRadius: borderRadius,
          child: SizedBox.expand(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, color: foregroundColor, size: 19),
                  const SizedBox(height: 2),
                ],
                if (label != null)
                  Text(
                    label!,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: foregroundColor, fontSize: 11),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
