// G4 详情页专属区块拆分：数量流水卡。
part of '../item_detail_page.dart';

/// 数量流水：仅详情页展示的变更历史区块。
mixin ItemDetailQuantityLog on State<ItemDetailPage> {
  // ==== 宿主 State 私有成员 ====
  Future<List<models.QuantityLog>>? get _quantityLogsFuture;

  Widget _buildQuantityLogSection() {
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('数量流水', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              '记录每次数量增减，便于回顾消耗速度',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: 12),
            FutureBuilder<List<models.QuantityLog>>(
              future: _quantityLogsFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                  );
                }
                final logs = snapshot.data ?? const <models.QuantityLog>[];
                if (logs.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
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
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Text(
                              '${log.delta > 0 ? '+' : ''}${log.delta}',
                              style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w600, color: log.delta > 0
                                    ? Theme.of(context).colorScheme.primary
                                    : Theme.of(context).colorScheme.error),
                            ),
                            const SizedBox(width: 8),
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

  String _formatLogTime(DateTime time) {
    final local = time.toLocal();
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
