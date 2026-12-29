// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

import '../theme/app_icon_size.dart';
import '../theme/app_spacing.dart';
import '../theme/app_text.dart';

/// 物品详情页区块卡头（v1.14.3 R23⑤）：「周期维护」与「附件」共用，
/// 统一图标尺寸、间距、标题字阶与 trailing 布局；不承载任何保存/上传逻辑。
class SectionCardHeader extends StatelessWidget {
  final IconData icon;
  final String title;
  final Color? iconColor;
  final Widget? trailing;

  const SectionCardHeader({
    super.key,
    required this.icon,
    required this.title,
    this.iconColor,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: AppIconSize.md, color: iconColor),
        const SizedBox(width: AppSpacing.sm),
        Expanded(child: Text(title, style: AppText.titleMedium(context))),
        ?trailing,
      ],
    );
  }
}
