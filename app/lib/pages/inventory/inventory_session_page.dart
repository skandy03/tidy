import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../providers/house_provider.dart';
import '../../providers/inventory_provider.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_text.dart';
import '../../theme/status_vocabulary.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/error_state_view.dart';
import 'inventory_check_page.dart';

/// v1.11.0 C2：盘点任务进度 + 差异报告页（含与同空间上次快照对比）。
class InventorySessionPage extends StatefulWidget {
  final String sessionId;
  const InventorySessionPage({super.key, required this.sessionId});

  @override
  State<InventorySessionPage> createState() => _InventorySessionPageState();
}

class _InventorySessionPageState extends State<InventorySessionPage> {
  InventorySessionDiff? _diff;
  bool _loading = true;
  String? _error;

  String get _houseId =>
      context.read<HouseProvider>().currentHouse?.id ?? '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final provider = context.read<InventoryProvider>();
      await provider.loadMyAssignments(_houseId);
      final diff = await provider.sessionDiff(_houseId, widget.sessionId);
      if (mounted) setState(() => _diff = diff);
    } catch (e) {
      // v1.11.8 F1：整页错误态 detail 也走友好化
      if (mounted) setState(() => _error = friendlyErrorDetail(e.toString()));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _dateStr(DateTime? d) {
    if (d == null) return '—';
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  Future<void> _close() async {
    final confirmed = await showActionConfirmDialog(
      context: context,
      title: '关闭盘点任务',
      message: '关闭后成员不能再勾选，任务作为本次快照存档。',
      confirmLabel: '关闭任务',
      danger: true,
    );
    if (confirmed != true || !mounted) return;
    setState(() => _loading = true);
    try {
      await context.read<InventoryProvider>().closeSession(_houseId, widget.sessionId);
      if (mounted) await _load();
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyErrorDetail(e.toString()))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_diff?.session.title ?? '盘点任务'),
        actions: [
          if (_diff?.session.isActive == true &&
              context.read<HouseProvider>().canEdit)
            IconButton(
              tooltip: '关闭任务',
              onPressed: _close,
              icon: const Icon(Icons.flag_outlined),
            ),
        ],
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return ErrorStateView(message: '盘点详情加载失败', detail: _error, onRetry: _load);
    }
    final diff = _diff!;
    final mine = context
        .read<InventoryProvider>()
        .myAssignments
        .where((a) => a.sessionId == diff.session.id)
        .toList();
    return RefreshIndicator(
      onRefresh: _load,
      // v1.13.14 第 6 项：分派卡与差异明细改懒加载（此前一次性构造全部行）
      child: Builder(builder: (context) {
        final mineCount = mine.isEmpty ? 1 : mine.length;
        final rowCount = 4 + mineCount + 3 + diff.rows.length;
        return ListView.builder(
          padding: const EdgeInsets.all(AppSpacing.lg),
          itemCount: rowCount,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // v1.15.0 V7：状态文案取自词表
                      Text(diff.session.isActive
                          ? StatusVocabulary.counting.label
                          : '已完成',
                          style: AppText.titleLarge(context)),
                      const SizedBox(height: AppSpacing.xs),
                      Text('盘点截止：${_dateStr(diff.session.dueDate)}'),
                      if (diff.previousSessionTitle != null) ...[
                        const SizedBox(height: AppSpacing.xs),
                        Text('上次盘点：${diff.previousSessionTitle}（${_dateStr(diff.previousClosedAt)}）'),
                      ] else ...[
                        // v1.13.15 G10：普通文本行，不再塞进 height: xs 的 SizedBox 被裁切
                        const SizedBox(height: AppSpacing.xs),
                        Text('首次盘点（无上次快照可比）'),
                      ],
                      const SizedBox(height: AppSpacing.md),
                      Row(
                        children: [
                          _statChip(context, '在位 ${diff.found}', Theme.of(context).colorScheme.primaryContainer),
                          const SizedBox(width: AppSpacing.sm),
                          _statChip(context, '缺失 ${diff.missing}', Theme.of(context).colorScheme.errorContainer),
                          const SizedBox(width: AppSpacing.sm),
                          _statChip(context, '跳过 ${diff.skipped}', Theme.of(context).colorScheme.surfaceContainerHighest),
                          const SizedBox(width: AppSpacing.sm),
                          _statChip(context, '共 ${diff.total}', Theme.of(context).colorScheme.surfaceContainerLow),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }
            if (index == 1) return const SizedBox(height: AppSpacing.lg);
            if (index == 2) {
              return Text('我的分派', style: AppText.titleMedium(context));
            }
            if (index == 3) return const SizedBox(height: AppSpacing.sm);
            if (index < 4 + mineCount) {
              if (mine.isEmpty) {
                return const EmptyStateView(
                  icon: Icons.task_outlined,
                  title: '本任务没有指派给你',
                  compact: true,
                  expand: false,
                );
              }
              final a = mine[index - 4];
              return Card(
                margin: const EdgeInsets.only(bottom: AppSpacing.sm),
                key: ValueKey('inv-mine-${a.id}'),
                child: ListTile(
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => InventoryCheckPage(
                          assignmentId: a.id),
                    ),
                  ),
                  title: Text('${a.foundCount + a.missingCount + a.skippedCount} / ${a.totalCount} 件已处理'),
                  // v1.15.0 V7：状态文案取自词表
                  subtitle: Text(a.isDone
                      ? '已完成'
                      : '${StatusVocabulary.counting.label} · 在位 ${a.foundCount} · 缺失 ${a.missingCount}'),
                  trailing: const Icon(Icons.chevron_right_outlined),
                ),
              );
            }
            if (index == 4 + mineCount) {
              return const SizedBox(height: AppSpacing.lg);
            }
            if (index == 4 + mineCount + 1) {
              return Text('差异明细', style: AppText.titleMedium(context));
            }
            if (index == 4 + mineCount + 2) {
              return const SizedBox(height: AppSpacing.sm);
            }
            final row = diff.rows[index - (4 + mineCount + 3)];
            return KeyedSubtree(
              key: ValueKey('inv-diff-${row.itemId}'),
              child: _DiffRowTile(row: row),
            );
          },
        );
      }),
    );
  }

  Widget _statChip(BuildContext context, String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 4),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Text(label, style: AppText.bodySmall(context)),
    );
  }
}

class _DiffRowTile extends StatelessWidget {
  final InventoryDiffRow row;
  const _DiffRowTile({required this.row});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final resultLabel = switch (row.result) {
      'present' => '在位',
      'missing' => '缺失',
      'skipped' => '跳过',
      _ => '未检查',
    };
    final resultColor = switch (row.result) {
      'present' => scheme.primary,
      'missing' => scheme.error,
      'skipped' => AppColors.of(context).warning,
      _ => scheme.onSurfaceVariant,
    };
    final title = row.deleted
        ? '${row.name}（原物品已删除）'
        : row.name;
    return Card(
      child: ListTile(
        dense: true,
        title: Text(title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.bodyMedium(context).copyWith(
                color: row.deleted
                    ? Theme.of(context).colorScheme.onSurfaceVariant
                    : null)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // v1.11.8 N-P3-3：height:2 off-grid → AppSpacing.xs。
            const SizedBox(height: AppSpacing.xs),
            if (row.onLoan && row.borrowerName != null)
              Text('在 ${row.borrowerName} 那里（借出中，不计缺失）'),
            // v1.13.13 第 8 项：差异行展示本次核验人
            if (row.checkedByName != null && row.checkedByName!.isNotEmpty)
              Text('核验：${row.checkedByName}'),
            if (row.lastSeenResult != null)
              Text('上次：${row.lastSeenResult} · ${row.lastSeenAt != null ? '${row.lastSeenAt!.month}月${row.lastSeenAt!.day}日' : '—'}'),
          ],
        ),
        trailing: Container(
          padding:
              const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 4),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          child: Text(resultLabel,
              style: AppText.bodySmall(context).copyWith(color: resultColor)),
        ),
      ),
    );
  }
}
