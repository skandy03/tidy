import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/api_client.dart';
import '../../models/models.dart';
import '../../providers/ai_provider.dart';
import '../../providers/family_ai_provider.dart';
import '../../providers/house_provider.dart';
import '../../services/ai_gateway.dart';
import '../../theme/app_text.dart';
import '../../theme/app_spacing.dart';
import '../../widgets/two_line_dropdown_item.dart';
import '../../../theme/data_palette.dart';
import '../../theme/app_icon_size.dart';

/// 家庭公用 AI 卡（v1.9.0 D 组）：Key 只存服务端、永不下发。
/// 屋主可编辑（Base URL / Key / 模型列表 / 默认模型 / 测试连接），成员只读。
/// 与本地配置卡的优先级：本地自填 > 家庭公用 > 内置。
/// v1.9.2 C 组：加「从本地 AI 同步」——本地已配置的多提供商整包带入家庭配置
/// （服务端 house_ai_config 本就多 provider 结构，缺口只在 App UI）。
class FamilyAiCard extends StatefulWidget {
  const FamilyAiCard({super.key});

  @override
  State<FamilyAiCard> createState() => FamilyAiCardState();
}

/// v1.11.2 改动二：State 公开——AI 设置页经 [GlobalKey] 调 [syncFromLocal]，
/// 把「从本机同步到家庭」按钮上提到两段之间（逻辑零变更）。
class FamilyAiCardState extends State<FamilyAiCard> {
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
  // v1.11.4 E 批：卡头下拉选中的 providerId（页面态，不落盘；缺省/失效回落第一条）
  String _selectedProviderId = '';
  // v1.9.2 C 组：服务端全部提供商概览（name + has_key）；
  // v1.11.4 E 批扩展为 id / name / has_key / modelCount，供下拉两行显示
  List<Map<String, dynamic>> _providerInfos = const [];

  final TextEditingController _keyCtrl = TextEditingController();
  final TextEditingController _baseCtrl = TextEditingController();
  final TextEditingController _pathCtrl = TextEditingController();
  final TextEditingController _modelsCtrl = TextEditingController();
  final TextEditingController _chatCtrl = TextEditingController();
  final TextEditingController _visionCtrl = TextEditingController();
  // v1.11.8 D2：家庭 AI 每日配额输入（0=不限；null=按服务端默认 AI_DAILY_QUOTA）
  final TextEditingController _quotaCtrl = TextEditingController();
  int? _aiDailyQuota;
  int _aiDailyUsed = 0;
  // v1.15.0 E-12：服务端生效上限（ai_daily_quota 为空时按服务端默认解析）
  int? _aiDailyEffectiveQuota;
  // v1.13.0 C 批 P2-5：家庭可信配额日界时区（分钟偏移；null=跟随客户端请求偏移，B9）。
  // 屋主设置器可写、成员只读（B11）。
  int? _familyTzOffsetMinutes;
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
    _quotaCtrl.dispose();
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
      final data = await _api.get(
            '/api/houses/$houseId/ai-config', AiGateway.tzQuery)
          as Map<String, dynamic>;
      final providers = (data['providers'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .toList();
      final rawModels = data['models'] as List<dynamic>? ?? const [];
      final allModels = rawModels.whereType<Map<String, dynamic>>().toList();
      // v1.9.2 C 组 + v1.11.4 E 批：全部提供商概览（id / name / has_key / 模型数）
      final countByProvider = <String, int>{};
      for (final m in allModels) {
        final pid = m['provider_id']?.toString() ?? '';
        countByProvider[pid] = (countByProvider[pid] ?? 0) + 1;
      }
      _providerInfos = providers
          .map((p) => <String, dynamic>{
                'id': p['id']?.toString() ?? '',
                'name': p['name']?.toString() ?? '',
                'has_key': p['has_key'] == true,
                'modelCount': countByProvider[p['id']?.toString() ?? ''] ?? 0,
              })
          .toList();
      // v1.11.4 E 批：按卡头下拉选中的 provider 定位编辑对象；
      // 选中项失效（被整包同步替换 / 删除）时回落第一条
      final target = providers.isNotEmpty
          ? (providers.any((p) => (p['id']?.toString() ?? '') == _selectedProviderId)
              ? providers.firstWhere(
                  (p) => (p['id']?.toString() ?? '') == _selectedProviderId)
              : providers.first)
          : <String, dynamic>{};
      final targetId = target['id']?.toString() ?? '';
      setState(() {
        _selectedProviderId = targetId;
        _isOwner = data['is_owner'] == true;
        _hasKey = target['has_key'] == true;
        _providerId = targetId;
        _baseUrl = target['api_base_url']?.toString() ?? '';
        _apiPath = target['api_path']?.toString() ?? '/chat/completions';
        _models = rawModels;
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
        // v1.11.8 D2：配额与今日已用（GET /ai-config 返回 ai_daily_quota/ai_daily_used）
        _aiDailyQuota = data['ai_daily_quota'] == null
            ? null
            : (data['ai_daily_quota'] as num).toInt();
        _aiDailyUsed = (data['ai_daily_used'] as num?)?.toInt() ?? 0;
        // v1.15.0 E-12：生效上限（仅数字，用于展示与超预算软提醒）
        _aiDailyEffectiveQuota =
            (data['ai_daily_effective_quota'] as num?)?.toInt();
        // v1.13.0 C 批 P2-5：回显家庭可信时区（null=跟随客户端请求偏移）
        _familyTzOffsetMinutes = data['family_tz_offset_minutes'] == null
            ? null
            : (data['family_tz_offset_minutes'] as num).toInt();
        _quotaCtrl.text = _aiDailyQuota?.toString() ?? '';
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

  /// v1.11.8 D2：配额输入校验（0~100000 整数；空=按服务端默认，属合法）。
  bool _quotaValid() {
    final s = _quotaCtrl.text.trim();
    if (s.isEmpty) return true;
    final v = int.tryParse(s);
    return v != null && v >= 0 && v <= 100000;
  }

  /// v1.11.8 D2：配额输入下方 helper 文案——随输入即时给出「剩余」口径，
  /// 用户填数就能看清今天还能用多少次（原来配额只在服务端日志里可见）。
  String _quotaHelper() {
    final s = _quotaCtrl.text.trim();
    if (s.isEmpty) {
      final eff = _aiDailyEffectiveQuota;
      final cap = (eff != null && eff > 0) ? '（$eff 次/天）' : '';
      return '未单独设置，按服务端默认$cap；今日已用 $_aiDailyUsed 次';
    }
    final v = int.tryParse(s);
    if (v == null) return '今日已用 $_aiDailyUsed 次（请输入整数）';
    if (v == 0) return '不限用量；今日已用 $_aiDailyUsed 次';
    // v1.15.0 R24⑦：已用超过上限时不再显示负剩余
    final remain = v - _aiDailyUsed;
    if (remain < 0) return '今日已用 $_aiDailyUsed 次，已超出上限 ${-remain} 次';
    if (remain == 0) return '今日已用 $_aiDailyUsed 次，今日额度已用完';
    return '今日已用 $_aiDailyUsed 次，剩余 $remain 次';
  }

  /// v1.11.8 D2：成员只读的配额说明（成员无编辑权，但要知道共享 Key 的用量）。
  String _quotaReadOnlyText() {
    final q = _aiDailyQuota;
    if (q == null) {
      // v1.15.0 E-12：服务端已回发生效上限时按「已用/上限/剩余」口径展示
      final eff = _aiDailyEffectiveQuota;
      if (eff != null && eff > 0) {
        final remain = eff - _aiDailyUsed;
        if (remain < 0) {
          return '家庭 AI 今日已用 $_aiDailyUsed 次，上限 $eff 次（服务端默认），已超出 ${-remain} 次';
        }
        if (remain == 0) {
          return '家庭 AI 今日已用 $_aiDailyUsed 次，上限 $eff 次（服务端默认），今日额度已用完';
        }
        return '家庭 AI 今日已用 $_aiDailyUsed 次，上限 $eff 次（服务端默认），剩余 $remain 次';
      }
      return '家庭 AI 今日已用 $_aiDailyUsed 次（上限按服务端默认）';
    }
    if (q == 0) return '家庭 AI 今日已用 $_aiDailyUsed 次（不限用量）';
    // v1.15.0 R24⑦：只读态也不再 clamp 抹掉超用事实
    final remain = q - _aiDailyUsed;
    if (remain < 0) {
      return '家庭 AI 今日已用 $_aiDailyUsed 次，上限 $q 次，已超出 ${-remain} 次';
    }
    if (remain == 0) {
      return '家庭 AI 今日已用 $_aiDailyUsed 次，上限 $q 次，今日额度已用完';
    }
    return '家庭 AI 今日已用 $_aiDailyUsed 次，上限 $q 次，剩余 $remain 次';
  }

  /// v1.15.0 E-12：AI 用量软提醒——只展示 usage 数字与配额上限（不涉及任何 prompt 内容），
  /// 不阻断操作；真正超限由服务端 429 拦截，这里让用户提前看见「快用完了」。
  String? _usageSoftNotice() {
    if (_loading || _error != null) return null;
    final q = _aiDailyQuota ?? _aiDailyEffectiveQuota;
    if (q == null || q <= 0) return null; // 0=不限 / 上限未知
    final used = _aiDailyUsed;
    if (used >= q) {
      return '今日家庭 AI 用量已用完（$used/$q），新请求会被服务端拒绝，明天自动重置';
    }
    if (used * 5 >= q * 4) {
      final pct = (used * 100 / q).round();
      return '今日家庭 AI 用量已用 $used/$q（$pct%），注意剩余额度';
    }
    return null;
  }

  /// v1.15.0 E-12：软提醒条（不阻断操作）。已用完用 errorContainer，接近上限用中性底。
  Widget _buildUsageNotice(String text) {
    final scheme = Theme.of(context).colorScheme;
    final q = _aiDailyQuota ?? _aiDailyEffectiveQuota ?? 0;
    final exhausted = q > 0 && _aiDailyUsed >= q;
    final bg = exhausted ? scheme.errorContainer : scheme.surfaceContainerHighest;
    final fg = exhausted ? scheme.onErrorContainer : scheme.onSurfaceVariant;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md, vertical: AppSpacing.sm),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(exhausted ? Icons.error_outline : Icons.info_outline,
              size: AppIconSize.sm, color: fg),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(text,
                style: AppText.bodySmall(context).copyWith(color: fg)),
          ),
        ],
      ),
    );
  }

  // v1.13.0 C 批 P2-5：家庭配额日界时区选项（key=分钟偏移）。
  // _tzFollowDevice 为下拉专用哨兵值（超出服务端 -840..840 校验范围，不会误写）。
  static const int _tzFollowDevice = 99999;
  static const Map<int, String> _tzOptions = {
    _tzFollowDevice: '跟随设备时区（默认）',
    480: 'UTC+8 北京 / 新加坡 / 香港',
    540: 'UTC+9 东京 / 首尔',
    420: 'UTC+7 曼谷 / 雅加达',
    360: 'UTC+6 达卡 / 阿斯塔纳',
    330: 'UTC+5:30 新德里',
    0: 'UTC+0 伦敦',
    -300: 'UTC-5 纽约',
    -480: 'UTC-8 洛杉矶',
    600: 'UTC+10 悉尼',
  };

  /// v1.13.0 C 批：时区标签——命中预设给完整说明，未命中给通用格式。
  static String _tzLabel(int minutes) {
    final preset = _tzOptions[minutes];
    if (preset != null) return preset;
    final sign = minutes < 0 ? '-' : '+';
    final abs = minutes.abs();
    final h = abs ~/ 60;
    final m = abs % 60;
    return m == 0 ? 'UTC$sign$h' : 'UTC$sign$h:$m';
  }

  /// v1.13.0 C 批：成员只读的家庭时区说明（成员无编辑权，但要看清配额日界口径）。
  String _familyTzReadOnlyText() {
    final tz = _familyTzOffsetMinutes;
    if (tz == null) return '配额日界：跟随设备时区';
    return '配额日界：${_tzLabel(tz)}';
  }

  /// v1.13.0 C 批：屋主「家庭配额日界时区」选择器（B11 屋主可写）。
  /// 每日配额 0 点按该时区结算；选「跟随设备时区」即回退为按客户端请求偏移（B9）。
  Widget _buildFamilyTzSelector(BuildContext context) {
    final current = _familyTzOffsetMinutes;
    final labels = Map<int, String>.from(_tzOptions);
    // 服务端若存有预设外偏移（如手工写入），补一个条目，避免下拉无匹配值而报错
    if (current != null && !labels.containsKey(current)) {
      labels[current] = _tzLabel(current);
    }
    final value = current ?? _tzFollowDevice;
    return DropdownButtonFormField<int>(
      key: ValueKey('family-tz-$value'),
      initialValue: value,
      isExpanded: true,
      decoration: _fieldDec(
        context,
        '家庭配额日界时区',
        helper: '每日配额 0 点按家庭时区结算；跟随设备时区为默认',
      ),
      items: [
        for (final e in labels.entries)
          DropdownMenuItem(value: e.key, child: Text(e.value)),
      ],
      onChanged: (v) {
        if (v == null) return;
        setState(() {
          _familyTzOffsetMinutes = (v == _tzFollowDevice) ? null : v;
        });
      },
    );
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
    // v1.11.8 D2：配额校验（0~100000 整数；空=默认）。非法时直接提示，不发请求。
    if (!_quotaValid()) {
      _toast('日配额需为 0~100000 的整数（0=不限，留空=默认）');
      return;
    }
    setState(() => _saving = true);
    try {
      // v1.9.2 C 组 ⚠ 防丢配置：旧逻辑只提交一个 provider，整包同步后用本表单
      // 保存会把其它提供商清掉。改为先 GET 当前全量配置，替换主提供商与其模型行
      // （其余提供商/模型原样保留），再全量回写。
      Map<String, dynamic> current = {};
      try {
        final data = await _api.get(
            '/api/houses/$houseId/ai-config', AiGateway.tzQuery);
        if (data is Map) current = Map<String, dynamic>.from(data);
      } catch (_) {
        // 取不到旧配置（如首配）按空处理，行为与旧版一致
      }
      final existingProviders = (current['providers'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .toList();
      // v1.11.4 E 批：编辑既有提供商时保留其 name 与 sort_order（其余字段以表单为准）
      final existingMain = existingProviders
          .where((p) => (p['id']?.toString() ?? '') == providerId)
          .firstOrNull;
      final existingSortOrder = existingMain?['sort_order'];
      final mainProvider = <String, dynamic>{
        'id': providerId,
        'name': existingMain?['name']?.toString().isNotEmpty == true
            ? existingMain!['name']!.toString()
            : '家庭公用',
        'api_base_url': base,
        'api_path': _pathCtrl.text.trim().isEmpty ? '/chat/completions' : _pathCtrl.text.trim(),
        'api_key': _keyCtrl.text.isEmpty ? '******' : _keyCtrl.text.trim(),
        'built_in_api_key': '',
        'custom_headers': '{}',
        'is_built_in': false,
        'is_enabled': true,
        'sort_order': existingSortOrder ?? 0,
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
        // v1.11.8 D2：配额上限（null=服务端默认；0=不限；>0=上限）
        'ai_daily_quota': _quotaCtrl.text.trim().isEmpty
            ? null
            : int.parse(_quotaCtrl.text.trim()),
        // v1.13.0 C 批 P2-5：家庭可信配额日界时区。
        // family_tz_offset_minutes=null 且 reset=true → 服务端清回跟随设备（B9）。
        'family_tz_offset_minutes': _familyTzOffsetMinutes,
        'reset_family_tz_offset': _familyTzOffsetMinutes == null,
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
  Future<void> syncFromLocal() async {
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
    final usageNotice = _usageSoftNotice();
    // v1.11.4 B 批：删除 teal 描边——家庭卡回落全局 CardTheme（elevation 0、
    // 圆角 lg 16、无描边），与本机 AI 卡及全应用卡片一致。
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // v1.9.3 G4：卡头图标淡色圆底 + 「屋主可编辑/只读」改小号描边徽章
            Row(
              children: [
                _tintedIcon(context, Icons.family_restroom_outlined, scheme.primary),
                // v1.11.8 N-P3-1：原 SizedBox(width:10)+SizedBox(width:6) 两个硬编码
                // 连写（合计 16），合并为 AppSpacing.lg；textTheme.titleMedium 绕过改 AppText。
                const SizedBox(width: AppSpacing.lg),
                Expanded(
                  child: Text(
                      '家庭公用 AI',
                      style: AppText.titleMedium(context)),
                ),
                // v1.9.4 I8：teal 底「家庭共用」徽章——与本机卡灰描边徽章区分
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                    color: scheme.primaryContainer,
                  ),
                  child: Text(
                    '家庭共用',
                    style: AppText.labelSmall(context).copyWith(
                          color: scheme.onPrimaryContainer,
                        ),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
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
            // v1.11.6 批次一 · 改动 3：「从本机同步到家庭」按钮从 AI 设置页两卡之间
            // 移入本卡顶部（屋主可见），直接调 syncFromLocal，不再经 GlobalKey 跨页调用。
            if (_isOwner) ...[
              _buildSyncButton(),
              const SizedBox(height: AppSpacing.sm),
            ],
            // v1.11.8 N-P3-1：height:6 硬编码→AppSpacing.sm。
            const SizedBox(height: AppSpacing.sm),
            // v1.11.5 B 批：A 身份概览——共用说明与「当前家庭配置」统计合并为一句副标题，
            // 统计仅 _providerInfos 已加载（!_loading && _error == null）时追加。
            Text(
              _identitySubtitle(),
              style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.sm),
            // v1.15.0 E-12：超预算 / 接近上限软提醒（屋主与成员都可见）
            if (usageNotice != null) ...[
              _buildUsageNotice(usageNotice),
              const SizedBox(height: AppSpacing.sm),
            ],
            // v1.11.4 E 批：卡头下 provider 选择下拉（两行菜单项），仅屋主可见。
            // 切换后按 _selectedProviderId 重定位编辑对象；页面态不落盘。
            if (_isOwner && !_loading && _error == null && _providerInfos.isNotEmpty) ...[
              DropdownButtonFormField<String>(
                key: ValueKey('family-provider-$_selectedProviderId'),
                initialValue: _selectedProviderId.isEmpty
                    ? (_providerInfos.first['id']?.toString() ?? '')
                    : _selectedProviderId,
                isExpanded: true,
                decoration: _fieldDec(context, '提供商',
                    helper: '切换要编辑的家庭线路'),
                items: [
                  for (final p in _providerInfos)
                    DropdownMenuItem(
                      value: (p['id']?.toString() ?? ''),
                      child: TwoLineDropdownItem(
                        title: (p['name']?.toString() ?? '').isNotEmpty
                            ? p['name'].toString()
                            : (p['id']?.toString() ?? '未命名'),
                        subtitle: '${p['modelCount']} 个模型 · '
                            '${p['has_key'] == true ? 'Key 已配' : 'Key 未配'}',
                        minWidth: 240,
                      ),
                    ),
                ],
                onChanged: (value) {
                  if (value == null || value.isEmpty) return;
                  if (value == _selectedProviderId) return;
                  setState(() => _selectedProviderId = value);
                  _load();
                },
              ),
              const SizedBox(height: AppSpacing.md),
            ],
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

  /// v1.11.6 批次一 · 改动 3：「从本机同步到家庭」按钮（原位于 AI 设置页两卡之间，
  /// 现移入本卡顶部，由屋主触发，直接调 syncFromLocal，不再经 GlobalKey 跨页调用）。
  Widget _buildSyncButton() {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          shape: const StadiumBorder(),
          // v1.11.8 N-P3-7：同步按钮原用 tertiary 越界（契约 §1.2 tertiary 仅
          // 复制/拆分图标与标签），改 primary 主操作语义。
          backgroundColor: scheme.primary.withValues(alpha: AppDataPalette.tintSubtle),
          foregroundColor: scheme.primary,
          side: BorderSide(color: scheme.primary.withValues(alpha: 0.4)),
        ),
        onPressed: () => syncFromLocal(),
        icon: const Icon(Icons.vertical_align_bottom),
        label: const Text('从本机同步到家庭'),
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
      child: Icon(icon, size: AppIconSize.md, color: color),
    );
  }

  /// v1.11.5 B 批：A 身份概览副标题——共用说明 + 「当前家庭配置」统计合并为一句，
  /// 用 `·` 分隔。统计仅在加载成功（!_loading && _error == null）时追加，
  /// 避免 loading / error 态显示「0 个提供商 · 0 个模型」误导（保留原统计行守卫）。
  String _identitySubtitle() {
    final base = '家人共用一套配置，Key 只存服务端、永不下发到设备';
    if (_loading || _error != null) return base;
    return '$base · 当前家庭配置：${_providerInfos.length} 个提供商 · ${_models.length} 个模型';
  }

  /// v1.9.3 G4：统一 filled 圆角输入框风格（surfaceContainerHighest 底、圆角 md、
  /// 无边框、聚焦时主色描边），长说明移到 helperText 不再截断。
  InputDecoration _fieldDec(BuildContext context, String label,
      {String? hint, String? helper, String? error}) {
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
      errorText: error,
      errorMaxLines: 2,
      filled: true,
      // v1.11.5 B 批：底色回全局基准（surfaceContainerHighest，app_theme.dart:131），
      // 消除「输入框底色比别处浅」的不一致；enabledBorder/focusedBorder 不动。
      fillColor: scheme.surfaceContainerHighest,
      enabledBorder: round,
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: scheme.primary),
      ),
    );
  }

  Widget _buildReadOnly() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.check_circle_outline, size: AppIconSize.sm),
            const SizedBox(width: AppSpacing.sm),
            Text(_hasKey
                ? '已配置（${_providerInfos.length} 个提供商 · ${_models.length} 个模型）'
                : '屋主尚未配置家庭 AI'),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          '本机线路用你本机自填的 Key；家庭线路经 NAS 中转，使用屋主配置的模型与 Key',
          style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: AppSpacing.xs),
        // v1.11.8 D2：成员只读的配额用量说明（不暴露编辑权，但共享 Key 用量要透明）。
        Text(
          _quotaReadOnlyText(),
          style: AppText.bodySmall(context)
              .copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        // v1.13.0 C 批 P2-5：成员只读的家庭时区说明（配额日界口径要透明，B11）。
        Text(
          _familyTzReadOnlyText(),
          style: AppText.bodySmall(context)
              .copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }

  Widget _buildEditor() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // v1.11.5 B 批：C 编辑表单按两组重排——组 1「接口与 Key」/ 组 2「模型与默认」，
        // 组间轻量 Text(titleSmall) 小标题（不引入 AppSectionTitle，避免与卡头 titleMedium 同级）。
        // v1.11.2 改动二：同步按钮已上提到 AI 设置页两段之间，此处不再内联。
        Text('接口与 Key', style: AppText.titleSmall(context)),
        const SizedBox(height: AppSpacing.sm),
        // v1.9.3 G4：Base URL + 接口路径合并一行，label 精简不再拥挤
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _baseCtrl,
                decoration: _fieldDec(context, '接口地址',
                    hint: 'https://api.example.com/v1',
                    helper: '家庭线路经 NAS 转发，此处为屋主维护的上游接口，Key 只存服务端'),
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
        const SizedBox(height: AppSpacing.lg),
        Text('模型与默认', style: AppText.titleSmall(context)),
        const SizedBox(height: AppSpacing.sm),
        TextField(
          controller: _modelsCtrl,
          maxLines: 3,
          // v1.9.3 G4：格式说明移到 helperText，label 不再超长截断
          decoration: _fieldDec(context, '模型列表',
              hint: 'deepseek-chat|DeepSeek V3|chat',
              helper: '每行一个：modelId|显示名|chat或vision'),
        ),
        const SizedBox(height: AppSpacing.md),
        // v1.11.5 B 批：默认模型 helper 对齐批次 A 口径（候选链为空时生效），
        // 候选链语义不再在 build() 单独成行，避免两处重复。
        TextField(
          controller: _chatCtrl,
          decoration: _fieldDec(context, '默认聊天模型', helper: '候选链为空时生效；填 modelId'),
        ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: _visionCtrl,
          decoration:
              _fieldDec(context, '默认识图模型', helper: '候选链为空时生效；可空'),
        ),
        const SizedBox(height: AppSpacing.md),
        // v1.11.8 D2：家庭 AI 每日配额——屋主可自由填写（空=服务端默认、0=不限、
        // >0=上限），helper 即时给「剩余」口径。保存时随 PUT ai-config 提交。
        TextField(
          controller: _quotaCtrl,
          keyboardType: TextInputType.number,
          // v1.15.0 R24⑦：输入即刷新 helper/error（原来只在保存时 SnackBar 提示）
          onChanged: (_) => setState(() {}),
          decoration: _fieldDec(
            context,
            '每日 AI 用量上限（次/天）',
            hint: '留空=服务端默认；0=不限',
            helper: _quotaHelper(),
            error: _quotaValid() ? null : '需为 0~100000 的整数（0=不限，留空=默认）',
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        // v1.13.0 C 批 P2-5：家庭可信配额日界时区（屋主可写，B11）
        _buildFamilyTzSelector(context),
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
