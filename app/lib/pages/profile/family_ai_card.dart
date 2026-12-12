import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/api_client.dart';
import '../../providers/house_provider.dart';
import '../../theme/app_text.dart';

/// 家庭公用 AI 卡（v1.9.0 D 组）：Key 只存服务端、永不下发。
/// 屋主可编辑（Base URL / Key / 模型列表 / 默认模型 / 测试连接），成员只读。
/// 与本地配置卡的优先级：本地自填 > 家庭公用 > 内置。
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
        _modelsCtrl.text = _models
            .whereType<Map<String, dynamic>>()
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
      final body = {
        'providers': [
          {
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
          }
        ],
        'models': _parseModels(),
        'default_chat_model_id': _chatCtrl.text.trim(),
        'default_vision_model_id': _visionCtrl.text.trim(),
      };
      await _api.put('/api/houses/$houseId/ai-config', body);
      _keyCtrl.clear();
      _toast('家庭 AI 配置已保存（Key 仅存服务端）');
      await _load();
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

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.family_restroom_outlined, size: 20, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 8),
                Text('家庭公用 AI', style: Theme.of(context).textTheme.titleMedium),
                const Spacer(),
                Chip(
                  label: Text(_isOwner ? '屋主可编辑' : '只读'),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '家人共用一套配置，Key 只存服务端、永不下发到设备',
              style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _priorityChip('本地自填'),
                const Text(' > '),
                _priorityChip('家庭公用', highlight: true),
                const Text(' > '),
                _priorityChip('内置'),
              ],
            ),
            const SizedBox(height: 12),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))
            else if (!_isOwner)
              _buildReadOnly()
            else
              _buildEditor(),
          ],
        ),
      ),
    );
  }

  Widget _priorityChip(String label, {bool highlight = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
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
            const SizedBox(width: 8),
            Text(_hasKey ? '已配置（${_models.length} 个模型可用）' : '屋主尚未配置家庭 AI'),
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
        TextField(
          controller: _baseCtrl,
          decoration: const InputDecoration(labelText: '接口 Base URL', hintText: 'https://api.example.com/v1', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _pathCtrl,
          decoration: const InputDecoration(labelText: '接口路径', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _keyCtrl,
          obscureText: true,
          decoration: InputDecoration(
            labelText: _hasKey ? 'API Key（已配置，留空则不修改）' : 'API Key',
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _modelsCtrl,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: '模型列表（每行：modelId|显示名|chat或vision）',
            hintText: 'deepseek-chat|DeepSeek V3|chat',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _chatCtrl,
          decoration: const InputDecoration(labelText: '默认聊天模型（填 modelId）', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _visionCtrl,
          decoration: const InputDecoration(labelText: '默认识图模型（填 modelId，可空）', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _testing ? null : _test,
                icon: const Icon(Icons.network_check_outlined),
                label: Text(_testing ? '测试中' : '测试连接'),
              ),
            ),
            const SizedBox(width: 10),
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
