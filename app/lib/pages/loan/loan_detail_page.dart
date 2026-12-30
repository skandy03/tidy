import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/api_client.dart';
import '../../api/family_api.dart';
import '../../api/loans_api.dart';
import '../../domain/item_quantity.dart';
import '../../models/models.dart';
import '../../providers/house_provider.dart';
import '../../providers/item_provider.dart';
import '../../providers/loan_provider.dart';
import '../../providers/settings_provider.dart';
import '../../services/notification_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_text.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/error_state_view.dart';
import '../../theme/app_icon_size.dart';

/// v1.11.0 C2：借出详情页——主单信息 + 逐行归还（§2.2 A1）+ 事件流水 + 延期/取消。
class LoanDetailPage extends StatefulWidget {
  final String loanId;
  const LoanDetailPage({super.key, required this.loanId});

  @override
  State<LoanDetailPage> createState() => _LoanDetailPageState();
}

class _LoanDetailPageState extends State<LoanDetailPage> {
  LoanDetail? _detail;
  bool _loading = true;
  String? _error;
  bool _busy = false;
  /// v1.13.11 第 8 项（T441）：成员 id → 显示名，事件流水操作者署名用
  Map<String, String> _memberNames = {};

  String get _houseId =>
      context.read<HouseProvider>().currentHouse?.id ?? '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// 拉成员名映射；失败不阻塞详情渲染（退化为「已离组成员」）
  Future<Map<String, String>> _loadMemberNames() async {
    try {
      final members = await FamilyApi(ApiClient.instance).members(_houseId);
      final out = <String, String>{};
      for (final m in members) {
        final id = m['user_id'];
        if (id is! String || id.isEmpty) continue;
        final display = m['display_name'];
        final nickname = m['nickname'];
        final username = m['username'];
        final name = (display is String && display.isNotEmpty)
            ? display
            : (nickname is String && nickname.isNotEmpty)
                ? nickname
                : (username is String ? username : '');
        if (name.isNotEmpty) out[id] = name;
      }
      return out;
    } catch (_) {
      return {};
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data =
          await LoansApi(ApiClient.instance).detail(_houseId, widget.loanId);
      final names = await _loadMemberNames();
      if (mounted) {
        setState(() {
          _detail = LoanDetail.fromJson(data);
          _memberNames = names;
        });
      }
    } catch (e) {
      // v1.11.8 F1：整页错误态 detail 也走友好化
      if (mounted) setState(() => _error = friendlyErrorDetail(e.toString()));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _dateStr(DateTime? d) {
    if (d == null) return '未设';
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  String _timeStr(DateTime? d) {
    if (d == null) return '';
    final l = d.toLocal();
    return '${l.month}月${l.day}日 ${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
  }

  String _lineStatusLabel(String status) {
    switch (status) {
      case 'returned':
        return '已归还';
      case 'damaged':
        return '损坏';
      case 'lost':
        return '丢失';
      default:
        return '待归还';
    }
  }

  Color _lineStatusColor(BuildContext context, String status) {
    final scheme = Theme.of(context).colorScheme;
    switch (status) {
      case 'returned':
        return scheme.primary;
      case 'damaged':
        return AppColors.of(context).warning;
      case 'lost':
        return scheme.error;
      default:
        return scheme.onSurfaceVariant;
    }
  }

  /// v1.15.0 V2：归还弹窗三元摘要的一行（label 左、值右）。
  Widget _dlgSummaryRow(BuildContext ctx, String label, String value) {
    final cs = Theme.of(ctx).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(
        children: [
          SizedBox(
            width: 76,
            child: Text(label,
                style: AppText.bodySmall(ctx)
                    .copyWith(color: cs.onSurfaceVariant)),
          ),
          Expanded(
            child: Text(value, style: AppText.bodySmall(ctx)),
          ),
        ],
      ),
    );
  }

  Future<void> _returnLine(LoanLine line) async {
    final remaining = line.remaining;
    final qtyCtrl = TextEditingController(text: '$remaining');
    String result = 'returned';
    // v1.11.8 N18：数量校验在弹窗内做——原来 SnackBar 在校验后弹窗已关闭才飘出，
    // 用户要重开弹窗改数量；改为 inline errorText + 校验失败弹窗保留。
    String? qtyError;
    // v1.15.0 V2：归还后可用基准 = 库存 - 借出中（物品未加载时为 null → 摘要显示「—」）
    int? availableBefore;
    final itemProvider = Provider.of<ItemProvider?>(context, listen: false);
    final item = itemProvider?.allItems
        .where((i) => i.id == line.itemId)
        .firstOrNull;
    if (item != null) {
      availableBefore = itemQuantityTriple(
        total: item.quantity,
        loans: context.read<LoanProvider>().loans,
        itemId: item.id,
      ).available;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) {
        // v1.15.0 V2：当前输入数量（夹到 0..remaining），驱动三元摘要
        final parsed = int.tryParse(qtyCtrl.text);
        final q = parsed == null
            ? 0
            : (parsed < 0 ? 0 : (parsed > remaining ? remaining : parsed));
        void setQty(int value) {
          final next = value < 1 ? 1 : (value > remaining ? remaining : value);
          qtyCtrl.text = '$next';
          setDlg(() => qtyError = null);
        }

        return AlertDialog(
          title: const Text('归还'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('本行待还：$remaining 件'),
              const SizedBox(height: AppSpacing.md),
              // v1.15.0 V2：步进上下限绑定 remaining（1 ~ $remaining）
              Row(
                children: [
                  IconButton(
                    tooltip: '减少',
                    onPressed: q <= 1 ? null : () => setQty(q - 1),
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
                  Expanded(
                    child: TextField(
                      controller: qtyCtrl,
                      keyboardType: TextInputType.number,
                      textAlign: TextAlign.center,
                      onChanged: (_) => setDlg(() => qtyError = null),
                      decoration: InputDecoration(
                        labelText: '归还数量',
                        border: const OutlineInputBorder(),
                        errorText: qtyError,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '增加',
                    onPressed: q >= remaining ? null : () => setQty(q + 1),
                    icon: const Icon(Icons.add_circle_outline),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              // v1.15.0 V2：三元摘要（本次归还 / 尚未归还 / 归还后可用）
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: Theme.of(ctx).colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _dlgSummaryRow(ctx, '本次归还', '$q 件'),
                    _dlgSummaryRow(ctx, '尚未归还', '${remaining - q} 件'),
                    _dlgSummaryRow(
                      ctx,
                      '归还后可用',
                      availableBefore == null ? '—' : '${availableBefore + q} 件',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              SegmentedButton<String>(
                // v1.11.8 N18：损坏/丢失是危险后果，补语义标签——读屏要听得出
                // 选「损坏/丢失」会被记录且不可撤销，不是普通状态切换。
                segments: const [
                  ButtonSegment(value: 'returned', label: Text('完好')),
                  ButtonSegment(value: 'damaged', label: Text('损坏')),
                  ButtonSegment(value: 'lost', label: Text('丢失')),
                ],
                selected: {result},
                onSelectionChanged: (s) {
                  setDlg(() {
                    result = s.first;
                    qtyError = null;
                  });
                },
              ),
              if (result != 'returned') ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  result == 'damaged'
                      ? '将以「损坏」状态记录，需与借用人确认后续处理'
                      : '将以「丢失」状态记录，该物品按丢失计入，需与借用人确认后续处理',
                  style: AppText.bodySmall(ctx)
                      .copyWith(color: Theme.of(ctx).colorScheme.error),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final q = int.tryParse(qtyCtrl.text) ?? -1;
                if (q < 1 || q > remaining) {
                  setDlg(() => qtyError = '归还数量需在 1 ~ $remaining 之间');
                  return;
                }
                Navigator.pop(ctx, true);
              },
              // v1.11.8 N18：确认按钮文案随所选后果变化——读屏自然听出
              // 「记录损坏/丢失」是危险提交（原来是固定「确认」，后果不可感知）。
              child: Text(result == 'damaged'
                  ? '确认并记录损坏'
                  : result == 'lost'
                      ? '确认并记录丢失'
                      : '确认归还'),
            ),
          ],
        );
        },
      ),
    );
    if (confirmed != true) return;
    if (!mounted) return;

    final qty = int.tryParse(qtyCtrl.text) ?? remaining;
    // v1.11.8 N18：校验已前移到弹窗内，这里不再重复——直接走提交（防抖由 _busy 保证）。

    setState(() => _busy = true);
    try {
      await context.read<LoanProvider>().returnLine(
            _houseId,
            widget.loanId,
            lineId: line.id,
            quantity: qty,
            result: result,
          );
      if (!mounted) return;
      final detail = _detail!;
      final loan = detail.loan;
      // 归还后取消/重排提醒（借出中的其余行照旧提醒）
      await NotificationService().rescheduleLoanReminder(loan, context.read<SettingsProvider>());
      if (mounted) await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyErrorDetail(e.toString()))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _extend() async {
    final now = DateTime.now();
    final due = _detail!.loan.dueDate ?? now.add(const Duration(days: 7));
    final picked = await showDatePicker(
      context: context,
      initialDate: due.isBefore(now) ? now.add(const Duration(days: 7)) : due,
      firstDate: now.subtract(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 3650)),
    );
    if (picked == null) return;
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      final loan = await context.read<LoanProvider>().extend(
            _houseId,
            widget.loanId,
            dueDate: '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}',
          );
      if (!mounted) return;
      await NotificationService().rescheduleLoanReminder(loan, context.read<SettingsProvider>());
      if (mounted) await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyErrorDetail(e.toString()))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel() async {
    final confirmed = await showActionConfirmDialog(
      context: context,
      title: '取消借出',
      message: '未归还前取消这笔借出，已还部分保留。',
      confirmLabel: '取消借出',
      danger: true,
    );
    if (confirmed != true) return;
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await context.read<LoanProvider>().cancel(_houseId, widget.loanId);
      await NotificationService().cancelLoanReminder(widget.loanId);
      if (mounted) await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyErrorDetail(e.toString()))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('借出详情'),
        actions: [
          if (_detail?.loan.isActive == true) ...[
            IconButton(
              tooltip: '延期',
              onPressed: _busy ? null : _extend,
              icon: const Icon(Icons.event_outlined),
            ),
            IconButton(
              tooltip: '取消',
              onPressed: _busy ? null : _cancel,
              icon: const Icon(Icons.close_outlined),
            ),
          ],
        ],
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return ErrorStateView(message: '借出详情加载失败', detail: _error, onRetry: _load);
    }
    final detail = _detail!;
    final loan = detail.loan;
    final scheme = Theme.of(context).colorScheme;
    return RefreshIndicator(
      onRefresh: _load,
      // v1.13.14 第 6 项：归还明细与事件流水改懒加载（此前一次性构造全部行）
      child: ListView.builder(
        padding: const EdgeInsets.all(AppSpacing.lg),
        itemCount: 4 + detail.lines.length + 3 + detail.events.length,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(loan.itemName ?? '物品',
                        style: AppText.titleLarge(context)),
                    const SizedBox(height: AppSpacing.sm),
                    _infoRow(context, '借用人', loan.borrowerNameSnapshot),
                    _infoRow(context, '借出数量', '${loan.quantity} 件'),
                    _infoRow(context, '已归还', '${loan.returnedQuantity} 件'),
                    _infoRow(context, '到期日', _dateStr(loan.dueDate)),
                    _infoRow(context, '借出时间', _timeStr(loan.loanedAt)),
                    if (loan.note != null && loan.note!.isNotEmpty)
                      _infoRow(context, '备注', loan.note!),
                    const SizedBox(height: AppSpacing.sm),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                      ),
                      child: Text(
                        loan.isActive
                            ? '借出中'
                            : loan.isReturned
                                ? '已归还'
                                : '已取消',
                        style: AppText.bodySmall(context),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }
          if (index == 1) return const SizedBox(height: AppSpacing.lg);
          if (index == 2) {
            return Text('归还明细', style: AppText.titleMedium(context));
          }
          if (index == 3) return const SizedBox(height: AppSpacing.sm);
          if (index < 4 + detail.lines.length) {
            final line = detail.lines[index - 4];
            return Card(
              margin: const EdgeInsets.only(bottom: AppSpacing.sm),
              key: ValueKey('loan-line-${line.id}'),
              child: ListTile(
                leading: Icon(Icons.inventory_2_outlined,
                    color: _lineStatusColor(context, line.status)),
                title: Text('${_lineStatusLabel(line.status)} · ${line.quantity} 件'),
                subtitle: Text(
                  line.returnedQuantity > 0
                      ? '已还 ${line.returnedQuantity} 件'
                      : '待归还 ${line.remaining} 件',
                ),
                trailing: line.isActive
                    ? TextButton(
                        onPressed: _busy ? null : () => _returnLine(line),
                        child: const Text('归还'),
                      )
                    : null,
              ),
            );
          }
          if (index == 4 + detail.lines.length) {
            return const SizedBox(height: AppSpacing.lg);
          }
          if (index == 4 + detail.lines.length + 1) {
            return Text('事件流水', style: AppText.titleMedium(context));
          }
          if (index == 4 + detail.lines.length + 2) {
            return const SizedBox(height: AppSpacing.sm);
          }
          final e = detail.events[index - (4 + detail.lines.length + 3)];
          return KeyedSubtree(
            key: ValueKey('loan-event-${e.id}'),
            child: LoanEventTile(event: e, memberNames: _memberNames),
          );
        },
      ),
    );
  }

  Widget _infoRow(BuildContext context, String label, String value) {
    return Padding(
      // v1.11.8 N-P3-3：vertical:2 off-grid → AppSpacing.xs。
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 80,
            child: Text(label,
                style: AppText.bodySmall(context)
                    .copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ),
          Expanded(
            child: Text(value, style: AppText.bodyMedium(context)),
          ),
        ],
      ),
    );
  }
}

/// v1.13.11 第 8 项（T441）：借出事件流水的操作者署名。
/// 成员名查不到（已移除 / 已退出 / 成员列表拉取失败）→「已离组成员」。
String loanActorName(String actorUserId, Map<String, String> memberNames) {
  if (actorUserId.isEmpty) return '系统';
  final name = memberNames[actorUserId];
  if (name == null || name.isEmpty) return '已离组成员';
  return name;
}

String loanEventLabel(String type) {
  switch (type) {
    case 'created':
      return '创建借出';
    case 'returned':
      return '归还';
    case 'extended':
      return '延期';
    case 'cancelled':
      return '取消';
    case 'lost':
      return '丢失';
    default:
      return type;
  }
}

String _eventTimeLabel(DateTime? d) {
  if (d == null) return '';
  final l = d.toLocal();
  return '${l.month}月${l.day}日 ${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
}

/// 单条借出事件（T441：补操作者署名）。抽成独立 widget 便于页面测试直接断言。
class LoanEventTile extends StatelessWidget {
  final LoanEvent event;
  final Map<String, String> memberNames;
  const LoanEventTile({super.key, required this.event, required this.memberNames});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      leading: const Icon(Icons.history_outlined, size: AppIconSize.md),
      title: Text(loanEventLabel(event.eventType)),
      subtitle: Text(
        '${event.quantity} 件 · ${loanActorName(event.actorUserId, memberNames)}'
        ' · ${_eventTimeLabel(event.createdAt)}',
      ),
    );
  }
}
