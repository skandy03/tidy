import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/house_provider.dart';
import '../pages/profile/invite_scanner_page.dart';
import '../../theme/app_text.dart';
import '../theme/app_spacing.dart';
import '../../utils/tap_throttle.dart';
import 'error_state_view.dart';
import '../theme/app_icon_size.dart';

/// v6 家庭共享空态引导（计划 5.1 ★ 空列表不自动建家）：
/// 登录成功但尚未加入/创建任何家庭时显示三个入口——
/// 「扫邀请码加入」「输入邀请码加入」「创建我的家庭」。
/// 用户点了才创建/加入，避免被移出成员打开 App 凭空冒出新家庭。
/// v1.13.12 第 9 项：加入入口 500ms 防连点（本组件无状态，用模块级节流器）。
final TapThrottle _joinEntryThrottle = TapThrottle();

class NoHouseGuideView extends StatelessWidget {
  const NoHouseGuideView({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.xxl),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.home_outlined, size: AppIconSize.display, color: cs.outline),
            const SizedBox(height: AppSpacing.lg),
            Text('还没有加入任何家庭', style: AppText.titleLarge(context)),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '加入家人的家庭一起整理物品，\n或创建一个属于你的新家庭',
              textAlign: TextAlign.center,
              style: AppText.bodyMedium(context)
                  .copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.xxl),
            // v1.13.14 第 2 项：新账号先引导「创建家庭」为主按钮
            // （此前主推扫码加入、创建排第三，注册完容易卡在无家可归）
            SizedBox(
              width: 220,
              child: FilledButton.icon(
                onPressed: () => _createHouse(context),
                icon: const Icon(Icons.add_home_outlined),
                label: const Text('创建我的家庭'),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            SizedBox(
              width: 220,
              child: OutlinedButton.icon(
                onPressed: () => _scanJoin(context),
                icon: const Icon(Icons.qr_code_scanner_outlined),
                label: const Text('扫邀请码加入'),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            SizedBox(
              width: 220,
              child: OutlinedButton.icon(
                onPressed: () => _inputJoin(context),
                icon: const Icon(Icons.keyboard_outlined),
                label: const Text('输入邀请码加入'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _scanJoin(BuildContext context) async {
    if (!_joinEntryThrottle.allow()) return;
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const InviteScannerPage()),
    );
    if (code == null || code.isEmpty || !context.mounted) return;
    await _join(context, code);
  }

  Future<void> _inputJoin(BuildContext context) async {
    if (!_joinEntryThrottle.allow()) return;
    // v1.11.8 N7：空串不再静默 pop（原来点了没反应），改由弹窗 inline errorText 提示。
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => _InputConfirmDialog(
        title: '加入已有家庭',
        labelText: '邀请码',
        hintText: '屋主分享的 6 位邀请码',
        confirmLabel: '加入',
        // v1.13.15 G9：服务端 v1.13.12 起新邀请码 6 位（INVITE_CODE_LEN=6），
        // 旧上限 4 会把 6 位码截断；上限 6 同时兼容存量 4 位码输入。
        maxLength: 6,
        capitalization: TextCapitalization.characters,
        validator: (v) => v.isEmpty ? '请输入邀请码' : null,
      ),
    );
    final normalized = code?.trim().toUpperCase();
    if (normalized == null || normalized.isEmpty || !context.mounted) return;
    await _join(context, normalized);
  }

  Future<void> _join(BuildContext context, String code) async {
    // await 前捕获 messenger/colorScheme（use_build_context_synchronously）
    final messenger = ScaffoldMessenger.of(context);
    final errorBg = Theme.of(context).colorScheme.error;
    final houseProvider = context.read<HouseProvider>();
    String houseName = '';
    try {
      final house = await houseProvider.joinHouseByInvite(code);
      houseName = house.name;
      if (!context.mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('已加入家庭"$houseName"')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(
        content: Text('加入失败：${friendlyErrorDetail(e.toString())}'),
        backgroundColor: errorBg,
      ));
    }
  }

  Future<void> _createHouse(BuildContext context) async {
    // v1.11.8 N7：家庭名空输入不再无反馈，改由弹窗 inline errorText 提示。
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => _InputConfirmDialog(
        title: '创建我的家庭',
        labelText: '家庭名称',
        hintText: '例如：我的家',
        confirmLabel: '创建',
        validator: (v) => v.isEmpty ? '请输入家庭名称' : null,
      ),
    );
    if (name == null || name.isEmpty || !context.mounted) return;
    await _createAndNotify(context, name);
  }

  /// v1.11.8 N7：创建失败 SnackBar 带「重试」Action——原来只有一句"请稍后重试"，
  /// 用户要退出重进才能再试。重试沿用已捕获的 messenger / errorBg / onError，
  /// 避免 action 回调里再次解析 context。
  Future<void> _createAndNotify(BuildContext context, String name) async {
    final messenger = ScaffoldMessenger.of(context);
    final errorBg = Theme.of(context).colorScheme.error;
    final onError = Theme.of(context).colorScheme.onError;
    final houseProvider = context.read<HouseProvider>();
    try {
      await houseProvider.createHouse(name);
      if (!context.mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('已创建"$name"')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(
        content: Text('创建失败：${friendlyErrorDetail(e.toString())}'),
        backgroundColor: errorBg,
        action: SnackBarAction(
          label: '重试',
          textColor: onError,
          onPressed: () => _createAndNotify(context, name),
        ),
      ));
    }
  }
}

/// v1.11.8 N7：单输入确认弹窗（邀请码 / 家庭名称共用）。
/// 抽成 StatefulWidget 以便把「空输入」从静默 pop 改成 inline errorText——
/// 原来邀请码空串会静默 pop（外层又判空 return），家庭名空输入则完全无反馈，
/// 两种都表现为"点了没反应"。
class _InputConfirmDialog extends StatefulWidget {
  const _InputConfirmDialog({
    required this.title,
    required this.labelText,
    required this.hintText,
    required this.confirmLabel,
    required this.validator,
    this.maxLength,
    this.capitalization = TextCapitalization.none,
  });

  final String title;
  final String labelText;
  final String hintText;
  final String confirmLabel;
  final String? Function(String value) validator;
  final int? maxLength;
  final TextCapitalization capitalization;

  @override
  State<_InputConfirmDialog> createState() => _InputConfirmDialogState();
}

class _InputConfirmDialogState extends State<_InputConfirmDialog> {
  late final TextEditingController _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text.trim();
    final err = widget.validator(value);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: widget.maxLength,
        textCapitalization: widget.capitalization,
        decoration: InputDecoration(
          labelText: widget.labelText,
          hintText: widget.hintText,
          errorText: _error,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
