import 'package:flutter/material.dart';

/// 浅圆底图标钮（v1.8.3 D：统一层级页等处的裸 IconButton 观感）。
///
/// - 视觉：36dp 圆形底（surfaceContainerLow）+ 22px 图标；
/// - 命中：外层 IconButton 保持 48dp 触达，透明叠加不额外占视觉空间。
/// - 深浅两态自动适配（取 colorScheme token，无硬编码色）。
class IconRoundButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  const IconRoundButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        customBorder: const CircleBorder(),
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 22, color: cs.onSurfaceVariant),
        ),
      ),
    );
  }
}
