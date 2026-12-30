import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/api_client.dart';
import '../../api/family_api.dart';
import '../../domain/item_quantity.dart';
import '../../models/models.dart';
import '../../providers/item_provider.dart';
import '../../providers/loan_provider.dart';
import '../../providers/settings_provider.dart';
import '../../services/notification_service.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_text.dart';
import '../../widgets/error_state_view.dart';

/// v1.11.0 C2：创建借出 bottom sheet（借出列表页与物品详情页共用）。
///
/// - 借用人：家庭成员（下拉）或外部借用人（仅填姓名，仅 owner/editor 代还）；
/// - serial（逐件）物品强制 quantity=1（§2.2 A6，服务端也校验）；
/// - 成功返回创建的 [ItemLoan]，取消返回 null。
class LoanCreateSheet extends StatefulWidget {
  final String houseId;

  /// 预选物品（物品详情页「借出」入口传入）。
  final Item? preselectedItem;

  const LoanCreateSheet({super.key, required this.houseId, this.preselectedItem});

  @override
  State<LoanCreateSheet> createState() => _LoanCreateSheetState();
}

class _LoanCreateSheetState extends State<LoanCreateSheet> {
  final _nameCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  final _qtyCtrl = TextEditingController(text: '1');

  Item? _selectedItem;
  String? _borrowerUserId;
  bool _isExternal = false;
  DateTime? _dueDate;
  // v1.11.8 N17：字段级 inline 校验错误（原来只有 SnackBar，多字段同错时无法定位）。
  String? _itemError;
  String? _qtyError;
  String? _borrowerError;
  String? _nameError;
  List<Map<String, dynamic>> _members = [];
  bool _membersLoading = false;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _selectedItem = widget.preselectedItem;
    _loadMembers();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _noteCtrl.dispose();
    _qtyCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadMembers() async {
    setState(() => _membersLoading = true);
    try {
      final members = await FamilyApi(ApiClient.instance).members(widget.houseId);
      if (mounted) setState(() => _members = members);
    } catch (_) {
      // 成员拉取失败不阻塞；外部借用路径仍可用
    } finally {
      if (mounted) setState(() => _membersLoading = false);
    }
  }

  String _memberName(Map<String, dynamic> m) {
    final display = m['display_name'];
    if (display is String && display.isNotEmpty) return display;
    final nickname = m['nickname'];
    if (nickname is String && nickname.isNotEmpty) return nickname;
    return (m['username'] as String?) ?? '成员';
  }

  /// v1.15.0 V2：选中物品的「总计 / 可用 / 借出中」三元关系。
  ItemQuantityTriple _tripleFor(Item item) {
    final loanProvider = Provider.of<LoanProvider?>(context);
    return itemQuantityTriple(
      total: item.quantity,
      loans: loanProvider?.loans ?? const <ItemLoan>[],
      itemId: item.id,
    );
  }

  /// 借用人显示名（家庭成员取成员列表，外部借用人取输入框）。
  String _borrowerDisplay() {
    if (_isExternal) return _nameCtrl.text.trim();
    final id = _borrowerUserId;
    if (id == null) return '';
    for (final m in _members) {
      if (m['user_id'] == id) return _memberName(m);
    }
    return '';
  }

  String? _dateStr(DateTime? d) {
    if (d == null) return null;
    return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  Future<void> _pickItem(BuildContext context) async {
    final items = context.read<ItemProvider>().allItems;
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('当前家庭还没有物品，请先录入')),
      );
      return;
    }
    final picked = await showModalBottomSheet<Item>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.7,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Text('选择物品', style: AppText.titleLarge(ctx)),
              ),
              Expanded(
                child: ListView.separated(
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final item = items[index];
                    return ListTile(
                      title: Text(item.name,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text('库存 ${item.quantity} ${item.unit}'
                          '${item.trackingMode == 'serial' ? ' · 逐件' : ''}'),
                      onTap: () => Navigator.pop(context, item),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked != null) {
      setState(() {
        _selectedItem = picked;
        _qtyCtrl.text = '1';
      });
    }
  }

  Future<void> _pickDueDate(BuildContext context) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _dueDate ?? now.add(const Duration(days: 7)),
      firstDate: now.subtract(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 3650)),
    );
    if (picked != null) setState(() => _dueDate = picked);
  }

  Future<void> _submit() async {
    // v1.11.8 N17：校验从 SnackBar 改为字段级 inline errorText（同 N16）。
    setState(() {
      _itemError = null;
      _qtyError = null;
      _borrowerError = null;
      _nameError = null;
    });
    if (_selectedItem == null) {
      setState(() => _itemError = '请选择要借出的物品');
      return;
    }
    final isSerial = _selectedItem!.trackingMode == 'serial';
    final qty = isSerial ? 1 : (int.tryParse(_qtyCtrl.text) ?? 1);
    if (!isSerial && qty < 1) {
      setState(() => _qtyError = '数量至少为 1');
      return;
    }
    // v1.15.0 V2：超可用量在输入阶段拦截（onChanged 实时提示，提交再兜一次）
    final triple = _tripleFor(_selectedItem!);
    if (qty > triple.available) {
      setState(() => _qtyError =
          '最多可借 ${triple.available} 件（库存 ${triple.total}，借出中 ${triple.borrowed}）');
      return;
    }
    if (!_isExternal && _borrowerUserId == null) {
      setState(() => _borrowerError = '请选择借用人');
      return;
    }
    if (_isExternal && _nameCtrl.text.trim().isEmpty) {
      setState(() => _nameError = '请填写借用人姓名');
      return;
    }
    setState(() => _submitting = true);
    try {
      final provider = context.read<LoanProvider>();
      final loan = await provider.create(
        widget.houseId,
        itemId: _selectedItem!.id,
        borrowerUserId: _isExternal ? null : _borrowerUserId,
        borrowerName: _isExternal ? _nameCtrl.text.trim() : null,
        quantity: qty,
        dueDate: _dateStr(_dueDate),
        note: _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim(),
      );
      // 借出成功后 best-effort 排到期提醒（复用现有提醒能力，不新增通道）
      final settings = context.read<SettingsProvider>();
      await NotificationService().rescheduleLoanReminder(loan, settings);
      if (mounted) Navigator.pop(context, loan);
    } catch (e) {
      setState(() => _submitting = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyErrorDetail(e.toString()))),
        );
      }
    }
  }

  /// v1.15.0 V2：提交前摘要行——把「这笔借出会改变什么」摆到按钮上方。
  Widget _buildSummary(BuildContext context) {
    final item = _selectedItem;
    if (item == null) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final triple = _tripleFor(item);
    final isSerial = item.trackingMode == 'serial';
    final qty = isSerial ? 1 : (int.tryParse(_qtyCtrl.text) ?? 1);
    final after = triple.available - qty;
    final borrower = _borrowerDisplay();
    final rows = <(String, String)>[
      ('物品', item.name),
      ('数量', '$qty ${item.unit}'),
      ('借出后可用', '${after < 0 ? 0 : after} ${item.unit}'),
      ('借用人', borrower.isEmpty ? '未选择' : borrower),
      ('预计归还', _dueDate == null ? '未设' : _dateStr(_dueDate)!),
    ];
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('借出摘要',
              style: AppText.bodySmall(context)
                  .copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: AppSpacing.xs),
          for (final (label, value) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  SizedBox(
                    width: 76,
                    child: Text(label,
                        style: AppText.bodySmall(context)
                            .copyWith(color: cs.onSurfaceVariant)),
                  ),
                  Expanded(
                    child: Text(value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.bodySmall(context)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isSerial = _selectedItem?.trackingMode == 'serial';
    return Padding(
      padding: EdgeInsets.only(
        left: AppSpacing.lg,
        right: AppSpacing.lg,
        top: AppSpacing.lg,
        bottom: MediaQuery.of(context).viewInsets.bottom + AppSpacing.lg,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('借出物品', style: AppText.titleLarge(context)),
            const SizedBox(height: AppSpacing.md),
            // v1.11.8 N17：物品入口包 button 语义 + errorText（同 N16）。
            Semantics(
              button: true,
              child: InkWell(
                onTap: () {
                  if (_itemError != null) setState(() => _itemError = null);
                  _pickItem(context);
                },
                borderRadius: BorderRadius.circular(AppRadius.md),
                child: InputDecorator(
                  decoration: InputDecoration(
                    labelText: '物品',
                    border: const OutlineInputBorder(),
                    // v1.11.8 N-P3-7：filled arrow_drop_down 改 outlined 风格。
                    suffixIcon: const Icon(Icons.keyboard_arrow_down),
                    errorText: _itemError,
                  ),
                  child: Text(
                    _selectedItem == null
                        ? '选择要借出的物品'
                        : '${_selectedItem!.name}（库存 ${_selectedItem!.quantity}）',
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('家庭成员')),
                ButtonSegment(value: true, label: Text('外部借用人')),
              ],
              selected: {_isExternal},
              onSelectionChanged: (s) => setState(() {
                _isExternal = s.first;
                if (_isExternal) _borrowerUserId = null;
              }),
            ),
            const SizedBox(height: AppSpacing.md),
            if (!_isExternal)
              InputDecorator(
                decoration: InputDecoration(
                  labelText: '借用人',
                  border: const OutlineInputBorder(),
                  errorText: _borrowerError,
                ),
                child: _membersLoading
                    ? const SizedBox(
                        height: 20,
                        child:
                            Center(child: CircularProgressIndicator(strokeWidth: 2)))
                    : DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _borrowerUserId,
                          isExpanded: true,
                          hint: const Text('选择家庭成员'),
                          items: _members
                              .map((m) => DropdownMenuItem(
                                  value: m['user_id'] as String,
                                  child: Text(_memberName(m))))
                              .toList(),
                          onChanged: (v) => setState(() {
                            _borrowerError = null; // v1.11.8 N17：选择即清错
                            _borrowerUserId = v;
                          }),
                        ),
                      ),
              )
            else
              TextField(
                controller: _nameCtrl,
                onChanged: (_) {
                  // v1.15.0 V2：输入即刷新摘要行（借用人）
                  setState(() {
                    if (_nameError != null) _nameError = null;
                  });
                },
                decoration: InputDecoration(
                  labelText: '借用人姓名',
                  hintText: '如：隔壁老王',
                  border: const OutlineInputBorder(),
                  errorText: _nameError,
                ),
              ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _qtyCtrl,
              enabled: !isSerial,
              keyboardType: TextInputType.number,
              onChanged: (v) {
                // v1.15.0 V2：超可用量在输入阶段拦截（不再等到点「确认借出」）
                setState(() {
                  final parsed = int.tryParse(v);
                  final triple = _selectedItem == null
                      ? null
                      : _tripleFor(_selectedItem!);
                  if (parsed != null && triple != null && parsed > triple.available) {
                    _qtyError = '超过可用数量：最多可借 ${triple.available} 件';
                  } else {
                    _qtyError = null;
                  }
                });
              },
              decoration: InputDecoration(
                labelText: isSerial ? '数量（逐件物品固定 1）' : '数量',
                border: const OutlineInputBorder(),
                errorText: _qtyError,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            // v1.11.8 N17：到期日入口包 button 语义（读屏可定位）。
            Semantics(
              button: true,
              child: InkWell(
                onTap: () => _pickDueDate(context),
                borderRadius: BorderRadius.circular(AppRadius.md),
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: '到期日',
                    border: OutlineInputBorder(),
                    suffixIcon: Icon(Icons.event_outlined),
                  ),
                  child: Text(_dueDate == null
                      ? '未设到期（可选）'
                      : _dateStr(_dueDate)!),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _noteCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: '备注（可选）',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            // v1.15.0 V2：提交前摘要（物品 / 数量 / 借出后可用 / 借用人 / 预计归还）
            _buildSummary(context),
            const SizedBox(height: AppSpacing.lg),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _submitting ? null : _submit,
                child: _submitting
                    ? const SizedBox(
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('确认借出'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 弹出创建借出 sheet；返回创建的借出单（取消返回 null）。
Future<ItemLoan?> showLoanCreateSheet(
  BuildContext context, {
  required String houseId,
  Item? preselectedItem,
}) {
  return showModalBottomSheet<ItemLoan>(
    context: context,
    isScrollControlled: true,
    builder: (_) => LoanCreateSheet(
        houseId: houseId, preselectedItem: preselectedItem),
  );
}
