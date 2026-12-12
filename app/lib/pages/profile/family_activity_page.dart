import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../api/api_client.dart';
import '../../api/family_api.dart';
import '../../api/items_api.dart';
import '../../models/models.dart';
import '../../providers/house_provider.dart';
import '../../providers/server_settings_provider.dart';
import '../../theme/app_text.dart';
import '../../utils/server_time.dart';
import '../../widgets/filter_chip.dart';
import '../../widgets/member_avatar.dart';

/// 家庭动态页（v1.8.3 C：从成员管理页独立，真机反馈「动态里不要混成员和邀请」）。
/// - 全员可见；一键撤销——屋主与操作者本人（CAS + is_undo 收敛）。
/// - 只含动态内容，无成员/邀请 tab。
class FamilyActivityPage extends StatefulWidget {
  final String houseId;
  final String houseName;

  const FamilyActivityPage({
    super.key,
    required this.houseId,
    required this.houseName,
  });

  @override
  State<FamilyActivityPage> createState() => _FamilyActivityPageState();
}

class _FamilyActivityPageState extends State<FamilyActivityPage> {
  late final FamilyApi _familyApi;
  late final ItemsApi _itemsApi;

  List<Map<String, dynamic>> _activity = [];
  // v1.9.1：user_id -> avatar_file，供动态 tile 本地 join 头像（服务端零改动）
  final Map<String, String?> _memberAvatars = {};
  bool _loading = true;
  bool _activityLoadingMore = false;
  bool _hasMoreActivity = true;
  String? _error;
  String _myUserId = '';
  // v1.8.4 B 组：行为/日期筛选（在已加载数据上过滤；分页「加载更多」不受影响）
  String _actionFilter = '全部';
  String _dateFilter = '全部';

  @override
  void initState() {
    super.initState();
    _familyApi = FamilyApi(ApiClient.instance);
    _itemsApi = ItemsApi(ApiClient.instance);
    _loadAll();
  }

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // 我的 user_id：members 里按当前用户名匹配（撤销按钮权限判断需要）
      final members = await _familyApi.members(widget.houseId);
      final username = context.read<ServerSettingsProvider>().username;
      final mine = members.where((m) => m['username'] == username).toList();
      _myUserId = mine.isNotEmpty ? (mine.first['user_id']?.toString() ?? '') : '';
      // v1.9.1：建 user_id -> avatar_file 索引；成员已退出时查不到 → tile 回退首字母
      _memberAvatars.clear();
      for (final m in members) {
        final uid = m['user_id']?.toString();
        if (uid != null) _memberAvatars[uid] = m['avatar_file']?.toString();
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

  // ---------- v1.8.4 B 组：筛选 / 分组 ----------

  static const List<String> _actionFilters = ['全部', '添加', '编辑', '移动', '删除'];
  static const List<String> _dateFilters = ['全部', '今天', '近 7 天'];

  static String _actionLabel(String action) {
    switch (action) {
      case 'item_add':
        return '添加';
      case 'item_update':
        return '编辑';
      case 'item_move':
        return '移动';
      case 'item_trash':
        return '删除';
      default:
        return '其他'; // 空间/导入导出/绑定等，只随「全部」显示
    }
  }

  /// 日期头：今日 / 昨日 / M月d日（服务器时间已按 B 组口径转本地）。
  static String _dateLabel(DateTime t) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final d = DateTime(t.year, t.month, t.day);
    final diff = today.difference(d).inDays;
    if (diff == 0) return '今日';
    if (diff == 1) return '昨日';
    return '${t.month}月${t.day}日';
  }

  List<Map<String, dynamic>> get _filteredActivity {
    return _activity.where((log) {
      final action = log['action']?.toString() ?? '';
      if (_actionFilter != '全部' && _actionLabel(action) != _actionFilter) {
        return false;
      }
      if (_dateFilter == '全部') return true;
      final t = parseServerTime(log['created_at']?.toString());
      if (t == null) return false;
      if (_dateFilter == '今天') {
        final now = DateTime.now();
        return t.year == now.year && t.month == now.month && t.day == now.day;
      }
      // 近 7 天：以日历日计
      return t.isAfter(DateTime.now().subtract(const Duration(days: 7)));
    }).toList();
  }

  Widget _filterBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            children: [
              for (final f in _actionFilters)
                AppFilterChip(
                  label: f,
                  selected: _actionFilter == f,
                  onTap: () => setState(() => _actionFilter = f),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            children: [
              for (final f in _dateFilters)
                AppFilterChip(
                  label: f,
                  selected: _dateFilter == f,
                  onTap: () => setState(() => _dateFilter = f),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _dateHeader(String label) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
      child: Text(
        label,
        style: AppText.bodySmall(context).copyWith(
          color: Theme.of(context).colorScheme.outline,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  // ---------- 动态 + 一键撤销 ----------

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
    final name = memberDisplayName(log);
    // v1.8.4 B 组：naive UTC → 本地时间（此前 23 点操作显示 15 点）
    final created = parseServerTime(log['created_at']?.toString());
    final timeText = created == null
        ? ''
        : DateFormat('HH:mm').format(created); // 日期由分节头表达，tile 只显示时刻
    final canUndo = _canUndo(log);
    final avatarFile = _memberAvatars[log['user_id']?.toString()];
    return ListTile(
      leading: memberAvatar(name, size: 32, avatarFile: avatarFile),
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
    return Scaffold(
      appBar: AppBar(title: Text('家庭动态 · ${widget.houseName}')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : (_error != null ? _errorView() : _activityBody()),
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

  Widget _activityBody() {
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
    // v1.8.4 B 组：筛选 + 日期分节头 + 条目，扁平成行交给 ListView
    final filtered = _filteredActivity;
    // 筛选后内容不足一屏且还有更多时，自动补一页（触发滚动事件才有加载是盲区）
    if (filtered.length < 10 && _hasMoreActivity && !_activityLoadingMore) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadMoreActivity());
    }
    final rows = <Widget>[];
    String? lastHeader;
    for (final log in filtered) {
      final t = parseServerTime(log['created_at']?.toString());
      final header = t == null ? '未知时间' : _dateLabel(t);
      if (header != lastHeader) {
        rows.add(_dateHeader(header));
        lastHeader = header;
      }
      rows.add(_activityTile(log));
    }
    return Column(
      children: [
        _filterBar(),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n.metrics.pixels > n.metrics.maxScrollExtent - 200) {
                _loadMoreActivity();
              }
              return false;
            },
            child: RefreshIndicator(
              onRefresh: _loadAll,
              child: rows.isEmpty
                  ? ListView(
                      children: const [
                        SizedBox(height: 120),
                        Center(child: Text('当前筛选条件下没有动态')),
                      ],
                    )
                  : ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemCount: rows.length + (_hasMoreActivity ? 1 : 0),
                itemBuilder: (context, i) {
                  if (i >= rows.length) {
                    return const Padding(
                      padding: EdgeInsets.all(16),
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  return rows[i];
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}
