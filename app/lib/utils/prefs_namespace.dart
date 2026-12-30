import 'package:shared_preferences/shared_preferences.dart';

import 'stable_hash.dart';

/// v1.13.14 第 11 项（P2，§3-F F7）：SharedPreferences 三作用域命名空间与一次性旧键迁移。
///
/// 旧实现约 70 个业务键裸写进 SharedPreferences：同服务器换账号、两台设备相互
/// 备份还原时 AI Key / 扫码缓存 / 提醒去重 / 购物清单整套串号。
///
/// 三作用域：
/// - [PrefsScope.device] `dev:`：只描述「这台机器怎么用」与身份 bootstrap
///   （serverUrl / token / username / serverProfiles、显示模式、提醒开关与时间点、
///   热敏配对、录入方式、模板、EXIF 偏好），换账号 / 换服务器仍保留；
/// - [PrefsScope.account] `acc:<serverHash>|<userHash>:`：个人态数据
///   （AI 配置与候选链、扫码 Key 与缓存、搜索历史、提醒去重等），按「账号 + 服务器」隔离；
/// - [PrefsScope.house] `house:`：键名已自带 houseId 的家庭态（动态已读位置、
///   分类修复旗标），登录切换时随账号级一并清理。
///
/// 一次性迁移：启动时 [PrefsNamespace.migrateLegacyAll] 把旧裸键读值→写新键→清旧键；
/// 未走启动流程的单测仍可通过 [NamespacedPrefs] 的读回落透明读到旧键并顺带迁移。
enum PrefsScope { device, account, house }

/// 「账号 + 服务器」身份刻度；仅用稳定哈希，不把原文写进键名。
class PrefsIdentity {
  final String serverUrl;
  final String accountKey;
  final String? houseId;

  const PrefsIdentity({this.serverUrl = '', this.accountKey = '', this.houseId});

  bool get hasAccount => serverUrl.isNotEmpty || accountKey.isNotEmpty;
}

class PrefsNamespace {
  PrefsNamespace._();

  static const String devicePrefix = 'dev:';
  static const String accountPrefix = 'acc:';
  static const String housePrefix = 'house:';

  /// v1.13.12 起购物清单已自带「账号 + 家庭」分桶，不再二次加前缀
  /// （否则 settings_backup_service 的 `shopping:` 前缀导出会漏掉）。
  static const String shoppingPrefix = 'shopping:';

  /// 设备级 / 身份 bootstrap 键（与 logout_cleanup 的「不清」口径一致）。
  static const Set<String> deviceKeys = <String>{
    'serverUrl',
    'token',
    'username',
    'serverProfiles',
    'avatar_path',
    'avatar_sync_prompted',
    'settings_backup_imported_at',
    'expiring_threshold_days',
    'expire_warning_offsets',
    'expire_notification_hour',
    'expire_notification_minute',
    'enable_expire_notification',
    'enable_daily_summary',
    'daily_summary_hour',
    'daily_summary_minute',
    'summary_include_expiry',
    'summary_include_warranty',
    'summary_include_maintenance',
    'summary_include_stock',
    'summary_include_activity',
    'summary_include_loans',
    'enable_loans',
    'enable_inventory',
    'data_saver_mode',
    'list_view_mode',
    'home_display_mode',
    'space_tab_display_mode',
    'preserve_exif',
    'lastEntryMode',
    'item_templates_v1',
    'thermal_printer_mac',
    'thermal_paper_width',
    'thermal_density',
    'thermal_feature_uuid',
  };

  /// 键名自带 houseId 的家庭态前缀。
  static const List<String> houseKeyPrefixes = <String>[
    'activity_last_seen_',
    'category_fix_done_',
    // v1.15.0 A6：搜索历史按家庭隔离（键名带 houseId）
    'home_search_history_',
  ];

  static PrefsIdentity? _configured;
  static bool _migrated = false;

  /// 应用启动时注入当前身份；此后 [NamespacedPrefs.getInstance] 只做一次启动迁移。
  static void configure(PrefsIdentity identity) {
    _configured = identity;
  }

  static bool get isConfigured => _configured != null;

  /// 从未加命名空间的 bootstrap 键解析当前身份（优先新键，回落旧裸键）。
  static PrefsIdentity identityOf(SharedPreferences raw) {
    if (_configured != null) return _configured!;
    return PrefsIdentity(
      serverUrl: raw.getString('${devicePrefix}serverUrl') ?? raw.getString('serverUrl') ?? '',
      accountKey: raw.getString('${devicePrefix}username') ??
          raw.getString('username') ??
          raw.getString('${devicePrefix}token') ??
          raw.getString('token') ??
          '',
      houseId: raw.getString('${devicePrefix}lastHouseId') ?? raw.getString('lastHouseId'),
    );
  }

  /// 账号刻度：服务器与账号各取 SHA-256 前 32 位，避免明文出现在键里。
  static String tokenFor(String serverUrl, String accountKey) =>
      '${stableHash32(serverUrl).toRadixString(16).padLeft(8, '0')}'
      '|'
      '${stableHash32(accountKey).toRadixString(16).padLeft(8, '0')}';

  static String accountPrefixOf(PrefsIdentity identity) =>
      '$accountPrefix${tokenFor(identity.serverUrl, identity.accountKey)}:';

  static bool isNamespaced(String key) =>
      key.startsWith(devicePrefix) ||
      key.startsWith(accountPrefix) ||
      key.startsWith(housePrefix) ||
      key.startsWith(shoppingPrefix);

  static PrefsScope scopeOf(String key) {
    if (key.startsWith(devicePrefix)) return PrefsScope.device;
    if (key.startsWith(accountPrefix) || key.startsWith(shoppingPrefix)) {
      return PrefsScope.account;
    }
    if (key.startsWith(housePrefix)) return PrefsScope.house;
    if (deviceKeys.contains(key)) return PrefsScope.device;
    for (final p in houseKeyPrefixes) {
      if (key.startsWith(p)) return PrefsScope.house;
    }
    return PrefsScope.account;
  }

  /// 统一键名入口：已带命名空间的键幂等返回。
  static String keyFor(
    String name, {
    PrefsScope? scope,
    PrefsIdentity? identity,
  }) {
    if (isNamespaced(name)) return name;
    final s = scope ?? scopeOf(name);
    switch (s) {
      case PrefsScope.device:
        return '$devicePrefix$name';
      case PrefsScope.account:
        return '${accountPrefixOf(identity ?? const PrefsIdentity())}$name';
      case PrefsScope.house:
        // 家庭态原键名已经带 houseId，house: 前缀只用于分桶与登出清理
        return '$housePrefix$name';
    }
  }

  /// 一次性旧键迁移：旧裸键 → 读值 → 写新键 → 清旧键；返回迁移条数。
  static Future<int> migrateLegacyAll([SharedPreferences? rawArg]) async {
    final raw = rawArg ?? await SharedPreferences.getInstance();
    final identity = identityOf(raw);
    var count = 0;
    for (final k in raw.getKeys().toList(growable: false)) {
      if (isNamespaced(k)) continue;
      final nk = keyFor(k, identity: identity);
      if (nk == k) continue;
      final v = raw.get(k);
      if (v != null && !raw.containsKey(nk)) {
        await _writeValue(raw, nk, v);
      }
      await raw.remove(k);
      count++;
    }
    _migrated = true;
    return count;
  }

  static Future<bool> _writeValue(SharedPreferences raw, String key, Object value) async {
    if (value is String) return raw.setString(key, value);
    if (value is bool) return raw.setBool(key, value);
    if (value is int) return raw.setInt(key, value);
    if (value is double) return raw.setDouble(key, value);
    if (value is List) {
      return raw.setStringList(key, value.map((e) => e.toString()).toList());
    }
    return false;
  }
}

/// 与 [SharedPreferences] 同接口的命名空间包装；把所有调用点的
/// `SharedPreferences.getInstance()` 换成 `NamespacedPrefs.getInstance()` 即可。
class NamespacedPrefs implements SharedPreferences {
  final SharedPreferences _raw;
  final PrefsIdentity _identity;

  NamespacedPrefs(this._raw, [PrefsIdentity? identity])
      : _identity = identity ?? PrefsNamespace.identityOf(_raw);

  static Future<NamespacedPrefs> getInstance({PrefsIdentity? identity}) async {
    final raw = await SharedPreferences.getInstance();
    if (!PrefsNamespace._migrated && PrefsNamespace.isConfigured) {
      await PrefsNamespace.migrateLegacyAll(raw);
    }
    return NamespacedPrefs(raw, identity);
  }

  PrefsIdentity get identity => _identity;

  String _ns(String key) => PrefsNamespace.keyFor(key, identity: _identity);

  /// 读新键；不存在时回落到旧裸键并异步完成「写新键 → 清旧键」。
  Object? _read(String key) {
    final nk = _ns(key);
    final hit = _raw.get(nk);
    if (hit != null) return hit;
    final legacy = _raw.get(key);
    if (legacy != null) {
      // ignore: discarded_futures
      PrefsNamespace._writeValue(_raw, nk, legacy).then((_) => _raw.remove(key));
      return legacy;
    }
    return null;
  }

  @override
  Object? get(String key) => _read(key);

  @override
  String? getString(String key) => _read(key) as String?;

  @override
  bool? getBool(String key) => _read(key) as bool?;

  @override
  int? getInt(String key) => _read(key) as int?;

  @override
  double? getDouble(String key) => _read(key) as double?;

  @override
  List<String>? getStringList(String key) {
    final list = _read(key) as List<dynamic>?;
    return list?.cast<String>().toList();
  }

  @override
  bool containsKey(String key) => _read(key) != null;

  @override
  Set<String> getKeys() => _raw.getKeys();

  @override
  Future<bool> setString(String key, String value) => _write(key, value);

  @override
  Future<bool> setBool(String key, bool value) => _write(key, value);

  @override
  Future<bool> setInt(String key, int value) => _write(key, value);

  @override
  Future<bool> setDouble(String key, double value) => _write(key, value);

  @override
  Future<bool> setStringList(String key, List<String> value) => _write(key, value);

  Future<bool> _write(String key, Object value) async {
    final nk = _ns(key);
    final ok = await PrefsNamespace._writeValue(_raw, nk, value);
    if (nk != key && _raw.containsKey(key)) await _raw.remove(key);
    return ok;
  }

  @override
  Future<bool> remove(String key) async {
    final a = await _raw.remove(_ns(key));
    final b = await _raw.remove(key);
    return a || b;
  }

  /// 只清当前「账号 + 服务器」命名空间，设备级与其他账号键不动。
  @override
  Future<bool> clear() async {
    final prefix = PrefsNamespace.accountPrefixOf(_identity);
    for (final k in _raw.getKeys().toList(growable: false)) {
      if (k.startsWith(prefix)) await _raw.remove(k);
    }
    return true;
  }

  /// 登出清理：清账号级 + 家庭级命名空间（设备级不动）。
  Future<void> clearAccount() async {
    for (final k in _raw.getKeys().toList(growable: false)) {
      if (k.startsWith(PrefsNamespace.accountPrefix) ||
          k.startsWith(PrefsNamespace.housePrefix)) {
        await _raw.remove(k);
      }
    }
  }

  @override
  Future<bool> commit() async => true;

  @override
  Future<void> reload() => _raw.reload();
}
