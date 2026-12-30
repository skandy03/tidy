import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/family_barcode_provider.dart';
import '../providers/house_provider.dart';
import '../providers/settings_provider.dart';
import '../theme/app_icon_size.dart';
import '../theme/app_spacing.dart';
import '../theme/app_text.dart';
import 'app_section_title.dart';
import 'unsaved_guard.dart';

/// v1.12.0 C3：扫码双路开关 + 家庭公用扫码源配置（屋主可写、成员只读）。
class FamilyBarcodeCard extends StatefulWidget {
  const FamilyBarcodeCard({super.key});

  @override
  State<FamilyBarcodeCard> createState() => _FamilyBarcodeCardState();
}

class _FamilyBarcodeCardState extends State<FamilyBarcodeCard>
    with UnsavedGuardContributor<FamilyBarcodeCard> {
  static const _sources = ['apizero', 'apizero-pro', 'apibyte', 'rollapi', 'none'];
  static const _keySources = ['apizero', 'apizero-pro', 'apibyte', 'rollapi'];

  final Map<String, TextEditingController> _keys = {
    for (final k in _keySources) k: TextEditingController(),
  };
  String _primary = 'apizero';
  String _backup = 'apizero-pro';
  bool _intlEnabled = true;
  bool _upcEnabled = false;
  bool _busy = false;

  // v1.13.0 F：配置版本号回填。load() 先赋 _houseId 再 await，仅比 houseId
  // 会在刷新时过早 return，服务端值永远不落卡；改按版本号 + 无未保存编辑守卫。
  int _lastSyncedVersion = -1;
  bool _dirty = false;

  @override
  void dispose() {
    for (final c in _keys.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// v1.15.0 A2：区块可编辑状态快照（主源/备源/开关/Key 输入）。
  @override
  String unsavedSignature() => [
        _primary,
        _backup,
        _intlEnabled,
        _upcEnabled,
        ..._keySources.map((k) => _keys[k]!.text),
      ].join('§');

  /// 记录一次用户编辑（置 dirty，防止后台刷新覆盖未保存改动）。
  void _markDirty(void Function() change) {
    setState(() {
      _dirty = true;
      change();
    });
  }

  void _syncFrom(FamilyBarcodeProvider fp) {
    if (_busy || _dirty) return;
    if (_lastSyncedVersion == fp.configVersion) return;
    _lastSyncedVersion = fp.configVersion;
    // 首次构建期间直接赋初值（不调 setState，避免在 build 中 markNeedsBuild）
    _primary = fp.primary;
    _backup = fp.backup;
    _intlEnabled = fp.intlEnabled;
    _upcEnabled = fp.upcEnabled;
    for (final k in _keySources) {
      _keys[k]!.clear();
    }
    // v1.15.0 A2：服务端值回填后打基线（此后的编辑才算未保存）
    captureContributorBaseline();
  }

  // v1.15.0 R24③：Key 输入框明文/遮蔽切换（默认遮蔽）
  bool _obscureKeys = true;

  Future<void> _save(FamilyBarcodeProvider fp) async {
    final changed = <String, String>{};
    for (final k in _keySources) {
      final v = _keys[k]!.text.trim();
      if (v.isNotEmpty) changed[k] = v;
    }
    setState(() => _busy = true);
    final ok = await fp.save(
      primary: _primary,
      backup: _backup,
      intlEnabled: _intlEnabled,
      upcEnabled: _upcEnabled,
      keys: changed,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) _dirty = false; // 保存成功才清脏标记；失败保留用户编辑
    });
    for (final c in _keys.values) {
      c.clear();
    }
    if (ok) clearContributorDirty(); // v1.15.0 A2：保存成功即清脏
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(ok ? '家庭扫码源已保存' : '保存失败，请检查网络或权限')),
    );
  }

  Future<void> _test(FamilyBarcodeProvider fp) async {
    // v1.15.0 R24③：自检按「已保存配置」在服务端执行——有未保存修改时先问一句
    if (_dirty) {
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('测试使用已保存的配置'),
          content: const Text('当前有未保存的修改（含 Key），直接测试不会包含它们。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('保存并测试'),
            ),
          ],
        ),
      );
      if (!mounted || go != true) return;
      await _save(fp);
      if (!mounted) return;
    }
    setState(() => _busy = true);
    final msg = await fp.test();
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg ?? '自检失败')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sp = context.watch<SettingsProvider>();
    final fp = context.watch<FamilyBarcodeProvider>();
    final houseId = context.watch<HouseProvider>().currentHouse?.id;
    _syncFrom(fp);
    final localReady = sp.isLocalBarcodeAvailable;
    final serverReady = fp.configured;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AppSectionTitle('扫码线路', first: true),
        Card(
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('本机线路'),
                subtitle: Text(localReady ? '已就绪（本机 Key / 国际源可用）' : '未配置 Key'),
                value: sp.barcodeUseLocal,
                onChanged: sp.setBarcodeUseLocal,
              ),
              SwitchListTile(
                title: const Text('服务器线路'),
                subtitle: Text(serverReady ? '家庭已配置公用扫码源' : '家庭未配置（屋主可在下方设置）'),
                value: sp.barcodeUseServer,
                onChanged: sp.setBarcodeUseServer,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.md),
                child: Text(
                  '双勾：先本机、未命中或异常自动转服务器；单勾：只走该路；全不选：扫码后直接手工录入。',
                  style: AppText.bodySmall(context).copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.xl),
        const AppSectionTitle('家庭公用扫码源'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  fp.isOwner ? '全家人共用，Key 只保存在 NAS 服务端' : '由屋主配置，成员只读',
                  style: AppText.bodySmall(context).copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: AppSpacing.md),
                DropdownButtonFormField<String>(
                  decoration: const InputDecoration(labelText: '主源', isDense: true),
                  initialValue: _primary,
                  items: _sources
                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                      .toList(),
                  onChanged: fp.isOwner && !_busy
                      ? (v) => _markDirty(() => _primary = v ?? 'apizero')
                      : null,
                ),
                const SizedBox(height: AppSpacing.sm),
                DropdownButtonFormField<String>(
                  decoration: const InputDecoration(labelText: '备用源', isDense: true),
                  initialValue: _backup,
                  items: _sources
                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                      .toList(),
                  onChanged: fp.isOwner && !_busy
                      ? (v) => _markDirty(() => _backup = v ?? 'apizero-pro')
                      : null,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('国际源（OFF 四库）'),
                  value: _intlEnabled,
                  onChanged: fp.isOwner && !_busy
                      ? (v) => _markDirty(() => _intlEnabled = v)
                      : null,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('UPCitemdb 兜底'),
                  subtitle: const Text('经 NAS 中转，需出口可达'),
                  value: _upcEnabled,
                  onChanged: fp.isOwner && !_busy
                      ? (v) => _markDirty(() => _upcEnabled = v)
                      : null,
                ),
                if (fp.isOwner) ...[
                  const SizedBox(height: AppSpacing.sm),
                  ..._keySources.map((k) => Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                        child: TextField(
                          controller: _keys[k],
                          // v1.15.0 R24③：默认遮蔽，可点眼睛切换明文核对 Key
                          obscureText: _obscureKeys,
                          enabled: !_busy,
                          onChanged: (_) => setState(() => _dirty = true),
                          decoration: InputDecoration(
                            labelText: '$k Key',
                            hintText: (fp.hasKey[k] ?? false)
                                ? '******（已保存，留空不改）'
                                : '未配置',
                            isDense: true,
                            suffixIcon: IconButton(
                              tooltip: _obscureKeys ? '显示 Key' : '隐藏 Key',
                              onPressed: () =>
                                  setState(() => _obscureKeys = !_obscureKeys),
                              icon: Icon(
                                _obscureKeys
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                                size: AppIconSize.md,
                              ),
                            ),
                          ),
                        ),
                      )),
                  const SizedBox(height: AppSpacing.sm),
                  Row(
                    children: [
                      FilledButton(
                        onPressed: _busy || houseId == null ? null : () => _save(fp),
                        child: Text(_busy ? '处理中…' : '保存'),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      OutlinedButton(
                        onPressed: _busy || houseId == null ? null : () => _test(fp),
                        child: const Text('测试'),
                      ),
                    ],
                  ),
                ] else ...[
                  Text(
                    '当前配置：主源 ${fp.primary} / 备源 ${fp.backup}，'
                    '国际源 ${fp.intlEnabled ? '开' : '关'}，UPC ${fp.upcEnabled ? '开' : '关'}',
                    style: AppText.bodySmall(context),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
