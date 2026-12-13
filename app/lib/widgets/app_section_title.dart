import 'package:flutter/material.dart';

import '../theme/app_text.dart';

/// 小节标题统一基准（v1.9.4 I7）。
///
/// 视觉规范：
/// - 字阶 titleMedium，左缩进 4dp；
/// - 首节（first: true）：上 0 / 下 8——页面 ListView padding 已提供上方留白；
/// - 后续节（first: false）：上 8 / 下 8 —— 叠加 M3 Card 默认 4dp margin 后，
///   视觉上下各 12dp，完全对称（旧私有实现只有下 8，导致上 4 / 下 12 不对称）；
/// - 可选 subtitle：bodySmall + onSurfaceVariant，跟在标题下方 2dp（I8 作用域说明用）。
///
/// 全库有卡片的设置类页面统一使用本组件，不再各写私有 _sectionTitle。
class AppSectionTitle extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool first;

  const AppSectionTitle(
    this.title, {
    super.key,
    this.subtitle,
    this.first = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(4, first ? 0 : 8, 4, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          if (subtitle != null && subtitle!.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              subtitle!,
              style: AppText.bodySmall(context).copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
