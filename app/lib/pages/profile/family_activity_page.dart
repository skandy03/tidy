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
import '../../theme/app_colors.dart';
import '../../theme/data_palette.dart';
import '../../utils/server_time.dart';
import '../../theme/app_icon_size.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/filter_chip.dart';
import '../../widgets/member_avatar.dart';
import '../../theme/app_spacing.dart';
import '../../utils/prefs_namespace.dart';

/// v1.13.12 第 13 项：动态条目主文案兜底。
/// 服务端新增动作类型（当前 20+ 种）或旧数据缺 `summary` 时条目不能空白——
/// 统一显示「发生了动态变更」；不逐一实现各动作文案（`_actionLabel` 已按四类归并）。
const String kUnknownActivitySummary = '发生了动态变更';

String activitySummaryText(Map<String, dynamic> log) {
  final summary = log['summary']?.toString().trim() ?? '';
  return summary.isEmpty ? kUnknownActivitySummary : summary;
}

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
  // A 组：user_id -> 显示名，供按成员筛选行（退出成员查不到 → 不进筛选行）
  final Map<String, String> _memberNames = {};
  bool _loading = true;
  bool _activityLoadingMore = false;
  bool _hasMoreActivity = true;
  String? _error;
  String _myUserId = '';
  // v1.8.4 B 组：行为/日期筛选（在已加载数据上过滤；分页「加载更多」不受影响）
  String _actionFilter = '全部';
  String _dateFilter = '全部';
  // A 组：按成员筛选（null = 全员；与行为/日期筛选叠加，AND 语义）
  String? _memberFilterUserId;
  // v1.13.6 第 3 项：屋主多选删除（原始日志 id 与服务端一一对应）
  final Set<int> _selectedIds = {};
  bool _selectMode = false;
  // v1.15.0 A4（裁决 C）：已写入的 last seen 最大 log id，避免滚动到底时反复写盘
  int _lastSeenMarkedId = 0;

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
      final username = context.read<ServerSettingsProvider>().username;
      final members = await _familyApi.members(widget.houseId);
      final mine = members.where((m) => m['username'] == username).toList();
      _myUserId = mine.isNotEmpty ? (mine.first['user_id']?.toString() ?? '') : '';
      // v1.9.1：建 user_id -> avatar_file 索引；成员已退出时查不到 → tile 回退首字母
      // A 组：同步建 user_id -> 显示名索引，供按成员筛选行
      _memberAvatars.clear();
      _memberNames.clear();
      for (final m in members) {
        final uid = m['user_id']?.toString();
        if (uid != null) {
          _memberAvatars[uid] = m['avatar_file']?.toString();
          final nm = memberDisplayName(m);
          if (nm != '?') _memberNames[uid] = nm;
        }
      }
      _activity = await _familyApi.activity(widget.houseId);
      _hasMoreActivity = _activity.length >= 50;
      // v1.15.0 A4（裁决 C）：不再进页即写 last seen——红点要等用户「滚到底」
      // 或点 AppBar「标已读」才灭（写入入口见 _markActivitySeen）。
    } catch (e) {
      _error = friendlyErrorDetail(e.toString());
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

  /// v1.15.0 A4（裁决 C）：把「当前已加载的最大 log id」记为已读。
  /// 只在「滚到底」或用户显式点「标已读」时调用，进页不再写——
  /// 红点不会在用户还没读完动态时就灭掉。
  Future<void> _markActivitySeen() async {
    if (_activity.isEmpty) return;
    var maxId = 0;
    for (final log in _activity) {
      final id = (log['id'] as num?)?.toInt() ?? 0;
      if (id > maxId) maxId = id;
    }
    if (maxId <= 0 || maxId == _lastSeenMarkedId) return;
    try {
      final prefs = await NamespacedPrefs.getInstance();
      await prefs.setInt('activity_last_seen_${widget.houseId}', maxId);
      _lastSeenMarkedId = maxId;
    } catch (_) {
      // 写 last seen 失败不阻断浏览
    }
  }

  // ---------- v1.8.4 B 组：筛选 / 分组 ----------

  static const List<String> _actionFilters = ['全部', '添加', '编辑', '移动', '删除'];
  // v1.9.2 F3（13:37 用户定档）：全部/今天/昨天/近 3 天/近 7 天/近 30 天
  static const List<String> _dateFilters = [
    '全部', '今天', '昨天', '近 3 天', '近 7 天', '近 30 天',
  ];

  static String _actionLabel(String action) {
    switch (action) {
      case 'item_add':
        return '添加';
      case 'item_update':
        return '编辑';
      case 'item_move':
      case 'item_move_out': // v1.13.13 第 2 项：跨家庭移出在源家庭留痕，归入「移动」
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
      // A 组：按成员筛选（与行为/日期叠加，AND 语义）
      if (_memberFilterUserId != null &&
          (log['user_id']?.toString() ?? '') != _memberFilterUserId) {
        return false;
      }
      if (_dateFilter == '全部') return true;
      final t = parseServerTime(log['created_at']?.toString());
      if (t == null) return false;
      final now = DateTime.now();
      if (_dateFilter == '今天') {
        return t.year == now.year && t.month == now.month && t.day == now.day;
      }
      if (_dateFilter == '昨天') {
        // 只含前一日历日（不与「近 N 天」重叠）
        final y = now.subtract(const Duration(days: 1));
        return t.year == y.year && t.month == y.month && t.day == y.day;
      }
      // 近 N 天：以日历日口径 now-Nd 之后（与现口径一致）
      final n = _dateFilter == '近 3 天'
          ? 3
          : _dateFilter == '近 7 天'
              ? 7
              : 30;
      return t.isAfter(now.subtract(Duration(days: n)));
    }).toList();
  }

  Widget _filterBar() {
    // v1.9.3 G1b/G1c：三行筛选改单行横滑（Wrap 会把 6 档时间折到第二行），
    // 并移除 v1.9.2 F2 的「行为/时间」小节标签（chip 内容自明，标签反而突兀）。
    // v1.9.4 I1：与首页分类行同款 8dp 间距（G1b Wrap→Row 迁移时曾丢失）
    // v1.15.4 F4-⑥：三排筛选收进容器卡（与概览卡同宽同 R 角），不再裸坐在页面背景上
    Widget scrollRow(List<Widget> chips) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const ClampingScrollPhysics(),
          child: Row(
            children: [
              for (final c in chips)
                Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.sm),
                  child: c,
                ),
            ],
          ),
        );
    return Card(
      margin: const EdgeInsets.symmetric(
          horizontal: AppSpacing.gutter, vertical: AppSpacing.sm),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // A 组：按成员筛选行（有成员索引才显示；退出成员查不到 → 不进行）
            if (_memberNames.isNotEmpty)
              scrollRow([
                AppFilterChip(
                  label: '全员',
                  selected: _memberFilterUserId == null,
                  onTap: () => setState(() => _memberFilterUserId = null),
                ),
                for (final entry in _memberNames.entries)
                  AppFilterChip(
                    label: entry.value,
                    selected: _memberFilterUserId == entry.key,
                    onTap: () =>
                        setState(() => _memberFilterUserId = entry.key),
                  ),
              ]),
            const SizedBox(height: AppSpacing.sm),
            scrollRow([
              for (final f in _actionFilters)
                AppFilterChip(
                  label: f,
                  selected: _actionFilter == f,
                  onTap: () => setState(() => _actionFilter = f),
                ),
            ]),
            const SizedBox(height: AppSpacing.sm),
            scrollRow([
              for (final f in _dateFilters)
                AppFilterChip(
                  label: f,
                  selected: _dateFilter == f,
                  onTap: () => setState(() => _dateFilter = f),
                ),
            ]),
          ],
        ),
      ),
    );
  }

  /// v1.13.4：日期卡卡头——标签 + 「N 条」胶囊 + 全宽细线。
  Widget _dayCardHeader(String label, int count) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.sm),
          child: Row(
            children: [
              Text(
                label,
                style: AppText.titleSmall(context)
                    .copyWith(fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              if (count > 1)
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                  ),
                  child: Text(
                    '$count 条',
                    style: AppText.bodySmall(context)
                        .copyWith(color: scheme.onSecondaryContainer),
                  ),
                ),
            ],
          ),
        ),
        Divider(height: 1, thickness: 0.6, color: scheme.outlineVariant),
      ],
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
    final messenger = ScaffoldMessenger.of(context);
    try {
      Item item;
      try {
        item = await _itemsApi.get(targetId);
      } catch (_) {
        messenger.showSnackBar(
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
            messenger.showSnackBar(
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
            messenger.showSnackBar(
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
            // v1.13.13 第 2 项：meta 里新增 actor_id/from_space_id 等审计键，不回写请求体
            if (!body.containsKey(entry.key)) continue;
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyErrorDetail(e.toString()))),
        );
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

  // v1.9.2 F4：行为 → 彩色角标（添加绿 / 编辑蓝 / 移动橙 / 删除红），一眼分辨类型
  /// v1.9.10 A2：动作角标语义收口。
  /// 图标按动作定型；颜色从 [AppDataPalette.activityAction] 取 role token，
  /// 再按 [scheme] / AppColors 解析到深浅两态语义色，页内彩色 ≤3。
  (IconData, Color) _actionBadge(String action, ColorScheme scheme) {
    final icon = switch (action) {
      'item_add' => Icons.add,
      'item_update' => Icons.edit_outlined,
      'item_move' => Icons.open_with_outlined,
      'item_move_out' => Icons.drive_file_move_outlined,
      'item_trash' => Icons.delete_outline,
      _ => Icons.sync_outlined,
    };
    final token = AppDataPalette.activityAction[action] ?? 'onSurfaceVariant';
    final color = switch (token) {
      'primary' => scheme.primary,
      'warning' => AppColors.of(context).warning,
      'error' => scheme.error,
      _ => scheme.onSurfaceVariant,
    };
    return (icon, color);
  }

  /// v1.9.2 F4：summary 里「」内目标名加粗强调，动词保持常规。
  Widget _summaryView(String summary) {
    final base = AppText.bodyMedium(context);
    final bold = base.copyWith(fontWeight: FontWeight.w600);
    final spans = <TextSpan>[];
    final re = RegExp('「([^」]*)」');
    var start = 0;
    for (final m in re.allMatches(summary)) {
      if (m.start > start) spans.add(TextSpan(text: summary.substring(start, m.start)));
      spans.add(TextSpan(text: m.group(0), style: bold));
      start = m.end;
    }
    if (start < summary.length) spans.add(TextSpan(text: summary.substring(start)));
    return Text.rich(
      TextSpan(children: spans, style: base),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }

  /// v1.9.2 F5：相邻聚合——同成员 + 同行为 + 同目标且相邻 ≤5 分钟合并一条。
  bool _canMerge(Map<String, dynamic> prev, Map<String, dynamic> next) {
    if ((prev['user_id']?.toString()) != (next['user_id']?.toString())) return false;
    if (prev['action']?.toString() != next['action']?.toString()) return false;
    if ((prev['target_name']?.toString() ?? '') !=
        (next['target_name']?.toString() ?? '')) {
      return false;
    }
    final a = parseServerTime(prev['created_at']?.toString());
    final b = parseServerTime(next['created_at']?.toString());
    if (a == null || b == null) return false;
    return b.difference(a).inMinutes.abs() <= 5;
  }

  List<List<Map<String, dynamic>>> _aggregate(List<Map<String, dynamic>> logs) {
    final out = <List<Map<String, dynamic>>>[];
    for (final log in logs) {
      if (out.isNotEmpty && _canMerge(out.last.last, log)) {
        out.last.add(log);
      } else {
        out.add([log]);
      }
    }
    return out;
  }

  Widget _activityTile(List<Map<String, dynamic>> logs) {
    final log = logs.last; // 展示与撤销均取组内最后一条
    final count = logs.length;
    final uid = log['user_id']?.toString() ?? '';
    // v1.9.2 D 组取名链：成员索引（在册成员）> 日志内嵌字段 > target_name > '?'
    // （此前在册成员查不到时直接落 '?'，四页头像/名字各自为政）
    final joined = _memberNames[uid];
    String name;
    if (joined != null && joined.isNotEmpty) {
      name = joined;
    } else {
      final embedded = memberDisplayName(log);
      if (embedded != '?') {
        name = embedded;
      } else {
        final target = log['target_name']?.toString() ?? '';
        name = target.isNotEmpty ? target : '?';
      }
    }
    // v1.8.4 B 组：naive UTC → 本地时间（此前 23 点操作显示 15 点）
    final created = parseServerTime(log['created_at']?.toString());
    final timeText = created == null
        ? ''
        : DateFormat('HH:mm').format(created); // 日期由分节头表达，时刻右置行尾（F4）
    final canUndo = _canUndo(log);
    final avatarFile = _memberAvatars[uid];
    final scheme = Theme.of(context).colorScheme;
    final (badgeIcon, badgeColor) =
        _actionBadge(log['action']?.toString() ?? '', scheme);
    return ListTile(
      leading: Stack(
        clipBehavior: Clip.none,
        children: [
          memberAvatar(name, size: 32, avatarFile: avatarFile, userId: uid),
          Positioned(
            right: -2,
            bottom: -2,
            child: Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                // 语义色只做图标色，容器用 surfaceContainerLow 承托（视觉契约 §1.1）：
                // 避免 5 个彩色实底破坏「页内彩色 ≤3」，深浅两态图标均可辨。
                color: scheme.surfaceContainerLow,
                shape: BoxShape.circle,
                border: Border.all(color: scheme.surface, width: 1.5),
              ),
              child: Icon(badgeIcon, size: AppIconSize.micro, color: badgeColor),
            ),
          ),
        ],
      ),
      // v1.14.0 F5：普通列表显式显示操作者姓名（此前仅选择模式可见）
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _summaryView(activitySummaryText(log)),
          if (name.isNotEmpty && name != '?')
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                '操作者：$name',
                style: AppText.bodySmall(context)
                    .copyWith(color: scheme.outline),
              ),
            ),
        ],
      ),
      // F4：时刻从独占 subtitle 行移到行尾；F5：多条合并显示「共 N 次」徽标
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (count > 1)
            Container(
              margin: const EdgeInsets.only(right: AppSpacing.sm),
              padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
              decoration: BoxDecoration(
                color: scheme.secondaryContainer,
                borderRadius: BorderRadius.circular(AppRadius.pill),
              ),
              child: Text(
                '共 $count 次',
                style: AppText.bodySmall(context)
                    .copyWith(color: scheme.onSecondaryContainer),
              ),
            ),
          Text(timeText,
              style: AppText.bodySmall(context).copyWith(color: scheme.outline)),
          if (canUndo && !_selectMode)
            TextButton(
              onPressed: () => _undo(log),
              child: const Text('撤销'),
            ),
        ],
      ),
      dense: true,
    );
  }

  // ---------- v1.13.6 第 3 项：屋主删除多条 / 全部 ----------

  Future<void> _deleteActivity({List<int>? ids, bool all = false}) async {
    final count = ids?.length ?? 0;
    final confirmed = await showActionConfirmDialog(
      context: context,
      title: all ? '清空全部家庭动态' : '删除选中的 $count 条动态',
      message: all
          ? '将清空本家庭全部动态记录（不限于当前列表）。仅删除动态记录，不影响物品数据。'
          : '仅删除动态记录，不影响物品数据。',
      confirmLabel: '删除',
      danger: true,
      dangerNote: '仅删除动态记录，不影响物品数据',
    );
    if (confirmed != true) return;
    try {
      final deleted = await _familyApi.deleteActivity(
        widget.houseId, ids: ids, all: all,
      );
      if (!mounted) return;
      setState(() {
        _selectedIds.clear();
        _selectMode = false;
      });
      await _loadAll();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已删除 $deleted 条动态')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyErrorDetail(e.toString()))),
      );
    }
  }

  /// 选择模式：跳过 _aggregate 的 5 分钟合并，逐条原始日志渲染。
  Widget _selectionBody() {
    final byDay = <String, List<Map<String, dynamic>>>{};
    for (final log in _filteredActivity) {
      final t = parseServerTime(log['created_at']?.toString());
      final label = t == null ? '未知时间' : _dateLabel(t);
      byDay.putIfAbsent(label, () => []).add(log);
    }
    final scheme = Theme.of(context).colorScheme;
    // v1.13.14 第 6 项：按天分组改懒加载（此前一次性构造全部天卡）
    final days = byDay.entries.toList();
    return ListView.builder(
      itemCount: days.length,
      itemBuilder: (context, dayIndex) {
        final entry = days[dayIndex];
        return Card(
          margin: const EdgeInsets.symmetric(
              horizontal: AppSpacing.gutter, vertical: AppSpacing.sm),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _dayCardHeader(entry.key, entry.value.length),
              for (final log in entry.value)
                Builder(builder: (_) {
                  final id = (log['id'] as num?)?.toInt();
                  if (id == null) return const SizedBox.shrink();
                  final created =
                      parseServerTime(log['created_at']?.toString());
                  final timeText = created == null
                      ? ''
                      : DateFormat('HH:mm').format(created);
                  final uid = log['user_id']?.toString() ?? '';
                  final name =
                      _memberNames[uid] ?? memberDisplayName(log);
                  return ListTile(
                    key: ValueKey('act-sel-$id'),
                    dense: true,
                    leading: Checkbox(
                      value: _selectedIds.contains(id),
                      onChanged: (checked) => setState(() {
                        if (checked == true) {
                          _selectedIds.add(id);
                        } else {
                          _selectedIds.remove(id);
                        }
                      }),
                    ),
                    title: _summaryView(activitySummaryText(log)),
                    subtitle: Text(
                      '$name · $timeText',
                      style: AppText.bodySmall(context)
                          .copyWith(color: scheme.outline),
                    ),
                    onTap: () => setState(() {
                      if (_selectedIds.contains(id)) {
                        _selectedIds.remove(id);
                      } else {
                        _selectedIds.add(id);
                      }
                    }),
                  );
                }),
            ],
          ),
        );
      },
    );
  }

  Widget _selectionBar() {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg, vertical: AppSpacing.sm),
        decoration: BoxDecoration(
          color: scheme.surface,
          border: Border(top: BorderSide(color: scheme.outlineVariant)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text('已选 ${_selectedIds.length} 条',
                  style: AppText.bodyMedium(context)),
            ),
            TextButton(
              onPressed: () => setState(() {
                _selectMode = false;
                _selectedIds.clear();
              }),
              child: const Text('取消'),
            ),
            const SizedBox(width: AppSpacing.sm),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
              ),
              onPressed: _selectedIds.isEmpty
                  ? null
                  : () => _deleteActivity(ids: _selectedIds.toList()),
              child: const Text('删除'),
            ),
          ],
        ),
      ),
    );
  }

  // ---------- build ----------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_selectMode
            ? '已选 ${_selectedIds.length} 条'
            : '家庭动态 · ${widget.houseName}'),
        actions: [
          // v1.15.0 A4（裁决 C）：显式「标已读」——内容不足一屏、无法滚到底时
          // 也能手动灭红点（点击反馈见 SnackBar）。
          if (!_selectMode)
            TextButton(
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                await _markActivitySeen();
                if (!mounted) return;
                messenger.hideCurrentSnackBar();
                messenger.showSnackBar(
                  const SnackBar(content: Text('已标为已读')),
                );
              },
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
              ),
              child: Text(
                '标已读',
                style: AppText.bodyMedium(context).copyWith(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          if (context.read<HouseProvider>().isOwner)
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert_outlined),
              onSelected: (action) {
                if (action == 'select') {
                  setState(() {
                    _selectMode = true;
                    _selectedIds.clear();
                  });
                } else if (action == 'clear_all') {
                  _deleteActivity(all: true);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'select', child: Text('选择多条')),
                PopupMenuItem(value: 'clear_all', child: Text('清空全部动态')),
              ],
            ),
        ],
      ),
      body: _selectMode
          ? _selectionBody()
          : (_loading
              ? const Center(child: CircularProgressIndicator())
              : (_error != null ? _errorView() : _activityBody())),
      bottomNavigationBar: _selectMode ? _selectionBar() : null,
    );
  }

  Widget _errorView() {
    // v1.13.4：收敛 ErrorStateView（页面级默认 expand）
    return ErrorStateView(
      message: '加载家庭动态失败',
      detail: _error,
      onRetry: _loadAll,
      icon: Icons.error_outline,
    );
  }

  /// v1.13.4：近期动态概览统计卡（纯内存，基于当前筛选，不新增 API）。
  Widget _overviewCard(
      List<Map<String, dynamic>> filtered, ColorScheme scheme) {
    // 今日动态：本地日历日口径，与 _dateFilter == '今天' 完全同源；
    // 四类动作计数与 _actionLabel 一致（含 is_undo，与列表筛选口径一致）。
    final now = DateTime.now();
    var todayCount = 0;
    final actionCounts = <String, int>{
      'item_add': 0,
      'item_update': 0,
      'item_move': 0,
      'item_trash': 0,
    };
    for (final log in filtered) {
      final t = parseServerTime(log['created_at']?.toString());
      if (t != null &&
          t.year == now.year &&
          t.month == now.month &&
          t.day == now.day) {
        todayCount++;
      }
      final action = log['action']?.toString() ?? '';
      if (actionCounts.containsKey(action)) {
        actionCounts[action] = actionCounts[action]! + 1;
      } else if (action == 'item_move_out') {
        // v1.13.13 第 2 项：跨家庭移出与「移动」同桶（与 _actionLabel 口径一致）
        actionCounts['item_move'] = actionCounts['item_move']! + 1;
      }
    }
    Widget bigMetric(IconData icon, String label, int value) {
      return Expanded(
        child: Row(
          children: [
            Icon(icon, size: AppIconSize.sm, color: scheme.primary),
            const SizedBox(width: AppSpacing.sm),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: AppText.bodySmall(context)
                        .copyWith(color: scheme.onSurfaceVariant)),
                Text(
                  '$value',
                  style: AppText.statNumber(
                    context,
                    base: AppText.titleLarge(context),
                  ).copyWith(
                    fontWeight: FontWeight.w600,
                    color: scheme.primary,
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    Widget smallMetric(String action, String label) {
      final (icon, color) = _actionBadge(action, scheme);
      return Expanded(
        child: Row(
          children: [
            Icon(icon, size: AppIconSize.xs, color: color),
            const SizedBox(width: AppSpacing.xs),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.bodySmall(context)),
                  Text(
                    '${actionCounts[action] ?? 0}',
                    style: AppText.statNumber(
                        context, base: AppText.bodyLarge(context)),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Card(
      margin: const EdgeInsets.symmetric(
          horizontal: AppSpacing.gutter, vertical: AppSpacing.sm),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.sm),
            child: Row(
              children: [
                Text(
                  '近期动态概览',
                  style: AppText.titleSmall(context)
                      .copyWith(fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                Text('按当前筛选',
                    style: AppText.bodySmall(context)
                        .copyWith(color: scheme.outline)),
              ],
            ),
          ),
          Divider(height: 1, thickness: 0.6, color: scheme.outlineVariant),
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.lg),
            child: Column(
              children: [
                Row(
                  children: [
                    bigMetric(
                        Icons.timeline_outlined, '动态总数', filtered.length),
                    const SizedBox(width: AppSpacing.md),
                    bigMetric(Icons.today_outlined, '今日动态', todayCount),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                Row(
                  children: [
                    smallMetric('item_add', '添加'),
                    const SizedBox(width: AppSpacing.sm),
                    smallMetric('item_update', '编辑'),
                    const SizedBox(width: AppSpacing.sm),
                    smallMetric('item_move', '移动'),
                    const SizedBox(width: AppSpacing.sm),
                    smallMetric('item_trash', '删除'),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _activityBody() {
    // v1.13.4：取消 _activity.isEmpty 提前 return——概览卡在全空时仍渲染，
    // 两类空态统一收进下方 ListView（expand:false, compact:true）。
    final filtered = _filteredActivity;
    // 筛选后内容不足一屏且还有更多时，自动补一页（触发滚动事件才有加载是盲区）
    if (filtered.length < 10 && _hasMoreActivity && !_activityLoadingMore) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadMoreActivity());
    }
    // v1.9.2 F5：相邻同键动态先聚合，再按组渲染（分页加载与聚合共存不重不漏）
    final groups = _aggregate(filtered);
    // v1.13.4 改法 B：按日期标签二次分组（Dart Map 保序），一日一卡
    final dayGroups = <String, List<List<Map<String, dynamic>>>>{};
    for (final g in groups) {
      final t = parseServerTime(g.last['created_at']?.toString());
      final label = t == null ? '未知时间' : _dateLabel(t);
      dayGroups.putIfAbsent(label, () => []).add(g);
    }
    final scheme = Theme.of(context).colorScheme;
    final rows = <Widget>[];
    dayGroups.forEach((label, dayList) {
      // 原始日志条数（与「共 N 次」聚合口径区分）
      final dayCount = dayList.fold<int>(0, (sum, g) => sum + g.length);
      rows.add(Card(
        margin: const EdgeInsets.symmetric(
            horizontal: AppSpacing.gutter, vertical: AppSpacing.sm),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _dayCardHeader(label, dayCount),
            for (var i = 0; i < dayList.length; i++) ...[
              _activityTile(dayList[i]),
              // v1.9.2 F4：条目间细 divider（对齐头像缩进，末尾去除）
              if (i < dayList.length - 1)
                Divider(
                  height: 1,
                  thickness: 0.6,
                  indent: 56,
                  endIndent: AppSpacing.lg,
                  color: scheme.outlineVariant,
                ),
            ],
          ],
        ),
      ));
    });
    // v1.9.3 G1a：显式左对齐——Column 默认 center 会把不满宽的筛选条整体居中，
    // 左右各多出 ~34dp（真机截图逐像素闭环定位），导致筛选区左缘明显大于时间线。
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _overviewCard(filtered, scheme),
        _filterBar(),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n.metrics.pixels > n.metrics.maxScrollExtent - 200) {
                _loadMoreActivity();
              }
              // v1.15.0 A4（裁决 C）：滚到底才把当前最大 id 记为已读
              if (n.metrics.maxScrollExtent > 0 &&
                  n.metrics.pixels >= n.metrics.maxScrollExtent - 2) {
                _markActivitySeen();
              }
              return false;
            },
            child: RefreshIndicator(
              onRefresh: _loadAll,
              child: _activity.isEmpty
                  ? ListView(
                      children: [
                        const SizedBox(height: 120),
                        Center(
                          child: EmptyStateView(
                            expand: false,
                            compact: true,
                            icon: Icons.history_outlined,
                            title: '还没有家庭动态',
                            message: '家人添加/编辑/移动物品都会记录在这里',
                          ),
                        ),
                      ],
                    )
                  : rows.isEmpty
                      ? ListView(
                          children: [
                            const SizedBox(height: 120),
                            Center(
                              child: EmptyStateView(
                                expand: false,
                                compact: true,
                                icon: Icons.filter_alt_off_outlined,
                                title: '当前筛选条件下没有动态',
                                // v1.16 V1-5 §4.1 #18：补清除筛选 action
                                // （接成员/行为/时间三筛重置）。
                                actionLabel: '清除筛选',
                                onAction: () => setState(() {
                                  _memberFilterUserId = null;
                                  _actionFilter = '全部';
                                  _dateFilter = '全部';
                                }),
                              ),
                            ),
                          ],
                        )
                      : ListView.builder(
                          padding: EdgeInsets.zero,
                          itemCount:
                              rows.length + (_hasMoreActivity ? 1 : 0),
                          itemBuilder: (context, i) {
                            if (i >= rows.length) {
                              return const Padding(
                                padding: EdgeInsets.all(AppSpacing.lg),
                                child: Center(
                                    child: CircularProgressIndicator()),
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
