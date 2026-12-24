import 'package:flutter/material.dart';

import '../theme/app_text.dart';
import '../theme/app_spacing.dart';

/// 两行下拉选项（v1.11.4 §八）。
///
/// 纯 UI 抽取，无状态、无业务逻辑——只负责把「主标题 + 副标题 + 可选尾标」
/// 排成 `DropdownMenuItem.child` 可用的两行内容，不改提交值（仍由调用方
/// 持有 modelId / providerId 等真实标识）。
///
/// 视觉规范：
/// - title：主标题，最多 2 行（bodyMedium，onSurface）；
/// - subtitle：副标题，1 行（bodySmall，onSurfaceVariant），可选；
/// - trailing：尾标（如类型角标），紧跟副标题右侧，可选；
/// - minWidth：菜单项最小宽度（默认 260；provider 下拉用 240），
///   保证超长中文名不至于撑满后挤掉尾标。
///
/// 供候选链模型下拉、家庭 provider 下拉复用。
class TwoLineDropdownItem extends StatelessWidget {
  final String title;
  final String subtitle;
  final Widget? trailing;
  final double minWidth;
  final String? tooltip;

  const TwoLineDropdownItem({
    super.key,
    required this.title,
    this.subtitle = '',
    this.trailing,
    this.minWidth = 260,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                softWrap: true,
                style: AppText.bodyMedium(context)
                    .copyWith(color: scheme.onSurface),
              ),
              if (subtitle.isNotEmpty)
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  softWrap: false,
                  style: AppText.bodySmall(context)
                      .copyWith(color: scheme.onSurfaceVariant),
                ),
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: AppSpacing.sm),
          trailing!,
        ],
      ],
    );

    return ConstrainedBox(
      constraints: BoxConstraints(minWidth: minWidth),
      child: tooltip == null
          ? content
          : Tooltip(message: tooltip!, child: content),
    );
  }
}
