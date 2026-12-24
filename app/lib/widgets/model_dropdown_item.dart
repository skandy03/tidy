import 'package:flutter/material.dart';

import '../theme/app_text.dart';
import '../theme/app_spacing.dart';

/// 单行模型下拉选项（v1.11.6 批次一 · 改动 1）。
///
/// 纯 UI 抽取，无状态、无业务逻辑——只负责把「模型名 (提供商) + 可选类型角标」
/// 排成 `DropdownMenuItem.child` 可用的**单行**内容。不改提交值（仍由调用方持有
/// 真实 modelId，`DropdownMenuItem.value` 由调用方传入）。
///
/// 视觉规范：
/// - 单行 `模型名 (提供商)`；[provider] 为空时只显示模型名（不渲染括号）；
/// - trailing：类型角标（聊天 / 识图），紧跟文本右侧，可选；
/// - minWidth：菜单项最小宽度（默认 260），与 [TwoLineDropdownItem] 一致，
///   保证超长中文名不至于撑满后挤掉尾标。
///
/// 布局结构沿用 [TwoLineDropdownItem] 已验证可工作的方式
/// （`ConstrainedBox(minWidth) + Row(mainAxisSize.min) + Flexible`），
/// 供 AI 候选链模型下拉与默认模型下拉共用，保证两处样式真正统一
/// （此前候选链是两行、默认模型是裸 Text，两处不一致）。
class ModelDropdownItem extends StatelessWidget {
  final String name;
  final String provider;
  final Widget? trailing;
  final double minWidth;

  const ModelDropdownItem({
    super.key,
    required this.name,
    this.provider = '',
    this.trailing,
    this.minWidth = 260,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final label = provider.isNotEmpty ? '$name ($provider)' : name;
    return ConstrainedBox(
      constraints: BoxConstraints(minWidth: minWidth),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              softWrap: false,
              style: AppText.bodyMedium(context)
                  .copyWith(color: scheme.onSurface),
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: AppSpacing.sm),
            trailing!,
          ],
        ],
      ),
    );
  }
}