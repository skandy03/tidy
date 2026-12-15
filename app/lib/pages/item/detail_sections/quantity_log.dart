// G4 详情页专属区块拆分：数量流水卡。
part of '../item_detail_page.dart';

/// 数量流水：仅详情页展示的变更历史区块。
mixin ItemDetailQuantityLog on State<ItemDetailPage> {
  // ==== 宿主 State 私有成员 ====
  Future<List<models.QuantityLog>>? get _quantityLogsFuture;

  Widget _buildQuantityLogSection() {
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
      ),
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('数量流水', style: Theme.of(context).textTheme.titleMedium),
                const Spacer(),
                // 「使用+1」下沉详情页（U1）：待耗价值页滑动动作统一后，
                // 使用次数记录入口收敛到这里，仅对绑定了「使用次数」属性的物品显示。
                _buildUsageIncrementButton(),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '记录每次数量增减，便于回顾消耗速度',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: AppSpacing.md),
            FutureBuilder<List<models.QuantityLog>>(
              future: _quantityLogsFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
                    child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                  );
                }
                final logs = snapshot.data ?? const <models.QuantityLog>[];
                if (logs.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                    child: Text(
                      '暂无数量变动记录，在列表或详情里加减数量后会出现在这里',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                  );
                }
                return Column(
                  children: [
                    for (final log in logs.take(10))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                        child: Row(
                          children: [
                            Text(
                              '${log.delta > 0 ? '+' : ''}${log.delta}',
                              style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w600, color: log.delta > 0
                                    ? Theme.of(context).colorScheme.primary
                                    : Theme.of(context).colorScheme.error),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Text(
                                '${_formatLogTime(log.createdAt)} · 余 ${log.after} · '
                                '${_quantitySourceLabels[log.source] ?? log.source}',
                                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                                    ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  /// 仅当物品分类绑定了「使用次数」属性时显示按钮。
  Widget _buildUsageIncrementButton() {
    return FutureBuilder<bool>(
      future: _hasUsageCountAttribute(),
      builder: (context, snapshot) {
        if (snapshot.data != true) return const SizedBox.shrink();
        return TextButton.icon(
          onPressed: _incrementUsageCount,
          icon: const Icon(Icons.touch_app_outlined, size: 18),
          label: const Text('使用+1'),
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
          ),
        );
      },
    );
  }

  Future<bool> _hasUsageCountAttribute() async {
    try {
      final attributeProvider = context.read<AttributeProvider>();
      if (attributeProvider.attributes.isEmpty) {
        await attributeProvider.loadAttributes();
      }
      final usageAttr = attributeProvider.attributes
          .where((a) => a.name == '使用次数')
          .firstOrNull;
      if (usageAttr == null || usageAttr.id.isEmpty) return false;
      final categoryId = widget.item.categoryId;
      if (categoryId == null) return false;
      final bound = await attributeProvider.getAttributesForCategory(categoryId);
      return bound.any((a) => a.id == usageAttr.id);
    } catch (_) {
      return false;
    }
  }

  Future<void> _incrementUsageCount() async {
    try {
      final attributeProvider = context.read<AttributeProvider>();
      final itemProvider = context.read<ItemProvider>();
      if (attributeProvider.attributes.isEmpty) {
        await attributeProvider.loadAttributes();
      }
      final usageAttr = attributeProvider.attributes
          .where((a) => a.name == '使用次数')
          .firstOrNull;
      if (usageAttr == null || usageAttr.id.isEmpty) return;

      final attrs = await itemProvider.getItemAttributes(widget.item.id);
      final currentValue =
          int.tryParse(attrs[usageAttr.id] ?? '') ?? 0;
      await itemProvider.setItemAttributeValue(
        widget.item.id,
        usageAttr.id,
        (currentValue + 1).toString(),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已记录使用，当前 ${currentValue + 1} 次')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('记录失败，请稍后重试')),
        );
      }
    }
  }

  String _formatLogTime(DateTime time) {    final local = time.toLocal();
    final now = DateTime.now();
    if (local.year == now.year &&
        local.month == now.month &&
        local.day == now.day) {
      return '今天 ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
    }
    return '${local.month}/${local.day} ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }
}

// 原 State 静态常量，随迁为顶层常量（调用方在本文件内）
const _quantitySourceLabels = {
    'manual': '手动',
    'barcode': '扫码',
    'ai': 'AI',
    'import': '导入',
  };
