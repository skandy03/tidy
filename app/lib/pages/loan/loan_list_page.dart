import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../providers/house_provider.dart';
import '../../providers/loan_provider.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_text.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/brand_motif.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/filter_chip.dart';
import 'loan_create_sheet.dart';
import 'loan_detail_page.dart';

/// v1.11.0 C2：借出归还列表页（§4.1 入口「借出归还」）。
///
/// 显示当前家庭借出主单；FAB 创建借出（家庭成员 / 外部借用人）。
class LoanListPage extends StatefulWidget {
  const LoanListPage({super.key});

  @override
  State<LoanListPage> createState() => _LoanListPageState();
}

class _LoanListPageState extends State<LoanListPage> {
  bool _showAll = false;

  String get _houseId =>
      context.read<HouseProvider>().currentHouse?.id ?? '';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('借出归还')),
      // v1.14.2 G9：查看角色不显示必报 403 的「借出」假入口
      floatingActionButton: context.watch<HouseProvider>().canEdit
          ? FloatingActionButton.extended(
              onPressed: () => _openCreateSheet(context),
              icon: const Icon(Icons.add),
              label: const Text('借出'),
            )
          : null,
      body: Consumer<LoanProvider>(
        builder: (context, provider, _) {
          final loans = _showAll
              ? provider.loans
              : provider.loans.where((l) => l.isActive).toList();
          return Column(
            children: [
              _buildFilterBar(context, provider),
              Expanded(child: _buildBody(context, provider, loans)),
            ],
          );
        },
      ),
    );
  }

  Widget _buildFilterBar(BuildContext context, LoanProvider provider) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.gutter, AppSpacing.md, AppSpacing.gutter, AppSpacing.sm),
      child: Row(
        children: [
          AppFilterChip(
            label: '进行中 (${provider.loans.where((l) => l.isActive).length})',
            selected: !_showAll,
            onTap: () => setState(() => _showAll = false),
          ),
          const SizedBox(width: AppSpacing.sm),
          AppFilterChip(
            label: '全部',
            selected: _showAll,
            onTap: () => setState(() => _showAll = true),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(
      BuildContext context, LoanProvider provider, List<ItemLoan> loans) {
    if (provider.loading && provider.loans.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (provider.error != null && provider.loans.isEmpty) {
      return ErrorStateView(
        message: '借出列表加载失败',
        detail: provider.error,
        onRetry: () => provider.loadLoans(_houseId),
      );
    }
    if (loans.isEmpty) {
      return EmptyStateView(
        icon: Icons.swap_horiz_outlined,
        motif: BrandMotifVariant.jarCheck,
        title: _showAll ? '暂无借出记录' : '当前没有进行中的借出',
        message: '点右下角「借出」把物品借给家人或外部人员',
      );
    }
    return RefreshIndicator(
      onRefresh: () => provider.loadLoans(_houseId),
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.gutter, AppSpacing.xs, AppSpacing.gutter, AppSpacing.fabClearance),
        itemCount: loans.length,
        separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
        itemBuilder: (context, index) => _LoanTile(loan: loans[index]),
      ),
    );
  }

  Future<void> _openCreateSheet(BuildContext context) async {
    final created = await showLoanCreateSheet(context, houseId: _houseId);
    if (created != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('借出已创建')),
      );
    }
  }
}

class _LoanTile extends StatelessWidget {
  final ItemLoan loan;
  const _LoanTile({required this.loan});

  String _dateStr(DateTime? d) {
    if (d == null) return '未设到期';
    return '${d.month}月${d.day}日';
  }

  (String, Color, Color) _dueState(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dd = loan.dueDate;
    if (dd == null) {
      return ('未设到期', scheme.onSurfaceVariant, scheme.surfaceContainerLow);
    }
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (dd.isBefore(today)) {
      // v1.11.7 P2：逾期用 error + surfaceContainerLow，与「今天到期」两态可区分
      return ('已逾期', scheme.error, scheme.surfaceContainerLow);
    }
    if (dd == today) {
      // v1.14.2 R14：warning on surfaceContainerLow ≥4.5:1（原 errorContainer 仅 4.27:1）
      return ('今天到期', AppColors.of(context).warning, scheme.surfaceContainerLow);
    }
    return (
      '${_dateStr(dd)}到期',
      scheme.onSurfaceVariant,
      scheme.surfaceContainerLow
    );
  }

  @override
  Widget build(BuildContext context) {
    final (dueText, dueFg, dueBg) = _dueState(context);
    final scheme = Theme.of(context).colorScheme;
    final statusChip = loan.isActive
        ? (Text('借出中'), scheme.primaryContainer, scheme.onPrimaryContainer)
        : loan.isReturned
            ? (Text('已归还'), scheme.surfaceContainerHighest,
                scheme.onSurfaceVariant)
            : (Text('已取消'), scheme.surfaceContainerHighest,
                scheme.onSurfaceVariant);
    return Card(
      child: ListTile(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => LoanDetailPage(loanId: loan.id)),
        ),
        title: Row(
          children: [
            Expanded(
              child: Text(loan.itemName ?? '物品',
                  style: AppText.bodyMedium(context)
                      .copyWith(fontWeight: FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
            ),
            Container(
              padding: const EdgeInsets.symmetric(
                  // v1.11.8 N-P3-3：vertical:2 off-grid → AppSpacing.xs。
                  horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
              decoration: BoxDecoration(
                color: statusChip.$2,
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
              child: DefaultTextStyle(
                style: AppText.bodySmall(context).copyWith(color: statusChip.$3),
                child: statusChip.$1,
              ),
            ),
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: AppSpacing.xs),
            Text('借用人：${loan.borrowerNameSnapshot}'),
            Text('${loan.returnedQuantity}/${loan.quantity} 已还'),
            const SizedBox(height: AppSpacing.xs),
            Container(
              padding: const EdgeInsets.symmetric(
                  // v1.11.8 N-P3-3：vertical:2 off-grid → AppSpacing.xs。
                  horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
              decoration: BoxDecoration(
                color: dueBg,
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
              child: Text(dueText,
                  style: AppText.bodySmall(context).copyWith(color: dueFg)),
            ),
          ],
        ),
        trailing: const Icon(Icons.chevron_right_outlined),
      ),
    );
  }
}
