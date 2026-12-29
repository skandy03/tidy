import 'package:flutter/material.dart';

import '../theme/app_icon_size.dart';

/// 浅圆底图标钮（v1.8.3 D：统一层级页等处的裸 IconButton 观感）。
///
/// - 视觉：36dp 圆形底（surfaceContainerLow）+ AppIconSize.md（20dp）图标；
/// - 命中：v1.14.2 R15 补 min 48×48dp 约束，视觉不变、手指不再点空。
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
      // v1.14.2 R15：视觉圆底保持 36dp，命中区经 ConstrainedBox 扩到 48dp
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        child: Center(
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
              child: Icon(icon, size: AppIconSize.md, color: cs.onSurfaceVariant),
            ),
          ),
        ),
      ),
    );
  }
}
