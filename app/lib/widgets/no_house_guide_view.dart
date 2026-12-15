import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/house_provider.dart';
import '../pages/profile/invite_scanner_page.dart';
import '../../theme/app_text.dart';
import '../theme/app_spacing.dart';

/// v6 家庭共享空态引导（计划 5.1 ★ 空列表不自动建家）：
/// 登录成功但尚未加入/创建任何家庭时显示三个入口——
/// 「扫邀请码加入」「输入邀请码加入」「创建我的家庭」。
/// 用户点了才创建/加入，避免被移出成员打开 App 凭空冒出新家庭。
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
            Icon(Icons.home_outlined, size: 64, color: cs.outline),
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
            SizedBox(
              width: 220,
              child: FilledButton.icon(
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
            const SizedBox(height: AppSpacing.md),
            SizedBox(
              width: 220,
              child: OutlinedButton.icon(
                onPressed: () => _createHouse(context),
                icon: const Icon(Icons.add_home_outlined),
                label: const Text('创建我的家庭'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _scanJoin(BuildContext context) async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const InviteScannerPage()),
    );
    if (code == null || code.isEmpty || !context.mounted) return;
    await _join(context, code);
  }

  Future<void> _inputJoin(BuildContext context) async {
    final controller = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('加入已有家庭'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 4,
          decoration: const InputDecoration(
            labelText: '邀请码',
            hintText: '屋主分享的 4 位邀请码',
          ),
          textCapitalization: TextCapitalization.characters,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(ctx, controller.text.trim().toUpperCase()),
            child: const Text('加入'),
          ),
        ],
      ),
    );
    if (code == null || code.isEmpty || !context.mounted) return;
    await _join(context, code);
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
        content: Text('加入失败：${_friendly(e)}'),
        backgroundColor: errorBg,
      ));
    }
  }

  Future<void> _createHouse(BuildContext context) async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('创建我的家庭'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '家庭名称',
            hintText: '例如：我的家',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final n = controller.text.trim();
              if (n.isNotEmpty) Navigator.pop(ctx, n);
            },
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final errorBg = Theme.of(context).colorScheme.error;
    final houseProvider = context.read<HouseProvider>();
    try {
      await houseProvider.createHouse(name);
      if (!context.mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('已创建"$name"')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(
        content: const Text('创建失败，请稍后重试'),
        backgroundColor: errorBg,
      ));
    }
  }

  String _friendly(Object e) {
    final s = e.toString();
    // ApiClient 抛出的 Exception(message) 去掉包装
    if (s.startsWith('Exception: ')) return s.substring('Exception: '.length);
    return s;
  }
}
