import 'package:flutter/foundation.dart';

import '../api/api_client.dart';

/// 家庭公用扫码源只读概览（v1.12.0 C3）：只保存脱敏字段，Key 只留服务端。
/// 旧服务端 404 → 视为未配置，不报错。
class FamilyBarcodeProvider extends ChangeNotifier {
  final ApiClient _api;

  FamilyBarcodeProvider(this._api);

  String? _houseId;
  bool _configured = false;
  bool _isOwner = false;
  String _primary = 'apizero';
  String _backup = 'apizero-pro';
  bool _intlEnabled = true;
  bool _upcEnabled = false;
  Map<String, bool> _hasKey = {};

  // v1.13.0 F：配置版本号——每次 load 完成递增，卡片据此回填服务端值。
  // （load() 先赋 _houseId 再 await，仅比 houseId 会在刷新时过早 return，
  //   服务端值永远不落卡；改用版本号解决。）
  int _configVersion = 0;
  int get configVersion => _configVersion;
  // v1.13.7 第 8 项：家庭切换代次保护
  int _generation = 0;
  int get loadGeneration => _generation;

  String? get houseId => _houseId;
  bool get configured => _configured;
  bool get isOwner => _isOwner;
  String get primary => _primary;
  String get backup => _backup;
  bool get intlEnabled => _intlEnabled;
  bool get upcEnabled => _upcEnabled;
  Map<String, bool> get hasKey => _hasKey;

  void _reset() {
    _configured = false;
    _isOwner = false;
    _primary = 'apizero';
    _backup = 'apizero-pro';
    _intlEnabled = true;
    _upcEnabled = false;
    _hasKey = {};
  }

  Future<void> load(String? houseId) async {
    final gen = ++_generation;
    _houseId = houseId;
    if (houseId == null || !_api.hasToken) {
      _reset();
      _configVersion++;
      notifyListeners();
      return;
    }
    try {
      final d = await fetchConfig(houseId);
      // v1.13.7 第 8 项：旧家庭响应晚到 → 丢弃，不写配置缓存
      if (gen != _generation || houseId != _houseId) return;
      _configured = d['configured'] == true;
      _isOwner = d['is_owner'] == true;
      _primary = (d['primary'] as String?) ?? 'apizero';
      _backup = (d['backup'] as String?) ?? 'apizero-pro';
      _intlEnabled = d['intl_enabled'] != false;
      _upcEnabled = d['upc_enabled'] == true;
      final raw = d['has_key'];
      _hasKey = raw is Map
          ? raw.map((k, v) => MapEntry(k.toString(), v == true))
          : {};
    } catch (_) {
      if (gen != _generation || houseId != _houseId) return;
      _reset();  // 旧服务端 404 或网络异常：视为未配置
    }
    if (gen != _generation || houseId != _houseId) return;
    _configVersion++;
    notifyListeners();
  }

  /// 拉取家庭扫码源配置（抽出为公开方法，便于单测注入慢响应/固定数据）。
  Future<Map<String, dynamic>> fetchConfig(String houseId) async {
    return await _api.get('/api/houses/$houseId/barcode-config') as Map<String, dynamic>;
  }

  Future<bool> save({
    required String primary,
    required String backup,
    required bool intlEnabled,
    required bool upcEnabled,
    Map<String, String> keys = const {},
  }) async {
    final hid = _houseId;
    if (hid == null) return false;
    try {
      await _api.put('/api/houses/$hid/barcode-config', {
        'primary': primary,
        'backup': backup,
        'intl_enabled': intlEnabled,
        'upc_enabled': upcEnabled,
        'keys': keys,
      });
      await load(hid);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 屋主自检，返回脱敏后的服务端提示文案；失败返回 null。
  Future<String?> test({String barcode = '6901234567892'}) async {
    final hid = _houseId;
    if (hid == null) return null;
    try {
      final d = await _api.post('/api/houses/$hid/barcode-config/test',
          {'barcode': barcode}) as Map<String, dynamic>;
      return d['message'] as String?;
    } catch (e) {
      return e.toString();
    }
  }
}
