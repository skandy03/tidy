import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/api_client.dart';
import '../../api/family_api.dart';
import '../../models/models.dart';
import '../../providers/house_provider.dart';
import '../../providers/inventory_provider.dart';
import '../../providers/server_settings_provider.dart';
import '../../providers/space_provider.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_text.dart';
import '../../theme/status_vocabulary.dart';
import '../../utils/space_path.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/filter_chip.dart';
import 'inventory_session_page.dart';

/// v1.11.0 C2：分工盘点任务列表页（§4.1 入口「分工盘点」）。
///
/// 建任务 = 选空间 + 标题 + 截止日 + 批量分派（owner/editor）；成员只读查看。
class InventoryListPage extends StatefulWidget {
  const InventoryListPage({super.key});

  @override
  State<InventoryListPage> createState() => _InventoryListPageState();
}

class _InventoryListPageState extends State<InventoryListPage> {
  bool _showClosed = false;

  String get _houseId =>
      context.read<HouseProvider>().currentHouse?.id ?? '';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('分工盘点')),
      floatingActionButton: context.read<HouseProvider>().canEdit
          ? FloatingActionButton.extended(
              onPressed: () => _openCreateSheet(context),
              icon: const Icon(Icons.add),
              label: const Text('新建任务'),
            )
          : null,
      body: Consumer<InventoryProvider>(
        builder: (context, provider, _) {
          final sessions = _showClosed
              ? provider.sessions.where((s) => s.isClosed).toList()
              : provider.sessions.where((s) => s.isActive).toList();
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.gutter,
                    AppSpacing.md, AppSpacing.gutter, AppSpacing.sm),
                child: Row(
                  children: [
                    AppFilterChip(
                      label:
                          '进行中 (${provider.sessions.where((s) => s.isActive).length})',
                      selected: !_showClosed,
                      onTap: () => setState(() => _showClosed = false),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    AppFilterChip(
                      label: '已完成',
                      selected: _showClosed,
                      onTap: () => setState(() => _showClosed = true),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _buildBody(context, provider, sessions),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildBody(BuildContext context, InventoryProvider provider,
      List<InventorySession> sessions) {
    if (provider.loading && provider.sessions.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (provider.error != null && provider.sessions.isEmpty) {
      return ErrorStateView(
        message: '盘点任务加载失败',
        detail: provider.error,
        onRetry: () => provider.loadSessions(_houseId),
      );
    }
    if (sessions.isEmpty) {
      return EmptyStateView(
        icon: Icons.fact_check_outlined,
        title: _showClosed ? '暂无已完成任务' : '暂无进行中的盘点任务',
        message: '点右下角「新建任务」按空间发起一次清点',
      );
    }
    return RefreshIndicator(
      onRefresh: () => provider.loadSessions(_houseId),
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.gutter, AppSpacing.xs, AppSpacing.gutter, AppSpacing.fabClearance),
        itemCount: sessions.length,
        separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
        itemBuilder: (context, index) =>
            _SessionTile(session: sessions[index]),
      ),
    );
  }

  Future<void> _openCreateSheet(BuildContext context) async {
    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _InventoryCreateSheet(houseId: _houseId),
    );
    if (created == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('盘点任务已创建')),
      );
    }
  }
}

class _SessionTile extends StatelessWidget {
  final InventorySession session;
  const _SessionTile({required this.session});

  String _dateStr(DateTime? d) {
    if (d == null) return '';
    return '${d.month}月${d.day}日';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final total = session.progressTotal ?? 0;
    final done = session.progressFound ?? 0;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => InventorySessionPage(sessionId: session.id),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(session.title,
                        style: AppText.bodyMedium(context)
                            .copyWith(fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        // v1.11.8 N-P3-3：vertical:2 off-grid → AppSpacing.xs。
                        horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
                    decoration: BoxDecoration(
                      color: session.isActive
                          ? scheme.primaryContainer
                          : scheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                    child: Text(
                      // v1.15.0 V7：状态文案取自词表
                      session.isActive
                          ? StatusVocabulary.counting.label
                          : '已完成',
                      style: AppText.bodySmall(context).copyWith(
                          color: session.isActive
                              ? scheme.onPrimaryContainer
                              : scheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text('任务截止：${session.dueDate != null ? _dateStr(session.dueDate) : '未设'}'),
              const SizedBox(height: AppSpacing.sm),
              if (total > 0) ...[
                LinearProgressIndicator(
                  value: total == 0 ? 0 : done / total,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text('已确认在位 $done / $total 件'),
              ] else
                Text('等待成员开始盘点'),
            ],
          ),
        ),
      ),
    );
  }
}

/// 新建盘点任务 bottom sheet：选空间 + 标题 + 截止日 + 批量分派（"自领"=选自己）。
class _InventoryCreateSheet extends StatefulWidget {
  final String houseId;
  const _InventoryCreateSheet({required this.houseId});

  @override
  State<_InventoryCreateSheet> createState() => _InventoryCreateSheetState();
}

class _InventoryCreateSheetState extends State<_InventoryCreateSheet> {
  final _titleCtrl = TextEditingController();
  Space? _selectedSpace;
  DateTime? _dueDate;
  final Set<String> _assigneeIds = {};
  // v1.11.8 N16：字段级 inline 校验错误（原来只有 SnackBar，多字段时不知错在哪）。
  String? _titleError;
  String? _spaceError;
  String? _assigneeError;
  List<Map<String, dynamic>> _members = [];
  bool _loading = true;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    try {
      // "自领"：默认把自己选上（按 username 匹配成员列表）
      final username =
          context.read<ServerSettingsProvider>().username;
      final members = await FamilyApi(ApiClient.instance).members(widget.houseId);
      for (final m in members) {
        if (m['username']?.toString() == username) {
          _assigneeIds.add(m['user_id'] as String);
          break;
        }
      }
      if (mounted) setState(() => _members = members);
    } catch (_) {
      // 成员拉取失败不阻塞；仍可建任务（分派后续看）
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _memberName(Map<String, dynamic> m) {
    final display = m['display_name'];
    if (display is String && display.isNotEmpty) return display;
    final nickname = m['nickname'];
    if (nickname is String && nickname.isNotEmpty) return nickname;
    return (m['username'] as String?) ?? '成员';
  }

  String? _dateStr(DateTime? d) {
    if (d == null) return null;
    return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  Future<void> _pickSpace(BuildContext context) async {
    // v1.13.14 第 3 项（D2 定稿）：盘点分派不允许特殊空间——与借出闸、绑码/附件闸同一口径
    final houseId = context.read<HouseProvider>().currentHouse?.id ?? '';
    final spaces = context.read<SpaceProvider>().getAllSpacesExceptSpecial(houseId);
    if (spaces.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('当前家庭还没有可盘点的空间，请先添加')),
      );
      return;
    }
    final picked = await showModalBottomSheet<Space>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.6,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Text('选择要盘点的空间', style: AppText.titleLarge(ctx)),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: spaces.length,
                  itemBuilder: (ctx, i) {
                    final s = spaces[i];
                    return ListTile(
                      title: Text(s.name),
                      // v1.13.14 第 3 项：路径副标题（顶层空间回退空间类型）
                      subtitle: Text(
                        (() {
                          final parts = spacePathParts(spaces, s.id);
                          return parts.length <= 1
                              ? s.type
                              : parts.sublist(0, parts.length - 1).join(' > ');
                        })(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => Navigator.pop(ctx, s),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked != null) setState(() => _selectedSpace = picked);
  }

  Future<void> _pickDueDate(BuildContext context) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: now.add(const Duration(days: 7)),
      firstDate: now.subtract(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 3650)),
    );
    if (picked != null) setState(() => _dueDate = picked);
  }

  Future<void> _submit() async {
    // v1.11.8 N16：校验从 SnackBar 改为字段级 inline errorText——原来三条
    // SnackBar 飘出后不知是哪一项错，多字段同错时无法定位。
    setState(() {
      _titleError = null;
      _spaceError = null;
      _assigneeError = null;
    });
    if (_selectedSpace == null) {
      setState(() => _spaceError = '请选择要盘点的空间');
      return;
    }
    if (_titleCtrl.text.trim().isEmpty) {
      setState(() => _titleError = '请填写任务标题');
      return;
    }
    if (_assigneeIds.isEmpty) {
      setState(() => _assigneeError = '请至少指派一名成员');
      return;
    }
    setState(() => _submitting = true);
    try {
      await context.read<InventoryProvider>().createSession(
            widget.houseId,
            spaceId: _selectedSpace!.id,
            title: _titleCtrl.text.trim(),
            dueDate: _dateStr(_dueDate),
            assigneeUserIds: _assigneeIds.toList(),
          );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      setState(() => _submitting = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyErrorDetail(e.toString()))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: AppSpacing.lg,
        right: AppSpacing.lg,
        top: AppSpacing.lg,
        bottom: MediaQuery.of(context).viewInsets.bottom + AppSpacing.lg,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('新建盘点任务', style: AppText.titleLarge(context)),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _titleCtrl,
              // v1.11.8 N16：输入即清错（inline errorText 随键入消失）。
              onChanged: (_) {
                if (_titleError != null) setState(() => _titleError = null);
              },
              decoration: InputDecoration(
                labelText: '任务标题',
                hintText: '如：客厅月度清点',
                border: const OutlineInputBorder(),
                errorText: _titleError,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            // v1.11.8 N16：入口 InkWell 包 button 语义（读屏可定位「可点」），
            // InputDecorator 加 errorText 承接空间未选 inline 提示。
            Semantics(
              button: true,
              child: InkWell(
                onTap: () {
                  if (_spaceError != null) {
                    setState(() => _spaceError = null);
                  }
                  _pickSpace(context);
                },
                borderRadius: BorderRadius.circular(AppRadius.md),
                child: InputDecorator(
                  decoration: InputDecoration(
                    labelText: '盘点空间',
                    border: const OutlineInputBorder(),
                    // v1.11.8 N-P3-7：filled arrow_drop_down 改 outlined 风格。
                    suffixIcon: const Icon(Icons.keyboard_arrow_down),
                    errorText: _spaceError,
                  ),
                  child: Text(_selectedSpace?.name ?? '选择空间'),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Semantics(
              button: true,
              child: InkWell(
                onTap: () => _pickDueDate(context),
                borderRadius: BorderRadius.circular(AppRadius.md),
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: '截止日',
                    border: OutlineInputBorder(),
                    suffixIcon: Icon(Icons.event_outlined),
                  ),
                  child: Text(_dueDate == null ? '未设（可选）' : _dateStr(_dueDate)!),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text('指派成员', style: AppText.titleMedium(context)),
            // v1.11.8 N16：指派区无单一字段，错误文字放标题下 inline（原 SnackBar）。
            if (_assigneeError != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                _assigneeError!,
                style: AppText.bodySmall(context)
                    .copyWith(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: AppSpacing.xs),
            if (_loading)
              const Center(child: CircularProgressIndicator())
            else
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: _members.map((m) {
                  final uid = m['user_id'] as String;
                  final selected = _assigneeIds.contains(uid);
                  return AppFilterChip(
                    label: _memberName(m),
                    selected: selected,
                    onTap: () => setState(() {
                      _assigneeError = null; // v1.11.8 N16：勾选即清错
                      if (selected) {
                        _assigneeIds.remove(uid);
                      } else {
                        _assigneeIds.add(uid);
                      }
                    }),
                  );
                }).toList(),
              ),
            const SizedBox(height: AppSpacing.lg),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _submitting ? null : _submit,
                child: _submitting
                    ? const SizedBox(
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('创建任务'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
