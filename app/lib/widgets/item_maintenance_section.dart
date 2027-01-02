import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../providers/item_provider.dart';
import '../theme/app_spacing.dart';
import '../theme/app_text.dart';
import '../utils/maintenance_cycle.dart';
import 'error_state_view.dart';
import '../theme/app_icon_size.dart';
import 'section_card_header.dart';
import 'unsaved_guard.dart';

/// v1.12.0 D2：详情页「周期维护」独立区（不设置 / 每周 / 每月 / 每季 / 每年）。
///
/// 全部数据存 item_attributes 的 `_maintenance_*` 伪键，绝不写 Item.customAttributes。
/// 保存走「读完整 map → 改键 → 整表替换」，非维护动态属性原样带走。
class ItemMaintenanceSection extends StatefulWidget {
  final Item item;
  final bool canEdit;

  const ItemMaintenanceSection({
    super.key,
    required this.item,
    required this.canEdit,
  });

  @override
  State<ItemMaintenanceSection> createState() => _ItemMaintenanceSectionState();
}

class _ItemMaintenanceSectionState extends State<ItemMaintenanceSection>
    with UnsavedGuardContributor<ItemMaintenanceSection> {
  Map<String, String> _attrs = {};
  final _labelController = TextEditingController();
  String _interval = '';
  bool _loading = true;
  bool _busy = false;
  // v1.13.0 D：属性加载失败标记——失败时禁止保存（防止基于空 _attrs 覆盖低库存等键）
  bool _loadError = false;

  @override
  void initState() {
    super.initState();
    _labelController.text = '';
    _load();
  }

  // ---- v1.15.0 A2：未保存保护（周期与标签改了未保存就返回会被拦下）----
  @override
  String unsavedSignature() => '$_interval§${_labelController.text}';

  @override
  void dispose() {
    _labelController.dispose();
    super.dispose();
  }

  Future<void> _load({bool retrying = false}) async {
    if (retrying && mounted) {
      setState(() {
        _busy = true;
        _loadError = false;
      });
    }
    try {
      final attrs = await context.read<ItemProvider>().getItemAttributes(widget.item.id);
      if (!mounted) return;
      setState(() {
        _attrs = attrs;
        _interval = attrs[maintenanceIntervalKey] ?? '';
        _labelController.text = attrs[maintenanceLabelKey] ?? '';
        _loading = false;
        _busy = false;
      });
      // v1.15.0 A2：装载完成后打基线快照
      captureContributorBaseline();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = true;
        _busy = false;
      });
    }
  }

  Future<void> _save({String? markDoneToday}) async {
    if (_busy || !widget.canEdit) return;
    // v1.13.0 D：加载失败时禁止保存——否则会用空 _attrs 生成只含维护键的载荷，
    // 把低库存等非维护键一并抹掉（P1-1 兜底）。
    if (_loadError) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('属性加载失败，无法保存设置，请重试')),
        );
      }
      return;
    }
    setState(() => _busy = true);
    try {
      // v1.13.0 D：保存前重读全量属性（保全低库存等非维护键），
      // 避免基于陈旧/空 _attrs 覆盖并发变更或加载失败后的空数据。
      final itemProvider = context.read<ItemProvider>();
      final existing = await itemProvider.getItemAttributes(widget.item.id);
      final full = Map<String, String>.from(existing);
      // v1.13.0 C 批 P1-1：服务端改 merge-upsert，「不发键=保留」，清空/关闭必须传空值才删除（§四.1）。
      if (_interval.isEmpty) {
        full[maintenanceIntervalKey] = '';
      } else {
        full[maintenanceIntervalKey] = _interval;
      }
      final label = _labelController.text.trim();
      if (label.isEmpty) {
        full[maintenanceLabelKey] = '';
      } else {
        full[maintenanceLabelKey] = label.length > 20 ? label.substring(0, 20) : label;
      }
      if (markDoneToday != null) {
        full[maintenanceLastDoneKey] = markDoneToday;
      }
      // 周期关闭时同时清掉上次完成日，避免下次开启直接沿用旧日期
      if (_interval.isEmpty) {
        full[maintenanceLastDoneKey] = '';
      }
      await itemProvider.replaceItemAttributes(widget.item.id, full);
      if (!mounted) return;
      setState(() => _attrs = full);
      // v1.15.0 A2：保存成功即清脏
      clearContributorDirty();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(markDoneToday != null ? '已记录本次完成' : '周期维护设置已保存')),
      );
    } catch (e) {
      if (mounted) {
        showFriendlyError(context, e.toString(), prefix: '保存失败：');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const SizedBox.shrink();
    final lastDone = _attrs[maintenanceLastDoneKey];
    final next = nextMaintenanceDate(widget.item, _attrs);
    final label = _attrs[maintenanceLabelKey];
    final displayTitle = (label != null && label.trim().isNotEmpty)
        ? '周期维护 · ${label.trim()}'
        : '周期维护';

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionCardHeader(
              icon: Icons.autorenew_outlined,
              title: displayTitle,
              trailing: next != null
                  ? Text(
                      '下次 ${_fmt(next)}',
                      style: AppText.bodySmall(context).copyWith(
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    )
                  : null,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '上次完成：${lastDone == null || lastDone.isEmpty ? '未记录' : lastDone}',
              style: AppText.bodySmall(context),
            ),
            // v1.13.0 D：加载失败显示错误态（不再给出可能误保存的表单/按钮）
            if (_loadError) ...[
              const SizedBox(height: AppSpacing.sm),
              // v1.15.0 R24②：独立重试（原来只能返回上一页再进来）
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '属性加载失败，无法编辑周期维护',
                      style: AppText.bodySmall(context)
                          .copyWith(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
                  TextButton(
                    onPressed: _busy ? null : () => _load(retrying: true),
                    child: const Text('重试'),
                  ),
                ],
              ),
            ] else if (!widget.canEdit) ...[
              const SizedBox(height: AppSpacing.xs),
              Text('周期：${maintenanceIntervalLabel(_interval)}', style: AppText.bodySmall(context)),
            ] else ...[
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _interval,
                      decoration: const InputDecoration(
                        labelText: '维护周期',
                        isDense: true,
                      ),
                      items: [
                        for (final opt in [
                          ('', '不设置'),
                          ('week', '每周'),
                          ('month', '每月'),
                          ('quarter', '每季'),
                          ('year', '每年'),
                        ])
                          DropdownMenuItem(value: opt.$1, child: Text(opt.$2)),
                      ],
                      onChanged: _busy
                          ? null
                          : (v) => setState(() => _interval = v ?? ''),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  // 「已完成」走同一个 _save：周期 / 标签 / 上次完成日一并提交，
                  // 不存在「点了已完成却把未保存的周期或标签丢掉」的情况（v1.15.0 A2 核对）。
                  OutlinedButton.icon(
                    onPressed: (_busy || _interval.isEmpty) ? null : () => _save(markDoneToday: todayYmd()),
                    // v1.15.0 R24②：按钮命中区补到 48dp
                    style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48)),
                    icon: const Icon(Icons.check_circle_outline, size: AppIconSize.sm),
                    label: const Text('已完成'),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              TextField(
                controller: _labelController,
                enabled: !_busy,
                maxLength: 20,
                decoration: const InputDecoration(
                  labelText: '提醒标签（可选，如换滤芯 / 换电池）',
                  isDense: true,
                  counterText: '',
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonal(
                  onPressed: _busy ? null : () => _save(),
                  // v1.16 V1-1c：tonal 保留 secondaryContainer。
                  style: FilledButton.styleFrom(
                    backgroundColor:
                        Theme.of(context).colorScheme.secondaryContainer,
                    foregroundColor:
                        Theme.of(context).colorScheme.onSecondaryContainer,
                    minimumSize: const Size(0, 48),
                  ),
                  child: const Text('保存设置'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _fmt(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}
