import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../api/api_client.dart';
import '../../api/family_api.dart';
import '../../api/items_api.dart';
import '../../models/models.dart';
import '../../providers/house_provider.dart';
import '../../providers/server_settings_provider.dart';
import '../../theme/app_text.dart';
import '../../theme/app_spacing.dart';

/// v6 家庭成员管理页（计划 5.3）：
/// - 成员列表（全员可见；owner 可改角色/移除）
/// - 家庭动态（全员可见；一键撤销——屋主与操作者本人，CAS + is_undo 收敛）
/// - 邀请管理（仅 owner；4 位码 + QR + 有效期 + 已加入回执）
class HouseMembersPage extends StatefulWidget {
  final String houseId;
  final String houseName;
  /// v1.8.1 F2：初始 Tab（0=成员 1=家庭动态 2=邀请）——
  /// 我的页拆出「成员管理」「家庭动态」两张入口卡后各自直达对应 Tab。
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
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late final FamilyApi _familyApi;
  late final ItemsApi _itemsApi;

  List<Map<String, dynamic>> _members = [];
  List<Map<String, dynamic>> _invites = [];
  List<Map<String, dynamic>> _activity = [];
  bool _loading = true;
  bool _activityLoadingMore = false;
  bool _hasMoreActivity = true;
  String? _error;
  String _myUserId = '';

  @override
  void initState() {
    super.initState();
    final isOwner = context.read<HouseProvider>().isOwner;
    final tabCount = isOwner ? 3 : 2;
    _tabController = TabController(
      length: tabCount,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, tabCount - 1),
    );
    _familyApi = FamilyApi(ApiClient.instance);
    _itemsApi = ItemsApi(ApiClient.instance);
    _loadAll();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      _members = await _familyApi.members(widget.houseId);
      // 我的 user_id：members 里按当前用户名匹配（/api/auth/me 也有，免多发一请求）
      final username = context.read<ServerSettingsProvider>().username;
      final mine = _members.where((m) => m['username'] == username).toList();
      _myUserId = mine.isNotEmpty ? (mine.first['user_id']?.toString() ?? '') : '';
      if (context.read<HouseProvider>().isOwner) {
        _invites = await _familyApi.invites(widget.houseId);
      }
      _activity = await _familyApi.activity(widget.houseId);
      _hasMoreActivity = _activity.length >= 50;
    } catch (e) {
      _error = e.toString();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMoreActivity() async {
    if (_activityLoadingMore || !_hasMoreActivity || _activity.isEmpty) return;
    setState(() => _activityLoadingMore = true);
    try {
      final more = await _familyApi.activity(
        widget.houseId,
        before: _activity.last['id'] as int,
      );
      _activity.addAll(more);
      _hasMoreActivity = more.length >= 50;
    } catch (_) {
      // 静默：加载更多失败不打断浏览
    } finally {
      if (mounted) setState(() => _activityLoadingMore = false);
    }
  }

  // ---------- 成员列表 ----------

  static const _avatarColors = [
    Color(0xFFE57373), Color(0xFF64B5F6), Color(0xFF81C784),
    Color(0xFFFFB74D), Color(0xFFBA68C8), Color(0xFF4DB6AC),
  ];

  static Color _colorFor(String name) {
    var hash = 0;
    for (final code in name.codeUnits) {
      hash = (hash * 31 + code) & 0x7fffffff;
    }
    return _avatarColors[hash % _avatarColors.length];
  }

  Widget _avatar(String name, {double size = 40, bool owner = false}) {
    final ch = name.trim().isEmpty ? '?' : name.trim().characters.first;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        CircleAvatar(
          radius: size / 2,
          backgroundColor: _colorFor(name),
          child: Text(ch, style: TextStyle(color: Colors.white, fontSize: size * 0.42)),
        ),
        if (owner)
          Positioned(
            right: -2,
            top: -2,
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: Colors.amber.shade600,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 1.5),
              ),
              child: Icon(Icons.shield_outlined, size: size * 0.3, color: Colors.white),
            ),
          ),
      ],
    );
  }

  Widget _roleBadge(String role) {
    final cs = Theme.of(context).colorScheme;
    final (label, bg, fg) = switch (role) {
      'owner' => ('屋主', cs.primary, cs.onPrimary),
      'editor' => ('成员', cs.primaryContainer, cs.onPrimaryContainer),
      _ => ('查看', cs.surfaceContainerHighest, cs.onSurfaceVariant),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(label, style: AppText.labelSmall(context).copyWith(color: fg)),
    );
  }

  String _memberName(Map<String, dynamic> m) {
    final dn = m['display_name']?.toString() ?? '';
    if (dn.isNotEmpty) return dn;
    return m['nickname']?.toString() ?? m['username']?.toString() ?? '?';
  }

  String _roleText(String role) => switch (role) {
        'owner' => '屋主',
        'editor' => '成员',
        _ => '查看',
      };

  Future<void> _showMemberActions(Map<String, dynamic> m) async {
    final isOwner = context.read<HouseProvider>().isOwner;
    if (!isOwner) return;
    final userId = m['user_id']?.toString() ?? '';
    if (userId == _myUserId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('这是你自己；角色由屋主管理，且屋主不能改自己的角色')),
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
              leading: Icon(Icons.person_remove_outlined,
                  color: Theme.of(ctx).colorScheme.error),
              title: Text('移除成员',
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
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
        if (name == null) return;
        await _familyApi.patchMember(widget.houseId, userId, displayName: name);
      } else if (action == 'remove') {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('移除成员'),
            content: Text('移除「${_memberName(m)}」后，其账号将立即失去本家庭全部访问权限（需重新登录）。确定？'),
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
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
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
            left: 24, right: 24, top: 24,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: created != null ? _inviteResultCard(ctx, created!, setSheet) : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('邀请成员加入「${widget.houseName}」',
                  style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 4),
              Text('扫码或把 4 位口令发给家人，72 小时内有效', style: AppText.bodySmall(ctx)),
              const SizedBox(height: 16),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'editor', label: Text('成员（可编辑）')),
                  ButtonSegment(value: 'viewer', label: Text('查看（只读）')),
                ],
                selected: {role},
                onSelectionChanged: (s) => setSheet(() => role = s.first),
              ),
              if (role == 'viewer') ...[
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('允许多次使用'),
                  subtitle: const Text('最多 5 人（如全家多人共用一个查看码）'),
                  value: multiUse,
                  onChanged: (v) => setSheet(() => multiUse = v),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton.icon(
                icon: const Icon(Icons.key_outlined),
                label: const Text('生成邀请码'),
                onPressed: () async {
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
                          .showSnackBar(SnackBar(content: Text(e.toString())));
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

  /// 生成结果卡片：4 位大码 + QR + 复制/撤销（计划 六.4）。
  Widget _inviteResultCard(BuildContext ctx, Map<String, dynamic> inv,
      void Function(void Function()) setSheet) {
    final code = inv['code']?.toString() ?? '';
    final expiresAt = DateTime.tryParse(inv['expires_at']?.toString() ?? '');
    final remain = expiresAt?.difference(DateTime.now());
    final remainText = remain == null
        ? ''
        : '${remain.inHours} 小时 ${remain.inMinutes % 60} 分';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('邀请码已生成', textAlign: TextAlign.center, style: Theme.of(ctx).textTheme.titleMedium),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Theme.of(ctx).colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: Theme.of(ctx).colorScheme.outlineVariant),
          ),
          child: Column(
            children: [
              Text(
                code,
                style: Theme.of(ctx).textTheme.displaySmall?.copyWith(
                      fontFamily: 'monospace',
                      fontFeatures: const [FontFeature.tabularFigures()],
                      fontWeight: FontWeight.w700,
                      letterSpacing: 8,
                    ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: 180,
                height: 180,
                child: QrImageView(
                  data: 'tidy://join?c=$code',
                  size: 180,
                  backgroundColor: Colors.white,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '${_roleText(inv['role']?.toString() ?? 'editor')}权限 · $remainText 内有效',
                style: AppText.bodySmall(ctx),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.copy_outlined, size: 18),
                label: const Text('复制口令'),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: code));
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx)
                        .showSnackBar(SnackBar(content: Text('已复制邀请码 $code')));
                  }
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                icon: Icon(Icons.block_outlined,
                    size: 18, color: Theme.of(ctx).colorScheme.error),
                label: Text('撤销此码',
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
                onPressed: () async {
                  await _familyApi.revokeInvite(widget.houseId, code);
                  if (ctx.mounted) {
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('邀请码已撤销')));
                  }
                  await _loadAll();
                },
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ---------- 家庭动态 + 一键撤销 ----------

  bool _canUndo(Map<String, dynamic> log) {
    if (log['is_undo'] == true) return false;
    final action = log['action']?.toString() ?? '';
    const undoable = {'item_trash', 'item_move', 'item_update'};
    if (!undoable.contains(action)) return false;
    // 屋主或操作者本人
    return context.read<HouseProvider>().isOwner ||
        log['user_id']?.toString() == _myUserId;
  }

  Future<void> _undo(Map<String, dynamic> log) async {
    final targetId = log['target_id']?.toString();
    final action = log['action']?.toString();
    if (targetId == null || targetId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('该操作已超出可撤销时限')),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('撤销此操作'),
        content: const Text('将把该物品恢复到此条动态之前的状态。若物品此后又被改动过，会被拒绝。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('撤销')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      Item item;
      try {
        item = await _itemsApi.get(targetId);
      } catch (_) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('该物品已被彻底删除或已清理，无法自动恢复')),
        );
        return;
      }
      final meta = log['meta'] != null
          ? Map<String, dynamic>.from(
              (log['meta'] is String) ? _jsonDecode(log['meta'].toString()) : log['meta'])
          : <String, dynamic>{};
      switch (action) {
        case 'item_trash':
          final orig = meta['original_space_id']?.toString();
          if (orig == null || orig.isEmpty || orig == 'null') {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('原位置记录已失效，请在详情页手动指定位置')),
            );
            return;
          }
          await _itemsApi.moveWithCas(
            targetId, orig,
            expectedUpdatedAt: item.updatedAt.toIso8601String(), isUndo: true,
          );
          break;
        case 'item_move':
          final from = meta['from_space_id']?.toString();
          if (from == null || from.isEmpty || from == 'null') {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('原位置记录已失效，请手动移回')),
            );
            return;
          }
          await _itemsApi.moveWithCas(
            targetId, from,
            expectedUpdatedAt: item.updatedAt.toIso8601String(), isUndo: true,
          );
          break;
        case 'item_update':
          final body = item.toJson();
          for (final entry in meta.entries) {
            final old = entry.value is List && (entry.value as List).isNotEmpty
                ? entry.value[0]
                : null;
            final oldStr = old?.toString() ?? '无';
            body[entry.key] = _castField(entry.key, oldStr);
          }
          await _itemsApi.updateWithCas(
            targetId, body,
            expectedUpdatedAt: item.updatedAt.toIso8601String(), isUndo: true,
          );
          break;
        default:
          return;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已撤销，物品已恢复')),
      );
      await _loadAll();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  dynamic _castField(String key, String oldStr) {
    if (oldStr == '无' || oldStr == 'null' || oldStr.isEmpty) return null;
    switch (key) {
      case 'quantity':
      case 'shelf_life':
      case 'min_stock':
      case 'warranty_months':
        return int.tryParse(oldStr) ?? 1;
      case 'price':
        return double.tryParse(oldStr);
      default:
        return oldStr;
    }
  }

  Map<String, dynamic> _jsonDecode(String s) {
    try {
      return Map<String, dynamic>.from(
          (s.isNotEmpty) ? (const JsonCodec().decode(s) as Map) : {});
    } catch (_) {
      return {};
    }
  }

  Widget _activityTile(Map<String, dynamic> log) {
    final name = _memberName(log);
    final created = DateTime.tryParse(log['created_at']?.toString() ?? '');
    final timeText = created == null
        ? ''
        : (DateTime.now().difference(created).inMinutes < 1
            ? '刚刚'
            : DateTime.now().difference(created).inMinutes < 60
                ? '${DateTime.now().difference(created).inMinutes} 分钟前'
                : DateFormat('MM-dd HH:mm').format(created));
    final canUndo = _canUndo(log);
    return ListTile(
      leading: _avatar(name, size: 32),
      title: Text(log['summary']?.toString() ?? '', style: AppText.bodyMedium(context)),
      subtitle: Text(timeText, style: AppText.bodySmall(context)),
      trailing: canUndo
          ? TextButton(
              onPressed: () => _undo(log),
              child: const Text('撤销'),
            )
          : null,
      dense: true,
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
            const Tab(text: '成员', icon: Icon(Icons.people_outline, size: 20)),
            const Tab(text: '家庭动态', icon: Icon(Icons.history_outlined, size: 20)),
            if (isOwner)
              const Tab(text: '邀请', icon: Icon(Icons.mark_email_unread_outlined, size: 20)),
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
                    _activityTab(),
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
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline, size: 48, color: Theme.of(context).colorScheme.error),
          const SizedBox(height: 12),
          Text(_error ?? '', style: AppText.bodySmall(context)),
          const SizedBox(height: 12),
          FilledButton(onPressed: _loadAll, child: const Text('重试')),
        ],
      ),
    );
  }

  Widget _membersTab() {
    final isOwner = context.read<HouseProvider>().isOwner;
    return RefreshIndicator(
      onRefresh: _loadAll,
      child: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: _members.length + 1,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 8, left: 4),
              child: Text(
                isOwner ? '点成员可改角色 / 移除' : '${_members.length} 位成员 · 只读列表',
                style: AppText.bodySmall(context),
              ),
            );
          }
          final m = _members[i - 1];
          final role = m['role']?.toString() ?? '';
          final joined = DateTime.tryParse(m['joined_at']?.toString() ?? '');
          return Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: _avatar(_memberName(m), size: 44, owner: role == 'owner'),
              title: Text(_memberName(m)),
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

  Widget _activityTab() {
    if (_activity.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.history_outlined, size: 48, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 12),
            const Text('还没有家庭动态'),
            const SizedBox(height: 4),
            const Text('家人添加/编辑/移动物品都会记录在这里', style: TextStyle(fontSize: 12)),
          ],
        ),
      );
    }
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.pixels > n.metrics.maxScrollExtent - 200) {
          _loadMoreActivity();
        }
        return false;
      },
      child: RefreshIndicator(
        onRefresh: _loadAll,
        child: ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: _activity.length + (_hasMoreActivity ? 1 : 0),
          itemBuilder: (context, i) {
            if (i >= _activity.length) {
              return const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: SizedBox(
                  width: 20, height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )),
              );
            }
            return _activityTile(_activity[i]);
          },
        ),
      ),
    );
  }

  Widget _invitesTab() {
    if (_invites.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.mark_email_unread_outlined, size: 48,
                color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 12),
            const Text('还没有邀请记录'),
            const SizedBox(height: 4),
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
        padding: const EdgeInsets.all(16),
        itemCount: _invites.length,
        itemBuilder: (context, i) {
          final inv = _invites[i];
          final code = inv['code']?.toString() ?? '';
          final revoked = inv['revoked'] == true;
          final expiresAt = DateTime.tryParse(inv['expires_at']?.toString() ?? '');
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
            status = '已加入${user.isNotEmpty ? ' · ${_memberName(user.first)}' : ''}';
            statusColor = Theme.of(context).colorScheme.primary;
          } else if (expired) {
            status = '已过期';
          } else {
            final remain = expiresAt!.difference(DateTime.now());
            status = '待使用 · ${remain.inHours} 小时内有效';
          }
          final isActive = !revoked && !expired && usedAt == null;
          return Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: Text(
                code,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 18,
                    fontWeight: FontWeight.w700, letterSpacing: 3),
              ),
              title: Text(_roleText(inv['role']?.toString() ?? 'editor')),
              subtitle: Text(status, style: AppText.bodySmall(context).copyWith(color: statusColor)),
              trailing: isActive
                  ? TextButton(
                      onPressed: () async {
                        try {
                          await _familyApi.revokeInvite(widget.houseId, code);
                          await _loadAll();
                        } catch (e) {
                          if (mounted) {
                            ScaffoldMessenger.of(context)
                                .showSnackBar(SnackBar(content: Text(e.toString())));
                          }
                        }
                      },
                      child: const Text('撤销'),
                    )
                  // v1.8.1 F3：已撤销/已加入/已过期的记录支持删除（清理列表），
                  // 物理删除不可恢复，二次确认。
                  : TextButton(
                      onPressed: () => _confirmDeleteInvite(context, code),
                      child: const Text('删除'),
                    ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _confirmDeleteInvite(BuildContext context, String code) async {
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除邀请记录'),
        content: Text('邀请码 $code 的记录将从列表中删除，此操作不可恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _familyApi.deleteInvite(widget.houseId, code);
      await _loadAll();
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }
}
