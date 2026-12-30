import 'package:flutter/material.dart';

import 'package:provider/provider.dart';

import '../../api/api_client.dart';
import '../../providers/house_provider.dart';
import '../../providers/item_provider.dart';
import '../../providers/space_provider.dart';
import '../../services/import_export_service.dart';
import '../../services/prefs_store.dart';
import '../../services/order_extract_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_text.dart';
import '../../utils/app_navigation.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/duplicate_check.dart';
import '../../theme/app_icon_size.dart';

/// 批量预览确认页（v1.7.15 E5）：双通道汇合点。
///
/// 三态行：绿=就绪（完整且未跳过）、红=缺字段（点改，补全才计入确认数）、
/// 灰=跳过；行内直接编辑品名/数量/单价/日期；同空间同名已有物品时标
/// 「已有同名」提示；确认走 /api/import 单事务入库。
/// 定稿决策：字段不全的行不进「确认入库 N 件」总数，补全后才计入。
class OrderBatchPreviewPage extends StatefulWidget {
  const OrderBatchPreviewPage({
    super.key,
    required this.drafts,
    // v1.9.9 A1：来源路径——CSV 通道经 OrderCsvMappingPage 多 push 一层，
    // 入库成功后需多 pop 一层才能回到添加 Tab；截图通道保持原层数。
    this.fromCsv = false,
  });

  final List<OrderDraftItem> drafts;
  final bool fromCsv;

  @override
  State<OrderBatchPreviewPage> createState() => _OrderBatchPreviewPageState();
}

enum _RowState { ready, incomplete, skipped }

class _OrderBatchPreviewPageState extends State<OrderBatchPreviewPage> {
  late final List<TextEditingController> _nameC;
  late final List<TextEditingController> _qtyC;
  late final List<TextEditingController> _priceC;
  late final List<TextEditingController> _dateC;
  late final List<bool> _skip;
  bool _importing = false;

  // v1.9.9 A1：离开保护——用初始值快照比较，避免逐字段 onChange 插旗遗漏。
  // 注意日期/单价原本无 onChanged，这里靠快照统一捕捉，无需再加回调。
  bool _saved = false;
  late List<String> _initName;
  late List<String> _initQty;
  late List<String> _initPrice;
  late List<String> _initDate;
  late List<bool> _initSkip;

  /// 任一可编辑字段偏离初始值即为脏（含跳过动作），需离开确认。
  bool get _dirty {
    for (var i = 0; i < widget.drafts.length; i++) {
      if (_nameC[i].text != _initName[i] ||
          _qtyC[i].text != _initQty[i] ||
          _priceC[i].text != _initPrice[i] ||
          _dateC[i].text != _initDate[i] ||
          _skip[i] != _initSkip[i]) {
        return true;
      }
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    _nameC = [for (final d in widget.drafts) TextEditingController(text: d.name)];
    _qtyC = [
      for (final d in widget.drafts)
        TextEditingController(text: d.quantity?.toString() ?? ''),
    ];
    _priceC = [
      for (final d in widget.drafts)
        TextEditingController(
            text: d.price == null ? '' : _fmtPrice(d.price!)),
    ];
    _dateC = [
      for (final d in widget.drafts)
        TextEditingController(text: d.purchaseDate ?? ''),
    ];
    _skip = List<bool>.filled(widget.drafts.length, false);
    // v1.9.9 A1：离开保护初始值快照
    _initName = [for (final c in _nameC) c.text];
    _initQty = [for (final c in _qtyC) c.text];
    _initPrice = [for (final c in _priceC) c.text];
    _initDate = [for (final c in _dateC) c.text];
    _initSkip = List<bool>.from(_skip);
    // 查重直接用 ItemProvider 现有物品（入口在添加 Tab，HomePage 已统一加载）
  }

  @override
  void dispose() {
    for (final c in [..._nameC, ..._qtyC, ..._priceC, ..._dateC]) {
      c.dispose();
    }
    super.dispose();
  }

  static String _fmtPrice(double p) =>
      p == p.roundToDouble() ? p.toInt().toString() : p.toString();

  _RowState _rowState(int i) {
    if (_skip[i]) return _RowState.skipped;
    final qty = int.tryParse(_qtyC[i].text.trim());
    if (_nameC[i].text.trim().isEmpty || qty == null || qty <= 0) {
      return _RowState.incomplete;
    }
    return _RowState.ready;
  }

  int get _readyCount {
    var n = 0;
    for (var i = 0; i < widget.drafts.length; i++) {
      if (_rowState(i) == _RowState.ready) n++;
    }
    return n;
  }

  int get _incompleteCount {
    var n = 0;
    for (var i = 0; i < widget.drafts.length; i++) {
      if (_rowState(i) == _RowState.incomplete) n++;
    }
    return n;
  }

  int get _skippedCount => _skip.where((s) => s).length;

  /// 同空间同名已有物品的行号集合（查重提示，不阻塞入库）。
  Set<int> _duplicateRows() {
    final hits = <int>{};
    final allItems = context.read<ItemProvider>().allItems;
    if (allItems.isEmpty) return hits;
    final spaces = context.read<SpaceProvider>().spaces;
    final pending = spaces.where((s) => s.type == 'pending').toList();
    final spaceId = pending.isNotEmpty ? pending.first.id : '';
    for (var i = 0; i < widget.drafts.length; i++) {
      if (_rowState(i) != _RowState.ready) continue;
      if (findDuplicateItems(
        allItems: allItems,
        spaceId: spaceId,
        name: _nameC[i].text,
      ).isNotEmpty) {
        hits.add(i);
      }
    }
    return hits;
  }

  /// 缺数量的行按 1 件补全（批量助手：数量为空才填，已有值不动）。
  void _fillMissingQuantity() {
    for (var i = 0; i < widget.drafts.length; i++) {
      if (_skip[i]) continue;
      final qty = int.tryParse(_qtyC[i].text.trim());
      if (qty == null && _nameC[i].text.trim().isNotEmpty) {
        _qtyC[i].text = '1';
      }
    }
    setState(() {});
  }

  Future<void> _confirm() async {
    final house = context.read<HouseProvider>().currentHouse;
    if (house == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('未找到当前家庭，无法入库')));
      return;
    }
    final ready = <OrderDraftItem>[];
    for (var i = 0; i < widget.drafts.length; i++) {
      if (_rowState(i) != _RowState.ready) continue;
      ready.add(OrderDraftItem(
        name: _nameC[i].text.trim(),
        quantity: int.tryParse(_qtyC[i].text.trim()),
        // v1.13.12 第 12 项：单价走严格解析（负值/千分位/小数不再被删字符放大）
        price: OrderExtractService.parseDouble(_priceC[i].text.trim()),
        purchaseDate: _dateC[i].text.trim(),
      ));
    }
    if (ready.isEmpty) return;

    setState(() => _importing = true);
    try {
      final service = ImportExportService(context.read<ApiClient>());
      final result = await service.importOrderDrafts(ready, houseId: house.id);
      // v1.14.2 A8：订单真正入库成功后才记「上次录入方式」
      await PrefsStore().setLastEntryMode('order');
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('入库完成'),
          content: Text(
            '${result.message}\n\n新物品放在「待整理」空间，可随时编辑归属与分类。',
            style: AppText.bodyMedium(ctx),
          ),
          actions: [
            // v1.7.16 C2：入库成功给落地入口，不只弹窗收尾
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                AppNavigation.goToTab(0);
              },
              child: const Text('查看清单'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('好'),
            ),
          ],
        ),
      );
      if (mounted) {
        // v1.9.9 A1：入库成功，放行离开保护并按来源精确回退到添加 Tab。
        // 截图路径：预览页 → 订单导入页（pop×2）；
        // CSV 路径：预览页 → 列映射页 → 订单导入页（pop×3）。
        _saved = true;
        final nav = Navigator.of(context);
        nav.pop(); // 预览页
        nav.pop(); // 订单导入页 / CSV 列映射页
        if (widget.fromCsv) nav.pop(); // CSV 路径再退订单导入页
      }
    } catch (e) {
      debugPrint('订单草稿入库失败: $e');
      if (!mounted) return;
      setState(() => _importing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('入库失败，请检查网络后重试'),
          action: SnackBarAction(label: '重试', onPressed: _confirm),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dupRows = _duplicateRows();

    // v1.9.9 A1：草稿可编辑，离开前用脏检查保护（照 space_edit_page 形态）。
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (_saved || !_dirty) {
          if (context.mounted) Navigator.of(context).pop(result);
          return;
        }
        final leave = await showActionConfirmDialog(
          context: context,
          title: '放弃这些草稿？',
          message: '已修改的草稿尚未入库，确定要离开吗？',
          confirmLabel: '放弃草稿',
          danger: true,
          dangerNote: '未入库的草稿修改将丢失，无法恢复',
        );
        if (leave == true && context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
      appBar: AppBar(title: const Text('确认物品清单')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg, AppSpacing.md, AppSpacing.lg, 0,
            ),
            child: Row(
              children: [
                _buildStatChip('待入库 $_readyCount',
                    scheme.onPrimaryContainer, scheme.primaryContainer),
                const SizedBox(width: AppSpacing.sm),
                _buildStatChip(
                    '缺字段 $_incompleteCount', AppColors.of(context).warning, null),
                const SizedBox(width: AppSpacing.sm),
                _buildStatChip('跳过 $_skippedCount',
                    scheme.onSurfaceVariant, null),
                const Spacer(),
                if (_incompleteCount > 0)
                  TextButton(
                    onPressed: _fillMissingQuantity,
                    child: const Text('缺数量按 1 件补全'),
                  ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(AppSpacing.lg),
              itemCount: widget.drafts.length,
              itemBuilder: (context, i) => _buildRow(context, i, dupRows),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed:
                      (_importing || _readyCount == 0) ? null : _confirm,
                  icon: _importing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.inventory_2_outlined),
                  label: Text(_importing ? '正在入库...' : '确认入库 $_readyCount 件'),
                ),
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }

  /// 状态统计 chip（v1.7.16 C4 收口）：bg 由调用方直接给语义容器色
  /// （契约：warning 只做文字色，容器用中性底承托），不再手写 alpha 派生；
  /// 字号 bodySmall（契约禁 labelSmall 用于 Chip）。
  /// v1.11.8 N10：补 container+label 语义——原来纯 Container+Text，
  /// 读屏遍历读不到「待入库/缺字段/跳过」的统计口径。
  Widget _buildStatChip(String label, Color fg, Color? bg) {
    return Semantics(
      container: true,
      label: label,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: AppSpacing.xs),
        decoration: BoxDecoration(
          color: bg ?? Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: Text(
          label,
          style: AppText.bodySmall(context).copyWith(color: fg),
        ),
      ),
    );
  }

  /// v1.15.0 R24⑩：行状态胶囊（图标 + 文字），与色条/读屏语义三处同义。
  Widget _buildRowStateChip(BuildContext context, _RowState state) {
    final scheme = Theme.of(context).colorScheme;
    final (IconData icon, String label, Color fg, Color bg) = switch (state) {
      _RowState.ready => (
          Icons.check_circle_outline,
          '就绪',
          scheme.onPrimaryContainer,
          scheme.primaryContainer,
        ),
      _RowState.incomplete => (
          Icons.error_outline,
          '缺字段',
          AppColors.of(context).warning,
          scheme.surfaceContainerHighest,
        ),
      _RowState.skipped => (
          Icons.remove_circle_outline,
          '跳过',
          scheme.onSurfaceVariant,
          scheme.surfaceContainerHighest,
        ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm, vertical: AppRadius.xxs),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: AppIconSize.xs, color: fg),
          const SizedBox(width: AppRadius.xs),
          Text(label, style: AppText.bodySmall(context).copyWith(color: fg)),
        ],
      ),
    );
  }

  Widget _buildRow(BuildContext context, int i, Set<int> dupRows) {
    final scheme = Theme.of(context).colorScheme;
    final state = _rowState(i);
    final barColor = switch (state) {
      _RowState.ready => scheme.primary,
      _RowState.incomplete => AppColors.of(context).warning,
      _RowState.skipped => scheme.outlineVariant,
    };
    final dimmed = state == _RowState.skipped;

    // v1.7.16：跳过行不再用 Opacity 造第四级表面，改灰底语义表达
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      decoration: BoxDecoration(
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        color: dimmed ? scheme.surfaceContainerHighest : scheme.surface,
      ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // v1.11.8 N10：状态不只靠 4dp 色条编码——补语义标签，读屏可区分
            // 「就绪/缺字段/跳过」（原来 ready 与 skipped 视觉只差色条深浅，
            // 色弱/读屏均无法判断行状态）。
            Semantics(
              container: true,
              label: switch (state) {
                _RowState.ready => '状态：就绪',
                _RowState.incomplete => '状态：缺字段',
                _RowState.skipped => '状态：跳过',
              },
              child: Container(width: 4, color: barColor),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // v1.15.0 R24⑩：行状态补「图标 + 文字」胶囊——原来只有 4dp 色条
                    // 与底色深浅，色弱/小屏下分辨不出 就绪 / 缺字段 / 跳过。
                    Align(
                      alignment: Alignment.centerLeft,
                      child: _buildRowStateChip(context, state),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    TextField(
                      controller: _nameC[i],
                      style: AppText.titleMedium(context),
                      // v1.11.8 N4：品名缺失改字段级 errorText（原来只在行尾给一句
                      // labelSmall 提示，1.3× 字号下读屏/扫读都定位不到出错字段）。
                      decoration: InputDecoration(
                        hintText: '品名（必填）',
                        isDense: true,
                        border: InputBorder.none,
                        filled: false,
                        errorText: state == _RowState.incomplete &&
                                _nameC[i].text.trim().isEmpty
                            ? '必填'
                            : null,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      children: [
                        SizedBox(
                          width: 64,
                          child: TextField(
                            controller: _qtyC[i],
                            keyboardType: TextInputType.number,
                            style: AppText.bodyMedium(context),
                            decoration: const InputDecoration(
                              hintText: '数量',
                              isDense: true,
                            ),
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        SizedBox(
                          width: 84,
                          child: TextField(
                            controller: _priceC[i],
                            keyboardType:
                                const TextInputType.numberWithOptions(decimal: true),
                            style: AppText.bodyMedium(context),
                            decoration: const InputDecoration(
                              hintText: '单价',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: TextField(
                            controller: _dateC[i],
                            keyboardType: TextInputType.datetime,
                            style: AppText.bodyMedium(context),
                            decoration: const InputDecoration(
                              hintText: '日期 yyyy-MM-dd',
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (state == _RowState.incomplete) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        '缺品名或数量，补全后才计入确认入库',
                        style: AppText.labelSmall(context)
                            .copyWith(color: AppColors.of(context).warning),
                      ),
                    ],
                    if (dupRows.contains(i)) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        '同空间已有同名物品，入库后可合并或保留',
                        style: AppText.labelSmall(context)
                            .copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: _skip[i] ? '取消跳过' : '跳过此行',
              onPressed: () => setState(() => _skip[i] = !_skip[i]),
              icon: Icon(
                _skip[i] ? Icons.undo_outlined : Icons.remove_circle_outline,
                size: AppIconSize.md,
                color: dimmed ? scheme.onSurfaceVariant : scheme.outline,
              ),
            ),
          ],
        ),
      );
  }
}
