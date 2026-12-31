import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';

import '../../api/api_client.dart';
import '../../api/codes_api.dart';
import '../../models/models.dart';
import '../../providers/house_provider.dart';
import '../../providers/inventory_provider.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_text.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/error_state_view.dart';
import '../../../theme/data_palette.dart';
import '../../theme/app_icon_size.dart';

/// v1.11.0 C2：盘点勾选页（§3.2.1 三条确认路径）。
///
/// - 路径③ 清单直接勾选（家庭场景保底主力）：每行「在位/缺失/跳过」三态。
/// - 路径① 扫码 QR：扫容器/箱柜 → resolve-code 定位快照。
/// - 路径② 手输编码回退：扫不出时手动输入编码走同一 resolve-code。
///
/// 借出中物品：显示「在谁那里」，建议跳过，不计入缺失（v7 C9）。
/// 物理删除物品：灰色失效行，只能选「跳过」（v7 C7）。
class InventoryCheckPage extends StatefulWidget {
  final String assignmentId;
  const InventoryCheckPage({super.key, required this.assignmentId});

  @override
  State<InventoryCheckPage> createState() => _InventoryCheckPageState();
}

class _InventoryCheckPageState extends State<InventoryCheckPage> {
  InventoryAssignmentDetail? _detail;
  bool _loading = true;
  String? _error;
  String? _busyItemId;
  // v1.11.7 P2：批量盘点去伪进度（__batch__），改真进度 + 计数 + 取消 + 逐项汇总
  bool _batchRunning = false;
  int _batchDone = 0;
  int _batchTotal = 0;
  bool _batchCancelRequested = false;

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
      final d = await context
          .read<InventoryProvider>()
          .assignmentDetail(_houseId, widget.assignmentId);
      if (mounted) setState(() => _detail = d);
    } catch (e) {
      // v1.11.8 F1：整页错误态 detail 也走友好化（SnackBar 同类已收口）
      if (mounted) setState(() => _error = friendlyErrorDetail(e.toString()));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _setResult(InventorySnapshotItem item, String result,
      {String? note}) async {
    setState(() => _busyItemId = item.itemId);
    try {
      await context.read<InventoryProvider>().check(
            _houseId,
            widget.assignmentId,
            itemId: item.itemId,
            result: result,
            note: note,
          );
      if (mounted) await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyErrorDetail(e.toString()))));
      }
    } finally {
      if (mounted) setState(() => _busyItemId = null);
    }
  }

  /// 批量「本空间全部标在位」，再逐个改例外。
  /// v1.11.7 P2：去掉 `_busyItemId='__batch__'` 伪进度；顶部线性进度 + 计数 +
  /// 取消按钮 + 逐项成功/失败汇总；单项 catch 不中断后续项。
  Future<void> _markAllPresent() async {
    final items = _detail?.items ?? [];
    final pending = items.where((i) => !i.deleted && !i.onLoan && i.result != 'present').toList();
    if (pending.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('没有需要标记的物品')),
      );
      return;
    }
    final confirmed = await showActionConfirmDialog(
      context: context,
      title: '全部标在位',
      message: '将 ${pending.length} 件未确认物品标为「在位」，借出中/已删除的不动。',
      confirmLabel: '全部标在位',
    );
    if (confirmed != true || !mounted) return;
    final inventoryProvider = context.read<InventoryProvider>();

    setState(() {
      _batchRunning = true;
      _batchDone = 0;
      _batchTotal = pending.length;
      _batchCancelRequested = false;
    });

    var ok = 0;
    final failed = <String>[];
    for (final item in pending) {
      if (_batchCancelRequested) break; // 取消在项间生效（单项网络请求不受扰）
      try {
        await inventoryProvider.check(
              _houseId,
              widget.assignmentId,
              itemId: item.itemId,
              result: 'present',
            );
        ok++;
      } catch (e) {
        // 单项失败不中断后续项；记录友好文案留汇总
        failed.add('${item.name}（${friendlyErrorDetail(e.toString())}）');
      }
      if (mounted) setState(() => _batchDone++);
    }

    if (mounted) {
      setState(() {
        _batchRunning = false;
      });
      await _load(); // 刷新顶部计数
    }
    if (!mounted) return;
    final cancelled = _batchCancelRequested;
    final base = cancelled
        ? '已取消：成功 $ok 件，失败 ${failed.length} 件'
        : '全部标在位完成：成功 $ok 件，失败 ${failed.length} 件';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          failed.isEmpty ? base : '$base；${failed.join('，')}',
          maxLines: failed.isEmpty ? 1 : 4,
        ),
      ),
    );
  }

  /// 路径①/②统一：拿到一个编码 → resolve-code → 定位快照。
  Future<void> _resolveCode(String raw) async {
    final code = raw.trim();
    if (code.isEmpty) return;
    final resolved = await CodesApi(ApiClient.instance).resolveCode(code);
    if (!resolved.found) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('无法识别该编码')),
        );
      }
      return;
    }
    if (resolved.type == 'item') {
      _locateByItem(resolved.id!);
    } else if (resolved.type == 'space') {
      _locateBySpace(resolved.id!);
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('编码类型不支持')),
        );
      }
    }
  }

  void _locateByItem(String itemId) {
    final item = _detail?.items.where((i) => i.itemId == itemId).toList();
    if (item == null || item.isEmpty) {
      _snack('这件不在本次任务');
      return;
    }
    // 定位到该行并建议标在位（若未确认过）
    final target = item.first;
    if (target.deleted) {
      _snack('「${target.name}」已删除，只能选跳过');
      return;
    }
    if (target.onLoan) {
      _snack('「${target.name}」借出中（在 ${target.borrowerName ?? '他人'} 那里），建议跳过');
      return;
    }
    _setResult(target, 'present');
    _snack('已定位「${target.name}」');
  }

  void _locateBySpace(String spaceId) {
    final cur = _detail?.assignment;
    if (cur == null) return;
    if (cur.spaceId == spaceId) {
      // 空间匹配当前任务 → 提示批量标在位
      _markAllPresent();
      return;
    }
    // 找「我的 + active + 该空间匹配」的其他分派
    final candidates = context
        .read<InventoryProvider>()
        .myAssignments
        .where((a) =>
            a.spaceId == spaceId &&
            a.status != 'done' &&
            a.id != widget.assignmentId)
        .toList();
    if (candidates.isEmpty) {
      _snack('该空间无你的进行中分派');
      return;
    }
    if (candidates.length == 1) {
      _openCheck(candidates.first.id);
      return;
    }
    _pickAssignment(candidates);
  }

  void _pickAssignment(List<InventoryAssignment> candidates) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Text('选择进行中的分派', style: AppText.titleMedium(ctx)),
            ),
            ...candidates.map((a) => ListTile(
                  title: Text('${a.foundCount + a.missingCount + a.skippedCount} / ${a.totalCount} 件已处理'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openCheck(a.id);
                  },
                )),
          ],
        ),
      ),
    );
  }

  void _openCheck(String assignmentId) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => InventoryCheckPage(assignmentId: assignmentId),
      ),
    );
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  /// 路径① 扫码。
  Future<void> _scan() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const _CodeScannerPage()),
    );
    if (code != null && code.isNotEmpty) {
      await _resolveCode(code);
    }
  }

  /// 路径② 手输编码回退。
  Future<void> _manualInput() async {
    final ctrl = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('手工输入编码'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '输入容器/物品编码',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (code != null && code.isNotEmpty) {
      await _resolveCode(code);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('盘点勾选'),
        actions: [
          IconButton(
            tooltip: '扫码',
            onPressed: _scan,
            icon: const Icon(Icons.qr_code_scanner_outlined),
          ),
          IconButton(
            tooltip: '手工输入编码',
            onPressed: _manualInput,
            icon: const Icon(Icons.keyboard_outlined),
          ),
        ],
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return ErrorStateView(
          message: '分派详情加载失败', detail: _error, onRetry: _load);
    }
    final detail = _detail!;
    final a = detail.assignment;
    final items = detail.items;
    final scheme = Theme.of(context).colorScheme;
    return RefreshIndicator(
      onRefresh: _load,
      // v1.13.14 第 6 项：物品行改懒加载（此前一次性构造整张分派清单）
      child: ListView.builder(
        padding: const EdgeInsets.all(AppSpacing.lg),
        itemCount: 4 + items.length,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _statChip(context, '在位 ${a.foundCount}', scheme.primaryContainer),
                        const SizedBox(width: AppSpacing.sm),
                        _statChip(context, '缺失 ${a.missingCount}', scheme.errorContainer),
                        const SizedBox(width: AppSpacing.sm),
                        _statChip(context, '跳过 ${a.skippedCount}', scheme.surfaceContainerHighest),
                        const SizedBox(width: AppSpacing.sm),
                        _statChip(context, '共 ${a.totalCount}', scheme.surfaceContainerLow),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: (_busyItemId != null || _batchRunning)
                            ? null
                            : _markAllPresent,
                        icon: const Icon(Icons.done_all_outlined),
                        label: const Text('本空间全部标在位'),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }
          if (index == 1) return _buildBatchProgress(context);
          if (index == 2) return const SizedBox(height: AppSpacing.md);
          if (index < 3 + items.length) {
            final item = items[index - 3];
            return KeyedSubtree(
              key: ValueKey('inv-check-${item.itemId}'),
              child: _buildItemRow(context, item),
            );
          }
          return const SizedBox(height: AppSpacing.xxl);
        },
      ),
    );
  }

  Widget _buildBatchProgress(BuildContext context) {
    if (!_batchRunning) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '正在批量标记 $_batchDone / $_batchTotal 件',
                      style: AppText.bodyMedium(context),
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _batchCancelRequested = true),
                    child: Text('取消',
                        style: AppText.bodySmall(context)
                            .copyWith(color: scheme.error)),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              LinearProgressIndicator(
                value: _batchTotal == 0 ? null : _batchDone / _batchTotal,
                minHeight: 4,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statChip(BuildContext context, String label, Color color) {
    return Expanded(
      child: Container(
        // v1.11.8 N-P3-3：vertical:6 off-grid → AppSpacing.sm。
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: Center(
          child: Text(label, style: AppText.bodySmall(context)),
        ),
      ),
    );
  }

  Widget _buildItemRow(BuildContext context, InventorySnapshotItem item) {
    final scheme = Theme.of(context).colorScheme;
    final busy = _busyItemId == item.itemId;
    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    item.deleted ? '${item.name}（原物品已删除）' : item.name,
                    style: AppText.bodyMedium(context).copyWith(
                      fontWeight: FontWeight.w600,
                      color: item.deleted
                          ? scheme.onSurfaceVariant
                          : null,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (item.onLoan)
                  Container(
                    padding: const EdgeInsets.symmetric(
                        // v1.11.8 N-P3-3：vertical:2 off-grid → AppSpacing.xs。
                        horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                    child: Text(
                      '在 ${item.borrowerName ?? '他人'} 那里',
                      style: AppText.bodySmall(context)
                          .copyWith(color: scheme.onPrimaryContainer),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '${item.quantity} ${item.unit}',
              style: AppText.bodySmall(context)
                  .copyWith(color: scheme.onSurfaceVariant),
            ),
            // v1.13.13 第 8 项：展示核验人（未检查不显示）
            if (item.checkedByName != null && item.checkedByName!.isNotEmpty)
              Text('核验：${item.checkedByName}',
                  style: AppText.bodySmall(context)
                      .copyWith(color: scheme.onSurfaceVariant)),
            if (item.checkedNote != null && item.checkedNote!.isNotEmpty)
              Text('备注：${item.checkedNote}',
                  style: AppText.bodySmall(context)
                      .copyWith(color: scheme.onSurfaceVariant)),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: _resultButton(context, item, 'present', Icons.check_circle_outline,
                      '在位', scheme.primary),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: _resultButton(context, item, 'missing', Icons.cancel_outlined,
                      '缺失', scheme.error),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: _resultButton(context, item, 'skipped', Icons.skip_next_outlined,
                      '跳过', AppColors.of(context).warning),
                ),
              ],
            ),
            if (busy) const LinearProgressIndicator(minHeight: 2),
          ],
        ),
      ),
    );
  }

  Widget _resultButton(BuildContext context, InventorySnapshotItem item,
      String result, IconData icon, String label, Color activeColor) {
    final selected = item.result == result;
    final disabled = item.deleted && result != 'skipped';
    final color = selected ? activeColor : Theme.of(context).colorScheme.onSurfaceVariant;
    // v1.11.8 N15：补 selected 语义——原来三态只靠颜色编码，
    // 读屏读不出「在位/缺失/跳过」当前选中项（视觉已四重编码，读屏缺）。
    return Semantics(
      selected: selected,
      child: OutlinedButton.icon(
        onPressed: (_busyItemId != null || _batchRunning || disabled)
            ? null
            : () => _setResult(item, result),
        style: OutlinedButton.styleFrom(
          foregroundColor: color,
          side: BorderSide(color: selected ? activeColor : Theme.of(context).colorScheme.outlineVariant),
          backgroundColor: selected ? activeColor.withValues(alpha: AppDataPalette.tintSubtle) : null,
        ),
        icon: Icon(icon, size: AppIconSize.sm),
        label: Text(label, style: AppText.bodySmall(context)),
      ),
    );
  }
}

/// 只读原始二维码（返回原始文本），带「手输编码」回退按钮（§3.2.1 路径②）。
class _CodeScannerPage extends StatefulWidget {
  const _CodeScannerPage();

  @override
  State<_CodeScannerPage> createState() => _CodeScannerPageState();
}

class _CodeScannerPageState extends State<_CodeScannerPage> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    formats: [BarcodeFormat.qrCode],
  );
  bool _hasScanned = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_hasScanned) return;
    final raw = capture.barcodes.isEmpty ? null : capture.barcodes.first.rawValue;
    if (raw == null || raw.isEmpty) return;
    _hasScanned = true;
    _controller.stop();
    // v1.15.4 W4：盘点扫码成功轻触觉
    HapticFeedback.selectionClick();
    Navigator.pop(context, raw);
  }

  Future<void> _manual() async {
    final ctrl = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('手工输入编码'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '输入容器/物品编码',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (code != null && code.isNotEmpty && mounted) {
      Navigator.pop(context, code);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('扫描编码'),
        actions: [
          TextButton.icon(
            onPressed: _manual,
            icon: const Icon(Icons.keyboard_outlined),
            label: const Text('手输编码'),
          ),
        ],
      ),
      body: Stack(
        children: [
          MobileScanner(controller: _controller, onDetect: _onDetect),
          Align(
            alignment: Alignment.topCenter,
            child: SafeArea(
              child: Container(
                margin: const EdgeInsets.all(AppSpacing.lg),
                padding: const EdgeInsets.symmetric(
                    // v1.11.8 N-P3-3：vertical:10 off-grid → AppSpacing.sm。
                    horizontal: AppSpacing.lg, vertical: AppSpacing.sm),
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .surface
                      .withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: const Text('对准容器 / 箱柜 / 物品上的简物码'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
