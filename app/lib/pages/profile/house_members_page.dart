import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../api/api_client.dart';
import '../../api/family_api.dart';
import '../../providers/house_provider.dart';
import '../../providers/server_settings_provider.dart';
import '../../theme/app_text.dart';
import '../../theme/app_spacing.dart';
import '../../utils/invite_quota.dart';
import '../../utils/server_time.dart';
import '../../utils/tap_throttle.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/member_avatar.dart';
import '../../widgets/owner_transfer_confirm_dialog.dart';
import '../../theme/app_icon_size.dart';

/// v6 家庭成员管理页（计划 5.3）：
/// - 成员列表（全员可见；owner 可改角色/移除）
/// - 邀请管理（仅 owner；6 位邀请码 + QR + 有效期 + 已加入回执）
/// v1.8.3 C：家庭动态独立为 family_activity_page.dart，本页只剩成员/邀请两 tab。
class HouseMembersPage extends StatefulWidget {
  final String houseId;
  final String houseName;
  /// 初始 Tab（0=成员 1=邀请，仅 owner 有邀请 tab）。
  /// v1.8.3 C：家庭动态已独立成页，本页不再有动态 tab。
  final int initialTabIndex;

  const HouseMembersPage({
    super.key,
    required this.houseId,
    required this.houseName,
    this.initialTabIndex = 0,
  });

  @override
  State<HouseMembersPage> createState() => _HouseMembersPageState();
}

class _HouseMembersPageState extends State<HouseMembersPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final TabController _tabController;
  late final FamilyApi _familyApi;

  /// v1.13.12 第 9 项：生成/撤销邀请码 500ms 防连点。
  final TapThrottle _inviteThrottle = TapThrottle();

  /// v1.13.13 第 5 项（A8）：邀请码复制后 60 秒自动从剪贴板清除（仅前台计时，
  /// 退后台立即清），避免邀请码长期滞留被其他 App 读取。
  static const Duration inviteClipboardTtl = Duration(seconds: 60);
  Timer? _inviteClipboardTimer;
  String? _copiedInviteCode;

  List<Map<String, dynamic>> _members = [];
  List<Map<String, dynamic>> _invites = [];
  bool _loading = true;
  String? _error;
  String _myUserId = '';

  @override
  void initState() {
    super.initState();
    final isOwner = context.read<HouseProvider>().isOwner;
    final tabCount = isOwner ? 2 : 1;
    _tabController = TabController(
      length: tabCount,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, tabCount - 1),
    );
    _familyApi = FamilyApi(ApiClient.instance);
    WidgetsBinding.instance.addObserver(this);
    _loadAll();
  }

  @override
  void dispose() {
    _inviteClipboardTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _tabController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 退到后台立即清（不等 60 秒）：邀请码等同入家凭证，不在后台停留期间滞留剪贴板
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      _clearCopiedInviteCode();
    }
  }

  Future<void> _copyInviteCode(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    _inviteClipboardTimer?.cancel();
    _copiedInviteCode = code;
    _inviteClipboardTimer = Timer(inviteClipboardTtl, _clearCopiedInviteCode);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已复制邀请码 $code，复制后请尽快粘贴（60 秒后自动清除）')),
      );
    }
  }

  Future<void> _clearCopiedInviteCode() async {
    _inviteClipboardTimer?.cancel();
    _inviteClipboardTimer = null;
    final code = _copiedInviteCode;
    _copiedInviteCode = null;
    if (code == null) return;
    try {
      // 只清「仍是本次复制的邀请码」的剪贴板内容，不误清用户之后复制的东西
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (data?.text == code) {
        await Clipboard.setData(const ClipboardData(text: ''));
      }
    } catch (_) {
      // 剪贴板不可用（无焦点 / 平台异常）时忽略，不打扰用户
    }
  }

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final username = context.read<ServerSettingsProvider>().username;
      final isOwner = context.read<HouseProvider>().isOwner;
      _members = await _familyApi.members(widget.houseId);
      // 我的 user_id：members 里按当前用户名匹配（/api/auth/me 也有，免多发一请求）
      final mine = _members.where((m) => m['username'] == username).toList();
      _myUserId = mine.isNotEmpty ? (mine.first['user_id']?.toString() ?? '') : '';
      if (isOwner) {
        _invites = await _familyApi.invites(widget.houseId);
      }
    } catch (e) {
      _error = friendlyErrorDetail(e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  // ---------- 成员列表 ----------

  Widget _roleBadge(String role) {
    final cs = Theme.of(context).colorScheme;
    final (label, bg, fg) = switch (role) {
      'owner' => ('屋主', cs.primary, cs.onPrimary),
      'editor' => ('成员', cs.primaryContainer, cs.onPrimaryContainer),
      _ => ('查看', cs.surfaceContainerHighest, cs.onSurfaceVariant),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(AppRadius.pill)),
      child: Text(label, style: AppText.labelSmall(context).copyWith(color: fg)),
    );
  }

  String _roleText(String role) => switch (role) {
        'owner' => '屋主',
        'editor' => '成员',
        _ => '查看',
      };

  Future<void> _showMemberActions(Map<String, dynamic> m) async {
    final isOwner = context.read<HouseProvider>().isOwner;
    final userId = m['user_id']?.toString() ?? '';
    final isSelf = userId == _myUserId;

    // v1.9.1：非 owner 只能操作自己——自助改昵称 / 退出家庭；点他人无操作。
    if (!isOwner) {
      if (!isSelf) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('只有屋主可以管理其他成员')),
        );
        return;
      }
      final action = await showModalBottomSheet<String>(
        context: context,
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.badge_outlined),
                title: const Text('修改我的家庭昵称'),
                onTap: () => Navigator.pop(ctx, 'rename'),
              ),
              ListTile(
                leading: Icon(Icons.logout_outlined, color: Theme.of(ctx).colorScheme.error),
                title: Text('退出此家庭',
                    style: AppText.bodyLarge(ctx).copyWith(color: Theme.of(ctx).colorScheme.error)),
                onTap: () => Navigator.pop(ctx, 'leave'),
              ),
            ],
          ),
        ),
      );
      if (action == 'rename') {
        await _renameMember(m, userId);
      } else if (action == 'leave') {
        await _leaveHouse();
      }
      return;
    }

    // owner 点自己：改为「改我的家庭昵称」，角色由屋主管理不再提示。
    if (isSelf) {
      final action = await showModalBottomSheet<String>(
        context: context,
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.badge_outlined),
                title: const Text('修改我的家庭昵称'),
                onTap: () => Navigator.pop(ctx, 'rename'),
              ),
              ListTile(
                leading: const Icon(Icons.admin_panel_settings_outlined),
                title: const Text('转移屋主给其他成员'),
                onTap: () => Navigator.pop(ctx, 'pick_transfer'),
              ),
            ],
          ),
        ),
      );
      if (action == 'rename') {
        await _renameMember(m, userId);
      } else if (action == 'pick_transfer') {
        await _pickTransferTarget();
      }
      return;
    }

    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(m['role'] == 'editor' ? '改为「查看」（只读）' : '改为「成员」（可编辑）'),
              onTap: () => Navigator.pop(ctx, 'role'),
            ),
            ListTile(
              leading: const Icon(Icons.badge_outlined),
              title: const Text('修改家庭内昵称'),
              onTap: () => Navigator.pop(ctx, 'rename'),
            ),
            ListTile(
              leading: const Icon(Icons.admin_panel_settings_outlined),
              title: const Text('转移屋主给他'),
              onTap: () => Navigator.pop(ctx, 'transfer'),
            ),
            ListTile(
              leading: Icon(Icons.person_remove_outlined,
                  color: Theme.of(ctx).colorScheme.error),
              title: Text('移除成员',
                  style: AppText.bodyLarge(ctx).copyWith(color: Theme.of(ctx).colorScheme.error)),
              onTap: () => Navigator.pop(ctx, 'remove'),
            ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    try {
      if (action == 'role') {
        final newRole = m['role'] == 'editor' ? 'viewer' : 'editor';
        await _familyApi.patchMember(widget.houseId, userId, role: newRole);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已改为${_roleText(newRole)}；对方下次操作将按新角色执行')),
        );
      } else if (action == 'rename') {
        await _renameMember(m, userId);
      } else if (action == 'transfer') {
        await _doTransfer(m);
      } else if (action == 'remove') {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('移除成员'),
            content: Text('移除「${memberDisplayName(m)}」后，其账号将立即失去本家庭全部访问权限（需重新登录）。确定？'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(ctx).colorScheme.error,
                ),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('移除'),
              ),
            ],
          ),
        );
        if (ok != true) return;
        await _familyApi.removeMember(widget.houseId, userId);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已移除成员')),
        );
      }
      await _loadAll();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyErrorDetail(e.toString()))));
      }
    }
  }

  /// v1.9.1：改显示名（本人自助 or owner 改他人，统一走 patchMember 的 display_name 分支）。
  Future<void> _renameMember(Map<String, dynamic> m, String userId) async {
    final controller = TextEditingController(text: m['display_name']?.toString() ?? '');
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('家庭内昵称'),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null) return;
    try {
      await _familyApi.patchMember(widget.houseId, userId, displayName: name);
      if (mounted) await _loadAll();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyErrorDetail(e.toString()))));
      }
    }
  }

  /// v1.9.1：owner 点自己时先挑一个转移目标（排除自己）。
  Future<void> _pickTransferTarget() async {
    final targets = _members.where((m) => m['user_id']?.toString() != _myUserId).toList();
    if (targets.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('家庭内暂无可接收屋主的成员，请先邀请成员')),
        );
      }
      return;
    }
    final m = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Text('选择新屋主', style: AppText.titleMedium(ctx)),
            ),
            ...targets.map((t) => ListTile(
                  leading: memberAvatar(memberDisplayName(t), size: 40,
                      avatarFile: t['avatar_file']?.toString(),
                      userId: t['user_id']?.toString()),
                  title: Text(memberDisplayName(t), maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(t['username']?.toString() ?? '', overflow: TextOverflow.ellipsis),
                  onTap: () => Navigator.pop(ctx, t),
                )),
          ],
        ),
      ),
    );
    if (m != null) await _doTransfer(m);
  }

  /// v1.9.1：屋主转移——密码二次确认；成功后操作者本人 token 失效，提示重新登录。
  Future<void> _doTransfer(Map<String, dynamic> m) async {
    final userId = m['user_id']?.toString() ?? '';
    final targetName = memberDisplayName(m);
    final ok = await showOwnerTransferConfirmDialog(
      context: context,
      targetName: targetName,
      verify: (password) async {
        try {
          await _familyApi.transferOwner(widget.houseId, userId, password);
          return null; // 成功
        } on ApiException catch (e) {
          if (e.statusCode == 403) return '登录密码错误，转移已取消';
          return e.message;
        } catch (e) {
          return friendlyErrorDetail(e.toString());
        }
      },
    );
    if (ok != true || !mounted) return;
    // 服务端已 bump 操作者 token：不能再调 _loadAll（必 401），直接提示并退出页面。
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('屋主已转移，请重新登录以按新角色继续')),
    );
    Navigator.of(context).pop();
  }

  /// v1.9.1：成员自助退出——危险确认后切换家庭/空态引导。
  Future<void> _leaveHouse() async {
    final ok = await showActionConfirmDialog(
      context: context,
      title: '退出此家庭',
      message: '退出后将失去本家庭全部访问权限，需重新邀请才能加入。确定退出？',
      confirmLabel: '退出家庭',
      danger: true,
      dangerNote: '退出后需重新邀请才能加入',
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<HouseProvider>().leaveHouseAndSwitch(widget.houseId);
      if (!mounted) return;
      Navigator.of(context).pop(); // 退出当前家庭，成员页不再停留
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyErrorDetail(e.toString()))));
      }
    }
  }

  // ---------- 邀请（owner） ----------

  Future<void> _showInviteSheet() async {
    String role = 'editor';
    bool multiUse = false;
    Map<String, dynamic>? created;
    final result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.only(
            left: AppSpacing.xl, right: AppSpacing.xl, top: AppSpacing.xl,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + AppSpacing.xl,
          ),
          child: created != null ? _inviteResultCard(ctx, created!, setSheet) : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('邀请成员加入「${widget.houseName}」',
                  style: AppText.titleMedium(ctx)),
              const SizedBox(height: AppSpacing.xs),
              // v1.15.0 P1-3：有效期由服务端默认决定，生成后按实际 expires_at 显示
              Text('扫码或把 6 位口令发给家人，生成后显示实际有效期',
                  style: AppText.bodySmall(ctx)),
              const SizedBox(height: AppSpacing.lg),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'editor', label: Text('成员（可编辑）')),
                  ButtonSegment(value: 'viewer', label: Text('查看（只读）')),
                ],
                selected: {role},
                onSelectionChanged: (s) => setSheet(() => role = s.first),
              ),
              if (role == 'viewer') ...[
                const SizedBox(height: AppSpacing.sm),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('允许多次使用'),
                  subtitle: const Text('最多 5 人（如全家多人共用一个查看码）'),
                  value: multiUse,
                  onChanged: (v) => setSheet(() => multiUse = v),
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              FilledButton.icon(
                icon: const Icon(Icons.key_outlined),
                label: const Text('生成邀请码'),
                onPressed: () async {
                  if (!_inviteThrottle.allow()) return;
                  try {
                    final c = await _familyApi.createInvite(
                      widget.houseId,
                      role: role,
                      maxUses: multiUse ? 5 : 1,
                    );
                    setSheet(() => created = c);
                    await _loadAll();
                  } catch (e) {
                    if (ctx.mounted) {
                      ScaffoldMessenger.of(ctx)
                          .showSnackBar(SnackBar(content: Text(friendlyErrorDetail(e.toString()))));
                    }
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
    if (result != null && mounted) await _loadAll();
  }

  /// 生成结果卡片：邀请码大码 + QR + 复制/撤销（计划 六.4；v1.13.12 第 1 项起为 6 位）。
  Widget _inviteResultCard(BuildContext ctx, Map<String, dynamic> inv,
      void Function(void Function()) setSheet) {
    final code = inv['code']?.toString() ?? '';
    final expiresAt = parseServerTime(inv['expires_at']?.toString());
    final remain = expiresAt?.difference(DateTime.now());
    final remainText = remain == null
        ? ''
        : '${remain.inHours} 小时 ${remain.inMinutes % 60} 分';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('邀请码已生成', textAlign: TextAlign.center, style: AppText.titleMedium(ctx)),
        const SizedBox(height: AppSpacing.sm),
        Container(
          padding: const EdgeInsets.all(AppSpacing.lg),
          decoration: BoxDecoration(
            color: Theme.of(ctx).colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: Theme.of(ctx).colorScheme.outlineVariant),
          ),
          child: Column(
            children: [
              Text(
                code,
                style: AppText.displaySmall(ctx).copyWith(
                      fontFamily: 'monospace',
                      fontFeatures: const [FontFeature.tabularFigures()],
                      // v1.8.2 G1：w700 回归 → w600
                      fontWeight: FontWeight.w600,
                      letterSpacing: 8,
                    ),
              ),
              const SizedBox(height: AppSpacing.md),
              SizedBox(
                width: 180,
                height: 180,
                child: QrImageView(
                  // v1.15.0 P1-3（裁决 F）：payload 带目标服务器（向后兼容，旧客户端忽略该参数）
                  data: 'tidy://join?c=$code&server=${Uri.encodeComponent(ApiClient.instance.baseUrl)}',
                  size: 180,
                  // 二维码白底豁免（P5）：扫码识别依赖高对比白底，深色主题
                  // 下同样保持白底出图（v1.16 V1-5 §3.2 注记）。
                  backgroundColor: Colors.white,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                '${_roleText(inv['role']?.toString() ?? 'editor')}权限 · $remainText 内有效'
                ' · ${inviteQuotaText(inv)}',
                style: AppText.bodySmall(ctx),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          '邀请码等同于入家凭证，复制后请尽快粘贴；60 秒后会自动从剪贴板清除。',
          style: AppText.bodySmall(ctx),
        ),
        const SizedBox(height: AppSpacing.lg),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.copy_outlined, size: AppIconSize.sm),
                label: const Text('复制口令'),
                onPressed: () => _copyInviteCode(code),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: OutlinedButton.icon(
                icon: Icon(Icons.block_outlined,
                    size: AppIconSize.sm, color: Theme.of(ctx).colorScheme.error),
                label: Text('撤销此码',
                    style: AppText.bodyMedium(ctx).copyWith(color: Theme.of(ctx).colorScheme.error, fontWeight: FontWeight.w500)),
                onPressed: () async {
                  if (!_inviteThrottle.allow()) return;
                  await _familyApi.revokeInvite(widget.houseId, code);
                  if (!mounted) return;
                  final messenger = ScaffoldMessenger.of(context);
                  if (ctx.mounted) Navigator.pop(ctx);
                  messenger.showSnackBar(
                      const SnackBar(content: Text('邀请码已撤销')));
                  await _loadAll();
                },
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ---------- build ----------

  @override
  Widget build(BuildContext context) {
    final isOwner = context.read<HouseProvider>().isOwner;
    return Scaffold(
      appBar: AppBar(
        title: Text('成员 · ${widget.houseName}'),
        bottom: TabBar(
          controller: _tabController,
          tabs: [
            const Tab(text: '成员', icon: Icon(Icons.people_outline, size: AppIconSize.md)),
            if (isOwner)
              const Tab(text: '邀请', icon: Icon(Icons.mark_email_unread_outlined, size: AppIconSize.md)),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : (_error != null
              ? _errorView()
              : TabBarView(
                  controller: _tabController,
                  children: [
                    _membersTab(),
                    if (isOwner) _invitesTab(),
                  ],
                )),
      floatingActionButton: isOwner
          ? FloatingActionButton.extended(
              onPressed: _showInviteSheet,
              icon: const Icon(Icons.person_add_alt_1_outlined),
              label: const Text('邀请成员'),
            )
          : null,
    );
  }

  Widget _errorView() {
    return ErrorStateView(
      message: '未能加载家庭成员',
      detail: _error,
      onRetry: _loadAll,
    );
  }

  Widget _membersTab() {
    final isOwner = context.read<HouseProvider>().isOwner;
    return RefreshIndicator(
      onRefresh: _loadAll,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.lg,
            AppSpacing.lg, AppSpacing.fabClearance),
        itemCount: _members.length + 1,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm, left: AppSpacing.xs),
              child: Text(
                isOwner ? '点成员可改角色 / 转移屋主 / 移除' : '${_members.length} 位成员 · 点自己可改昵称或退出家庭',
                style: AppText.bodySmall(context),
              ),
            );
          }
          final m = _members[i - 1];
          final role = m['role']?.toString() ?? '';
          final joined = parseServerTime(m['joined_at']?.toString());
          return Card(
            margin: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: ListTile(
              leading: memberAvatar(memberDisplayName(m), size: 44, owner: role == 'owner',
                  avatarFile: m['avatar_file']?.toString(),
                  userId: m['user_id']?.toString()),
              title: Text(memberDisplayName(m), maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                '${joined != null ? DateFormat('yyyy-MM-dd 加入').format(joined) : ''}'
                '${m['username']?.toString() ?? ''}',
                style: AppText.bodySmall(context),
              ),
              trailing: _roleBadge(role),
              onTap: () => _showMemberActions(m),
            ),
          );
        },
      ),
    );
  }

  Widget _invitesTab() {
    if (_invites.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.mark_email_unread_outlined, size: AppIconSize.empty,
                color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: AppSpacing.md),
            const Text('还没有邀请记录'),
            const SizedBox(height: AppSpacing.xs),
            FilledButton.icon(
              onPressed: _showInviteSheet,
              icon: const Icon(Icons.person_add_alt_1_outlined),
              label: const Text('邀请成员'),
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _loadAll,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.lg,
            AppSpacing.lg, AppSpacing.fabClearance),
        itemCount: _invites.length,
        itemBuilder: (context, i) {
          final inv = _invites[i];
          final code = inv['code']?.toString() ?? '';
          final revoked = inv['revoked'] == true;
          final expiresAt = parseServerTime(inv['expires_at']?.toString());
          final expired = expiresAt != null && expiresAt.isBefore(DateTime.now());
          final usedAt = inv['used_at'];
          final usedBy = inv['used_by']?.toString();
          String status;
          Color? statusColor;
          if (revoked) {
            status = '已撤销';
            statusColor = Theme.of(context).colorScheme.error;
          } else if (usedAt != null) {
            final user = _members.where((m) => m['user_id']?.toString() == usedBy).toList();
            status = '已加入${user.isNotEmpty ? ' · ${memberDisplayName(user.first)}' : ''}';
            statusColor = Theme.of(context).colorScheme.primary;
          } else if (expired) {
            status = '已过期';
          } else {
            final remain = expiresAt!.difference(DateTime.now());
            status = '待使用 · ${remain.inHours} 小时内有效';
          }
          final isActive = !revoked && !expired && usedAt == null;
          return Card(
            margin: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: ListTile(
              leading: Text(
                code,
                // v1.8.2 G1：裸 TextStyle(18sp)+w700 → 走字阶 titleMedium + w600
                style: AppText.titleMedium(context).copyWith(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w600,
                      letterSpacing: 3,
                    ),
              ),
              title: Text(_roleText(inv['role']?.toString() ?? 'editor')),
              // v1.13.13 第 12 项（3-D.2）：邀请列表也展示「已用 x/y 次」（旧码无上限显示「不限次数」）
              subtitle: Text(
                '$status · ${inviteQuotaText(inv)}',
                style: AppText.bodySmall(context).copyWith(color: statusColor),
              ),
              trailing: isActive
                  ? TextButton(
                      onPressed: () async {
                        try {
                          await _familyApi.revokeInvite(widget.houseId, code);
                          await _loadAll();
                        } catch (e) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context)
                                .showSnackBar(SnackBar(content: Text(friendlyErrorDetail(e.toString()))));
                          }
                        }
                      },
                      child: const Text('撤销'),
                    )
                  // v1.15.0 P1-3：已加入且还有剩余次数的多用人邀请，补「撤销剩余次数」入口
                  : (usedAt != null && !revoked && inviteHasRemainingUses(inv)
                      ? PopupMenuButton<String>(
                          tooltip: '更多操作',
                          onSelected: (action) async {
                            if (action == 'revoke_remaining') {
                              await _confirmRevokeRemaining(context, code);
                            } else if (action == 'delete') {
                              await _confirmDeleteInvite(context, code);
                            }
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                                value: 'revoke_remaining',
                                child: Text('撤销剩余次数')),
                            PopupMenuItem(value: 'delete', child: Text('删除记录')),
                          ],
                        )
                      // v1.8.1 F3：已撤销/已加入/已过期的记录支持删除（清理列表），
                      // 物理删除不可恢复，二次确认。
                      : TextButton(
                          onPressed: () => _confirmDeleteInvite(context, code),
                          child: const Text('删除'),
                        )),
            ),
          );
        },
      ),
    );
  }

  /// v1.15.0 P1-3：「已加入」的多用人邀请——撤销剩余可用次数
  /// （已加入的成员不受影响，剩余次数立即失效）。
  Future<void> _confirmRevokeRemaining(BuildContext context, String code) async {
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showActionConfirmDialog(
      context: context,
      title: '撤销剩余次数',
      message: '邀请码 $code 的剩余可用次数将立即失效；已加入的家庭成员不受影响。',
      confirmLabel: '撤销剩余次数',
      danger: true,
    );
    if (confirmed != true) return;
    try {
      await _familyApi.revokeInvite(widget.houseId, code);
      await _loadAll();
    } catch (e) {
      messenger.showSnackBar(
          SnackBar(content: Text(friendlyErrorDetail(e.toString()))));
    }
  }

  Future<void> _confirmDeleteInvite(BuildContext context, String code) async {
    final messenger = ScaffoldMessenger.of(context);
    // v1.8.2 D：收敛共享危险确认
    final confirmed = await showActionConfirmDialog(
      context: context,
      title: '删除邀请记录',
      message: '邀请码 $code 的记录将从列表中删除，此操作不可恢复。',
      confirmLabel: '删除',
      danger: true,
    );
    if (confirmed != true) return;
    try {
      await _familyApi.deleteInvite(widget.houseId, code);
      await _loadAll();
      // v1.8.3 B1：服务端 v1.8.0 会把 purge=true 当撤销处理（返回 204 但记录仍在），
      // 删除后校验：码还在 → 明确提示升级 NAS，避免「点了删除没反应」困惑。
      final stillThere =
          _invites.any((inv) => (inv['code'] as String?)?.toUpperCase() == code.trim().toUpperCase());
      if (stillThere && mounted) {
        messenger.showSnackBar(const SnackBar(
          content: Text('服务端未实际删除：请将 NAS 升级到 v1.8.1 及以上（当前版本仅支持撤销）'),
        ));
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text(friendlyErrorDetail(e.toString()))));
      }
    }
  }
}
