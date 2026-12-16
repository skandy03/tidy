import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/api_client.dart';
import '../../models/models.dart';
import '../../providers/ai_provider.dart';
import '../../providers/family_ai_provider.dart';
import '../../providers/house_provider.dart';
import '../../theme/app_text.dart';
import '../../theme/app_spacing.dart';

/// 家庭公用 AI 卡（v1.9.0 D 组）：Key 只存服务端、永不下发。
/// 屋主可编辑（Base URL / Key / 模型列表 / 默认模型 / 测试连接），成员只读。
/// 与本地配置卡的优先级：本地自填 > 家庭公用 > 内置。
/// v1.9.2 C 组：加「从本地 AI 同步」——本地已配置的多提供商整包带入家庭配置
/// （服务端 house_ai_config 本就多 provider 结构，缺口只在 App UI）。
class FamilyAiCard extends StatefulWidget {
  const FamilyAiCard({super.key});

  @override
  State<FamilyAiCard> createState() => _FamilyAiCardState();
}

class _FamilyAiCardState extends State<FamilyAiCard> {
  final ApiClient _api = ApiClient.instance;
  bool _loading = true;
  String? _error;
  bool _isOwner = false;
  bool _hasKey = false;
  String _baseUrl = '';
  String _apiPath = '/chat/completions';
  String _defaultChat = '';
  String _defaultVision = '';
  List<dynamic> _models = const [];
  String _providerId = '';
  // v1.9.2 C 组：服务端全部提供商概览（name + has_key），供概览化展示
  List<Map<String, dynamic>> _providerInfos = const [];

  final TextEditingController _keyCtrl = TextEditingController();
  final TextEditingController _baseCtrl = TextEditingController();
  final TextEditingController _pathCtrl = TextEditingController();
  final TextEditingController _modelsCtrl = TextEditingController();
  final TextEditingController _chatCtrl = TextEditingController();
  final TextEditingController _visionCtrl = TextEditingController();
  bool _saving = false;
  bool _testing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    _baseCtrl.dispose();
    _pathCtrl.dispose();
    _modelsCtrl.dispose();
    _chatCtrl.dispose();
    _visionCtrl.dispose();
    super.dispose();
  }

  String? get _houseId => context.read<HouseProvider>().currentHouse?.id;

  /// v1.9.5 K6：保存/同步成功后刷新全局家庭 AI 概览，让录入页/我的页角标即时更新。
  Future<void> _refreshGlobalOverview(String houseId) async {
    if (!mounted) return;
    await context.read<FamilyAiProvider>().load(houseId);
  }

  Future<void> _load() async {
    final houseId = _houseId;
    if (houseId == null || !_api.hasToken) {
      setState(() {
        _loading = false;
        _error = '未连接服务器或未选择家庭';
      });
      return;
    }
    try {
      final data = await _api.get('/api/houses/$houseId/ai-config') as Map<String, dynamic>;
      final providers = (data['providers'] as List<dynamic>? ?? []);
      // v1.9.2 C 组：全部提供商概览（家庭卡概览化）
      _providerInfos = providers
          .whereType<Map<String, dynamic>>()
          .map((p) => <String, dynamic>{
                'name': p['name']?.toString() ?? '',
                'has_key': p['has_key'] == true,
              })
          .toList();
      final first = providers.isNotEmpty && providers.first is Map<String, dynamic>
          ? providers.first as Map<String, dynamic>
          : <String, dynamic>{};
      setState(() {
        _isOwner = data['is_owner'] == true;
        _hasKey = first['has_key'] == true;
        _providerId = first['id']?.toString() ?? '';
        _baseUrl = first['api_base_url']?.toString() ?? '';
        _apiPath = first['api_path']?.toString() ?? '/chat/completions';
        _models = data['models'] as List<dynamic>? ?? const [];
        _defaultChat = data['default_chat_model_id']?.toString() ?? '';
        _defaultVision = data['default_vision_model_id']?.toString() ?? '';
        _baseCtrl.text = _baseUrl;
        _pathCtrl.text = _apiPath;
        // v1.9.2 C 组：编辑框只回填主提供商的模型——多提供商同步后，其它提供商
        // 的模型行不属于表单管辖，回填全部会让 _save 误把它们挂到主提供商下
        final mainPid = _providerId.isNotEmpty ? _providerId : '';
        _modelsCtrl.text = _models
            .whereType<Map<String, dynamic>>()
            .where((m) => mainPid.isEmpty ||
                (m['provider_id']?.toString() ?? '') == mainPid)
            .map((m) => '${m['model_id'] ?? ''}|${m['name'] ?? ''}|${m['type'] ?? 'chat'}')
            .where((s) => !s.startsWith('|'))
            .join('\n');
        _chatCtrl.text = _defaultChat;
        _visionCtrl.text = _defaultVision;
        _loading = false;
      });
    } on ApiException catch (e) {
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (_) {
      setState(() {
        _loading = false;
        _error = '加载失败，请检查网络';
      });
    }
  }

  List<Map<String, dynamic>> _parseModels() {
    final result = <Map<String, dynamic>>[];
    int order = 0;
    for (final line in _modelsCtrl.text.split(RegExp(r'\r?\n'))) {
      final parts = line.trim().split('|');
      if (parts.isEmpty || parts.first.trim().isEmpty) continue;
      final modelId = parts.first.trim();
      final name = parts.length > 1 ? parts[1].trim() : modelId;
      final type = parts.length > 2 ? parts[2].trim() : 'chat';
      result.add({
        'id': 'family-m-${order + 1}',
        'provider_id': _providerId.isNotEmpty ? _providerId : 'family',
        'model_id': modelId,
        'name': name,
        'type': type == 'vision' ? 'vision' : 'chat',
        'is_built_in': false,
        'is_enabled': true,
        'sort_order': order++,
        'created_at': DateTime.now().toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
      });
    }
    return result;
  }

  Future<void> _save() async {
    final houseId = _houseId;
    if (houseId == null) return;
    final providerId = _providerId.isNotEmpty ? _providerId : 'family';
    final base = _baseCtrl.text.trim();
    if (!base.startsWith('http')) {
      _toast('请填写合法的 Base URL（以 http 开头）');
      return;
    }
    setState(() => _saving = true);
    try {
      // v1.9.2 C 组 ⚠ 防丢配置：旧逻辑只提交一个 provider，整包同步后用本表单
      // 保存会把其它提供商清掉。改为先 GET 当前全量配置，替换主提供商与其模型行
      // （其余提供商/模型原样保留），再全量回写。
      Map<String, dynamic> current = {};
      try {
        final data = await _api.get('/api/houses/$houseId/ai-config');
        if (data is Map) current = Map<String, dynamic>.from(data);
      } catch (_) {
        // 取不到旧配置（如首配）按空处理，行为与旧版一致
      }
      final existingProviders = (current['providers'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .toList();
      final mainProvider = <String, dynamic>{
        'id': providerId,
        'name': '家庭公用',
        'api_base_url': base,
        'api_path': _pathCtrl.text.trim().isEmpty ? '/chat/completions' : _pathCtrl.text.trim(),
        'api_key': _keyCtrl.text.isEmpty ? '******' : _keyCtrl.text.trim(),
        'built_in_api_key': '',
        'custom_headers': '{}',
        'is_built_in': false,
        'is_enabled': true,
        'sort_order': 0,
        'created_at': DateTime.now().toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
      };
      final others = existingProviders
          .where((p) => (p['id']?.toString() ?? '') != providerId)
          .map((p) => Map<String, dynamic>.from(p))
          .toList();
      // 其余提供商的模型原样保留（sort_order 顺延在主提供商模型之后）
      final keptModels = (current['models'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .where((m) =>
              (m['provider_id']?.toString() ?? '') != providerId)
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
      final parsed = _parseModels();
      final body = {
        'providers': [mainProvider, ...others],
        'models': [...parsed, ...keptModels],
        'default_chat_model_id': _chatCtrl.text.trim(),
        'default_vision_model_id': _visionCtrl.text.trim(),
      };
      await _api.put('/api/houses/$houseId/ai-config', body);
      _keyCtrl.clear();
      _toast('家庭 AI 配置已保存（Key 仅存服务端）');
      await _load();
      await _refreshGlobalOverview(houseId);
    } on ApiException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast('保存失败，请检查网络');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _test() async {
    final houseId = _houseId;
    if (houseId == null) return;
    if (_chatCtrl.text.trim().isEmpty) {
      _toast('请先填写默认聊天模型');
      return;
    }
    setState(() => _testing = true);
    try {
      final result = await _api.post('/api/houses/$houseId/ai-config/test', {
        'provider_id': _providerId.isNotEmpty ? _providerId : 'family',
        'model_id': _chatCtrl.text.trim(),
      }) as Map<String, dynamic>;
      _toast(result['ok'] == true ? '连接成功' : '连接失败：${result['message'] ?? ''}');
    } on ApiException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast('测试失败，请检查网络');
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  /// v1.9.2 C 组：从本地 AI 整包同步。
  /// 本地已配置 Key 的提供商多选（默认全选）→ 整包替换家庭配置
  /// （提供商 + 各自模型 + 默认聊天/识图模型），Key 一并写入服务端（只存服务端）。
  Future<void> _syncFromLocal() async {
    final houseId = _houseId;
    if (houseId == null) return;
    final ai = context.read<AiProviderProvider>();
    // 只列“有可用 Key”的提供商（用户自填或内置 Key）——没 Key 带过去也用不了
    final candidates =
        ai.providers.where((p) => ai.getEffectiveApiKey(p).isNotEmpty).toList();
    if (candidates.isEmpty) {
      _toast('本地 AI 尚无可用提供商（需已启用且配置了 Key）');
      return;
    }
    final selected = await _pickLocalProviders(candidates);
    if (selected == null || selected.isEmpty) return; // 取消或一个没选

    final picked = candidates.where((p) => selected.contains(p.id)).toList();
    final now = DateTime.now().toIso8601String();
    final providersPayload = <Map<String, dynamic>>[];
    final modelsPayload = <Map<String, dynamic>>[];
    for (var i = 0; i < picked.length; i++) {
      final p = picked[i];
      providersPayload.add({
        'id': p.id,
        'name': p.name,
        'api_base_url': p.apiBaseUrl,
        'api_path': p.apiPath,
        // Key 只存服务端、永不下发：本地生效 Key（自填优先，否则内置）整包带入
        'api_key': ai.getEffectiveApiKey(p),
        'built_in_api_key': '',
        'custom_headers': p.customHeaders.isEmpty ? '{}' : p.customHeaders,
        'is_built_in': false,
        'is_enabled': true,
        'sort_order': i,
        'created_at': now,
        'updated_at': now,
      });
      // 该提供商下已启用的模型整包带入（保留 chat/vision 类型）
      var order = 0;
      for (final m in ai.models
          .where((m) => m.providerId == p.id && m.isEnabled)
          .toList()) {
        modelsPayload.add({
          'id': 'fam-sync-$i-$order',
          'provider_id': p.id,
          'model_id': m.modelId,
          'name': m.name,
          'type': m.type == 'vision' ? 'vision' : 'chat',
          'is_built_in': false,
          'is_enabled': true,
          'sort_order': order++,
          'created_at': now,
          'updated_at': now,
        });
      }
    }
    // 默认模型：本地默认若在被带入的提供商内则沿用，否则取带入集合里第一个聊天模型
    final pickedIds = picked.map((p) => p.id).toSet();
    String defaultChat = '';
    String defaultVision = '';
    final localChat = ai.defaultChatModel;
    final localVision = ai.defaultVisionModel;
    if (localChat != null && pickedIds.contains(localChat.providerId)) {
      defaultChat = localChat.modelId;
    }
    if (localVision != null && pickedIds.contains(localVision.providerId)) {
      defaultVision = localVision.modelId;
    }
    if (defaultChat.isEmpty) {
      for (final m in modelsPayload) {
        if (m['type'] == 'chat') {
          defaultChat = m['model_id'] as String;
          break;
        }
      }
    }
    if (defaultVision.isEmpty) {
      for (final m in modelsPayload) {
        if (m['type'] == 'vision') {
          defaultVision = m['model_id'] as String;
          break;
        }
      }
    }

    setState(() => _saving = true);
    try {
      await _api.put('/api/houses/$houseId/ai-config', {
        'providers': providersPayload,
        'models': modelsPayload,
        'default_chat_model_id': defaultChat,
        'default_vision_model_id': defaultVision,
      });
      _keyCtrl.clear();
      _toast('已同步 ${picked.length} 个提供商 · ${modelsPayload.length} 个模型（Key 仅存服务端）');
      await _load();
      await _refreshGlobalOverview(houseId);
    } on ApiException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast('同步失败，请检查网络');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 本地提供商多选弹窗（checkbox 默认全选），返回选中的 providerId 集合。
  Future<Set<String>?> _pickLocalProviders(List<AiProvider> candidates) async {
    final ai = context.read<AiProviderProvider>();
    final selected = candidates.map((p) => p.id).toSet();
    return showDialog<Set<String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('从本地 AI 同步'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '勾选要带入家庭配置的提供商（Key 一并写入服务端，仅屋主可见）；同步将替换家庭当前全部提供商与模型。',
                  style: AppText.bodySmall(context)
                      .copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: AppSpacing.sm),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final p in candidates)
                        CheckboxListTile(
                          dense: true,
                          value: selected.contains(p.id),
                          title: Text(p.name),
                          subtitle: Text(
                            '${ai.models.where((m) => m.providerId == p.id && m.isEnabled).length} 个模型',
                          ),
                          onChanged: (checked) {
                            setDialogState(() {
                              if (checked == true) {
                                selected.add(p.id);
                              } else {
                                selected.remove(p.id);
                              }
                            });
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, null),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(dialogContext, Set<String>.of(selected)),
              child: Text('同步（${selected.length}）'),
            ),
          ],
        ),
      ),
    );
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // v1.9.4 I8：teal 淡描边作为「家庭共用」色彩锚点（与我的页家庭卡呼应）
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        side: BorderSide(color: scheme.primary.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // v1.9.3 G4：卡头图标淡色圆底 + 「屋主可编辑/只读」改小号描边徽章
            Row(
              children: [
                _tintedIcon(context, Icons.family_restroom_outlined, scheme.primary),
                const SizedBox(width: 10),
                const SizedBox(width: 6),
                Expanded(
                  child: Text('家庭公用 AI',
                      style: Theme.of(context).textTheme.titleMedium),
                ),
                // v1.9.4 I8：teal 底「家庭共用」徽章——与本机卡灰描边徽章区分
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: AppSpacing.xs),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                    color: scheme.primaryContainer,
                  ),
                  child: Text(
                    '家庭共用',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: scheme.onPrimaryContainer,
                        ),
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: AppSpacing.xs),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: Text(
                    _isOwner ? '屋主可编辑' : '只读',
                    style: AppText.bodySmall(context)
                        .copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '家人共用一套配置，Key 只存服务端、永不下发到设备',
              style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                _priorityChip('本地自填'),
                const Text(' > '),
                _priorityChip('家庭公用', highlight: true),
                const Text(' > '),
                _priorityChip('内置'),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            // v1.9.2 C 组：概览化——家庭配置当前有几个提供商、几个模型
            if (!_loading && _error == null)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: Text(
                  '当前家庭配置：${_providerInfos.length} 个提供商 · ${_models.length} 个模型',
                  style: AppText.bodySmall(context).copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              Text(_error!, style: AppText.bodyMedium(context).copyWith(color: Theme.of(context).colorScheme.error))
            else if (!_isOwner)
              _buildReadOnly()
            else
              _buildEditor(),
          ],
        ),
      ),
    );
  }

  /// v1.9.3 G4：淡色圆底图标（F7/F8 `_tintedIcon` 同款规格）。
  Widget _tintedIcon(BuildContext context, IconData icon, Color color) {
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: 20, color: color),
    );
  }

  /// v1.9.3 G4：统一 filled 圆角输入框风格（surfaceContainerLow 底、圆角 12、
  /// 无边框、聚焦时主色描边），长说明移到 helperText 不再截断。
  InputDecoration _fieldDec(BuildContext context, String label,
      {String? hint, String? helper}) {
    final scheme = Theme.of(context).colorScheme;
    final round = OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadius.md),
      borderSide: BorderSide.none,
    );
    return InputDecoration(
      labelText: label,
      hintText: hint,
      helperText: helper,
      helperMaxLines: 2,
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      enabledBorder: round,
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: scheme.primary),
      ),
    );
  }

  Widget _priorityChip(String label, {bool highlight = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 3),
      decoration: BoxDecoration(
        color: highlight
            ? Theme.of(context).colorScheme.primaryContainer
            : Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: AppText.bodySmall(context).copyWith(
          color: highlight ? Theme.of(context).colorScheme.onPrimaryContainer : null,
        ),
      ),
    );
  }

  Widget _buildReadOnly() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.check_circle_outline, size: 18),
            const SizedBox(width: AppSpacing.sm),
            Text(_hasKey
                ? '已配置（${_providerInfos.length} 个提供商 · ${_models.length} 个模型）'
                : '屋主尚未配置家庭 AI'),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          '由屋主维护，你可直接使用；本地自填的 Key 优先',
          style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }

  Widget _buildEditor() {
    return Column(
      children: [
        // v1.9.2 C 组：从本地 AI 整包同步入口（多提供商多选带入）
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _saving ? null : _syncFromLocal,
            icon: const Icon(Icons.sync_alt_outlined),
            label: const Text('从本地 AI 同步'),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        // v1.9.3 G4：Base URL + 接口路径合并一行，label 精简不再拥挤
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _baseCtrl,
                decoration: _fieldDec(context, '接口地址',
                    hint: 'https://api.example.com/v1'),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 140,
              child: TextField(
                controller: _pathCtrl,
                decoration: _fieldDec(context, '路径'),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: _keyCtrl,
          obscureText: true,
          decoration: _fieldDec(
            context,
            _hasKey ? 'API Key（已配置，留空则不修改）' : 'API Key',
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: _modelsCtrl,
          maxLines: 3,
          // v1.9.3 G4：格式说明移到 helperText，label 不再超长截断
          decoration: _fieldDec(context, '模型列表',
              hint: 'deepseek-chat|DeepSeek V3|chat',
              helper: '每行一个：modelId|显示名|chat或vision'),
        ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: _chatCtrl,
          decoration: _fieldDec(context, '默认聊天模型', helper: '填 modelId'),
        ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: _visionCtrl,
          decoration:
              _fieldDec(context, '默认识图模型', helper: '填 modelId，可空'),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _testing ? null : _test,
                icon: const Icon(Icons.network_check_outlined),
                label: Text(_testing ? '测试中' : '测试连接'),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: FilledButton.icon(
                onPressed: _saving ? null : _save,
                icon: const Icon(Icons.save_outlined),
                label: Text(_saving ? '保存中' : '保存'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
