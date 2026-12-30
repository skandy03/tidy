import 'package:flutter/material.dart';

import '../theme/app_icon_size.dart';
import '../theme/app_spacing.dart';
import '../theme/app_text.dart';

/// v1.15.0 G17：换签升级引导卡。
///
/// v1.14.0 起安装包改用正式签名（debug → release keystore），
/// ≤v1.13.15 的旧版无法覆盖安装：必须先导出备份 → 卸载 → 重装 → 登录后导入。
/// 只在「连接服务器」页（新装/未配置态）首启时显示，点「知道了」后不再出现。
class UpgradeGuideCard extends StatelessWidget {
  /// 用户点「知道了，不再提示」或右上角关闭时回调。
  final VoidCallback onDismiss;

  const UpgradeGuideCard({super.key, required this.onDismiss});

  /// 迁移清单（四步，顺序即操作顺序）。
  static const List<String> steps = <String>[
    '在旧版「我的 → 数据备份」导出设置备份与家庭快照',
    '卸载旧版（换签后无法覆盖安装，卸载会清掉本机设置）',
    '安装新版，登录同一台服务器',
    '在「数据备份」导入刚才导出的备份',
  ];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey<String>('upgrade-guide-card'),
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.system_update_alt_outlined,
                  size: AppIconSize.sm, color: cs.primary),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  '从旧版本升级过来？',
                  style: AppText.titleSmall(context).copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                tooltip: '不再提示',
                icon: Icon(Icons.close, size: AppIconSize.sm,
                    color: cs.onSurfaceVariant),
                onPressed: onDismiss,
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'v1.14.0 起安装包更换了签名，旧版（v1.13.15 及更早）无法覆盖安装，'
            '需要先导出备份再卸载重装：',
            style: AppText.bodySmall(context),
          ),
          const SizedBox(height: AppSpacing.md),
          for (var i = 0; i < steps.length; i++) ...<Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  width: AppSpacing.lg,
                  height: AppSpacing.lg,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: cs.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '${i + 1}',
                    style: AppText.labelSmall(context).copyWith(
                      color: cs.onPrimaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: Text(steps[i], style: AppText.bodySmall(context))),
              ],
            ),
            if (i != steps.length - 1) const SizedBox(height: AppSpacing.sm),
          ],
          const SizedBox(height: AppSpacing.xs),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: onDismiss,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 48),
                foregroundColor: cs.primary,
              ),
              child: const Text('知道了，不再提示'),
            ),
          ),
        ],
      ),
    );
  }
}
