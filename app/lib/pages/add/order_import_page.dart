import 'package:flutter/material.dart';

import '../../theme/app_spacing.dart';
import '../../theme/app_text.dart';

/// 订单导入主页（v1.7.15 E2）：双通道入口 + 使用指引。
///
/// 定稿决策（计划文档 §E / 决策记录 8~10 条）：
/// - 全通用、零平台预设：页面不出现任何电商/购物平台名称；
/// - 教程从不自动弹：仅底部「使用指引」手动入口；
/// - 双通道：截图 AI 提取（E3）/ CSV·Excel 通用列映射（E4），
///   两通道汇合到批量预览确认页（E5），AI/文件输出永远是草稿，人确认才入库。
class OrderImportPage extends StatefulWidget {
  const OrderImportPage({super.key});

  @override
  State<OrderImportPage> createState() => _OrderImportPageState();
}

class _OrderImportPageState extends State<OrderImportPage> {
  @override
  Widget build(BuildContext context) {
    // 页内彩色 ≤3 契约：截图通道 tertiary（AI 同源），文件通道 primary。
    final tertiary = Theme.of(context).colorScheme.tertiary;
    final primary = Theme.of(context).colorScheme.primary;

    return Scaffold(
      appBar: AppBar(title: const Text('订单导入')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          children: [
            Text(
              '从订单截图或导出文件批量生成物品草稿，确认后才入库',
              style: AppText.bodyMedium(context).copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            _buildChannelCard(
              icon: Icons.photo_outlined,
              title: '截图 AI 提取',
              description: '选订单截图，AI 读出品名、数量、价格、日期',
              accentColor: tertiary,
              onTap: _pickScreenshots,
            ),
            const SizedBox(height: AppSpacing.md),
            _buildChannelCard(
              icon: Icons.table_view_outlined,
              title: '导入 CSV / Excel',
              description: '导出文件手动映射列，同格式下次自动映射',
              accentColor: primary,
              onTap: _pickCsv,
            ),
            const SizedBox(height: AppSpacing.xl),
            // 使用指引：唯一入口，从不自动弹（决策记录第 10 条）。
            Center(
              child: TextButton.icon(
                onPressed: _showGuideSheet,
                icon: const Icon(Icons.help_outline, size: 18),
                label: const Text('使用指引'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 通道卡：与添加页入口卡同款视觉（身份色图标块 + 标题/描述 + 右箭头），
  /// 直接按 E1 收紧后的规格（lg 内边距 + 56px 图标块）。
  Widget _buildChannelCard({
    required IconData icon,
    required String title,
    required String description,
    required Color accentColor,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: const BorderRadius.all(Radius.circular(16)),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.all(Radius.circular(16)),
          color: Theme.of(context).colorScheme.surface,
        ),
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Row(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: 0.12),
                borderRadius: const BorderRadius.all(Radius.circular(16)),
              ),
              child: Icon(icon, size: 28, color: accentColor),
            ),
            const SizedBox(width: AppSpacing.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppText.titleMedium(context)),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    description,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.bodyMedium(context).copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.arrow_forward_ios_outlined,
              size: 18,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }

  /// 通道 1 入口（E3 施工）：多选截图 → 逐张 AI 提取 → 批量预览页。
  void _pickScreenshots() {
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('截图提取通道接入中')));
  }

  /// 通道 2 入口（E4 施工）：选文件 → 列映射 → 批量预览页。
  void _pickCsv() {
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('文件导入通道接入中')));
  }

  /// 使用指引底部弹层：两段通用指引，不点名任何平台。
  void _showGuideSheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        final body = AppText.bodyMedium(sheetContext);
        final hint = AppText.bodyMedium(sheetContext).copyWith(
          color: Theme.of(sheetContext).colorScheme.onSurfaceVariant,
        );
        final title = AppText.titleMedium(sheetContext);
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.lg,
            ),
            children: [
              Text('订单文件哪里来', style: title),
              const SizedBox(height: AppSpacing.sm),
              Text(
                '各电商 / 购物 App 或网页端的个人中心一般有「订单导出」'
                '「个人信息导出」功能，导出得到 CSV 或 Excel 文件后，'
                '回到本页选「导入 CSV / Excel」。有的平台不支持自助导出，'
                '可联系客服申请。订单量大、想一次性迁几十上百条记录时走这条路。',
                style: body,
              ),
              const SizedBox(height: AppSpacing.lg),
              Text('截图怎么截', style: title),
              const SizedBox(height: AppSpacing.sm),
              Text(
                '打开任意购物 App 的订单列表页，把页面截图（一页一图，'
                '长图也可以）。回到本页选「截图 AI 提取」，AI 会读出截图里的'
                '品名、数量、价格、日期，生成物品草稿。只有几条订单、'
                '懒得导出文件时走这条路最快。',
                style: body,
              ),
              const SizedBox(height: AppSpacing.md),
              Text('两个通道的结果都只是草稿，逐行确认后才写入库存。', style: hint),
            ],
          ),
        );
      },
    );
  }
}
