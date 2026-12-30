import 'package:flutter/material.dart';

import '../config/book_config.dart';
import '../utils/prefs_namespace.dart';
import '../theme/card_density.dart';

class SettingsProvider extends ChangeNotifier {
  static const String _keyExpiringThresholdDays = 'expiring_threshold_days';
  static const String _keyExpireWarningOffsets = 'expire_warning_offsets';
  static const String _keyExpireNotificationHour = 'expire_notification_hour';
  static const String _keyExpireNotificationMinute = 'expire_notification_minute';
  static const String _keyEnableExpireNotification = 'enable_expire_notification';
  // C 项（v1.7.14）：每日巡检汇总推送
  static const String _keyEnableDailySummary = 'enable_daily_summary';
  static const String _keyDailySummaryHour = 'daily_summary_hour';
  static const String _keyDailySummaryMinute = 'daily_summary_minute';
  // v1.8.1 F4：巡检内容三开关（true=进汇总，默认全开兼容旧设置）
  static const String _keySummaryIncludeExpiry = 'summary_include_expiry';
  static const String _keySummaryIncludeWarranty = 'summary_include_warranty';
  // v1.12.0 D2：周期维护 / 电池提醒汇总段（默认开）
  static const String _keySummaryIncludeMaintenance = 'summary_include_maintenance';
  static const String _keySummaryIncludeStock = 'summary_include_stock';
  // A 组：巡检内容开关——家庭动态段（默认关，与其余内容开关矩阵对齐）
  static const String _keySummaryIncludeActivity = 'summary_include_activity';
  // v1.11.0 §3.5：巡检内容开关——借出待还（默认关；双重门控，另受模块总开关制约）
  static const String _keySummaryIncludeLoans = 'summary_include_loans';
  static const String _keyBarcodeApiProvider = 'barcode_api_provider';
  static const String _keyBarcodeApiKeyApizero = 'barcode_api_key_apizero';
  static const String _keyBarcodeApiKeyApizeroPro = 'barcode_api_key_apizero_pro';
  static const String _keyBarcodeApiKeyApibyte = 'barcode_api_key_apibyte';
  static const String _keyBarcodeApiKeyRollapi = 'barcode_api_key_rollapi';
  // v1.11.3：扫码国内备用源 / 国际源开关 / UPCitemdb 兜底开关
  static const String _keyBarcodeBackupProvider = 'barcode_backup_provider';
  static const String _keyBarcodeIntlFallbackEnabled = 'barcode_intl_fallback_enabled';
  static const String _keyBarcodeUpcitemdbEnabled = 'barcode_upcitemdb_enabled';
  // v1.11.4 F1：国际源总开关——OFF 四库与 UPCitemdb 都是它的子级（真父子层级）
  static const String _keyBarcodeIntlMasterEnabled = 'barcode_intl_master_enabled';
  // v1.12.0 C3：扫码双路开关（本机 / 服务器，默认双开）
  static const String _keyBarcodeUseLocal = 'barcode_use_local';
  static const String _keyBarcodeUseServer = 'barcode_use_server';
  static const String _keyBookSvcUrl = 'book_svc_url';
  static const String _keyBookSourceConfig = 'book_source_config';
  // v1.12.2：图书免 Key 本机兜底开关（默认开）
  static const String _keyBookLocalFallback = 'book_local_fallback';
  static const String _keyDataSaverMode = 'data_saver_mode';
  static const String _keyListViewMode = 'list_view_mode';
  // v1.15.3 B4：卡片密度双档（默认舒适，老用户首屏不变）
  static const String _keyCardDensity = 'card_density';
  static const String _keyAvatarPath = 'avatar_path';
  // v1.9.1 C：头像一次性同步提示标志（升级后本地有头像但服务端为空时提示一次）
  static const String _keyAvatarSyncPrompted = 'avatar_sync_prompted';
  // v1.9.1 D：EXIF 保留开关（默认关闭，仅原图档）
  static const String _keyPreserveExif = 'preserve_exif';
  // v1.11.0 A5：协作模块总开关（默认开；借出=enable_loans、盘点=enable_inventory）
  static const String _keyEnableLoans = 'enable_loans';
  static const String _keyEnableInventory = 'enable_inventory';

  int _expiringThresholdDays = 7;
  List<int> _expireWarningOffsets = [0, 7];
  TimeOfDay _expireNotificationTime = const TimeOfDay(hour: 9, minute: 0);
  bool _enableExpireNotification = false;
  bool _enableDailySummary = false;
  bool _summaryIncludeExpiry = true;
  bool _summaryIncludeWarranty = true;
  bool _summaryIncludeMaintenance = true;
  bool _summaryIncludeStock = true;
  bool _summaryIncludeActivity = false;
  bool _summaryIncludeLoans = false;
  TimeOfDay _dailySummaryTime = const TimeOfDay(hour: 8, minute: 0);
  String _barcodeApiProvider = 'apizero';
  String _barcodeApiKeyApizero = '';
  String _barcodeApiKeyApizeroPro = '';
  String _barcodeApiKeyApibyte = '';
  String _barcodeApiKeyRollapi = '';
  // v1.11.3
  String _barcodeBackupProvider = 'apizero-pro';
  bool _barcodeIntlFallbackEnabled = true;
  bool _barcodeUpcitemdbEnabled = false;
  // v1.11.4 F1：国际源总开关（默认开；OFF 四库与 UPCitemdb 受其控制）
  bool _barcodeIntlMasterEnabled = true;
  bool _barcodeUseLocal = true;
  bool _barcodeUseServer = true;
  String _bookSvcUrl = '';
  BookSourceConfig _bookSourceConfig = BookSourceConfig.defaults();
  bool _bookLocalFallback = true;
  bool _dataSaverMode = false;
  String _listViewMode = 'list'; // 'list' | 'grid'
  String _cardDensity = 'comfortable'; // 'comfortable' | 'compact'
  String? _avatarPath;
  bool _avatarSyncPrompted = false;
  bool _preserveExif = false;
  // v1.11.0 A5：协作模块总开关（默认开，老用户升级不关功能）
  bool _enableLoans = true;
  bool _enableInventory = true;

  int get expiringThresholdDays => _expiringThresholdDays;
  List<int> get expireWarningOffsets => _expireWarningOffsets;
  TimeOfDay get expireNotificationTime => _expireNotificationTime;
  bool get enableExpireNotification => _enableExpireNotification;
  bool get enableDailySummary => _enableDailySummary;
  // v1.8.1 F4：巡检内容三开关
  bool get summaryIncludeExpiry => _summaryIncludeExpiry;
  bool get summaryIncludeWarranty => _summaryIncludeWarranty;
  bool get summaryIncludeMaintenance => _summaryIncludeMaintenance;
  bool get summaryIncludeStock => _summaryIncludeStock;
  // A 组：家庭动态段开关（默认关）
  bool get summaryIncludeActivity => _summaryIncludeActivity;
  // v1.11.0 §3.5：借出待还段开关（默认关）
  bool get summaryIncludeLoans => _summaryIncludeLoans;
  TimeOfDay get dailySummaryTime => _dailySummaryTime;
  String get barcodeApiProvider => _barcodeApiProvider;
  String get barcodeApiKeyApizero => _barcodeApiKeyApizero;
  String get barcodeApiKeyApizeroPro => _barcodeApiKeyApizeroPro;
  String get barcodeApiKeyApibyte => _barcodeApiKeyApibyte;
  String get barcodeApiKeyRollapi => _barcodeApiKeyRollapi;
  // v1.11.3
  String get barcodeBackupProvider => _barcodeBackupProvider;
  bool get barcodeIntlFallbackEnabled => _barcodeIntlFallbackEnabled;
  bool get barcodeUpcitemdbEnabled => _barcodeUpcitemdbEnabled;
  // v1.11.4 F1
  bool get barcodeIntlMasterEnabled => _barcodeIntlMasterEnabled;
  String get bookSvcUrl => _bookSvcUrl;
  BookSourceConfig get bookSourceConfig => _bookSourceConfig;
  bool get bookLocalFallback => _bookLocalFallback;
  bool get dataSaverMode => _dataSaverMode;
  String get listViewMode => _listViewMode;
  bool get isGridView => _listViewMode == 'grid';
  String get cardDensity => _cardDensity;
  CardDensitySpec get cardDensitySpec => CardDensitySpec.fromName(_cardDensity);

  /// 本地头像文件路径；null = 未设置（显示默认人形图标）。
  String? get avatarPath => _avatarPath;

  /// v1.9.1 C：头像同步提示是否已处理过（取消/成功都置 true）。
  bool get avatarSyncPrompted => _avatarSyncPrompted;
  Future<void> setAvatarSyncPrompted(bool value) async {
    _avatarSyncPrompted = value;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setBool(_keyAvatarSyncPrompted, value);
    notifyListeners();
  }

  /// v1.9.1 D：EXIF 保留开关（默认关闭，仅原图档保留上传字节）。
  bool get preserveExif => _preserveExif;
  Future<void> togglePreserveExif(bool value) async {
    _preserveExif = value;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setBool(_keyPreserveExif, value);
    notifyListeners();
  }

  /// v1.11.0 A5：协作模块总开关（默认开）。
  bool get enableLoans => _enableLoans;
  Future<void> setEnableLoans(bool value) async {
    _enableLoans = value;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setBool(_keyEnableLoans, value);
    notifyListeners();
  }

  bool get enableInventory => _enableInventory;
  Future<void> setEnableInventory(bool value) async {
    _enableInventory = value;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setBool(_keyEnableInventory, value);
    notifyListeners();
  }

  String getBarcodeApiKey(String provider) {
    switch (provider) {
      case 'apizero':
        return _barcodeApiKeyApizero;
      case 'apizero-pro':
        return _barcodeApiKeyApizeroPro;
      case 'apibyte':
        return _barcodeApiKeyApibyte;
      case 'rollapi':
        return _barcodeApiKeyRollapi;
      default:
        return '';
    }
  }

  /// v1.11.4 C 批：判定某扫描源的 Key 是否已就绪（纯函数）。
  ///
  /// apizero / apizero-pro 为内置免费 Key，无需用户填写即就绪；
  /// apibyte 需单段 Key；rollapi 需 App ID + Secret 双段（逗号分隔）；
  /// 未知源一律视为未就绪。主源与备用源共用同一判定，避免两处逻辑漂移。
  static bool isBarcodeKeyReady(String provider, String key) {
    switch (provider) {
      case 'apizero':
      case 'apizero-pro':
        return true;
      case 'apibyte':
        return key.isNotEmpty;
      case 'rollapi':
        return _isRollapiKeyValid(key);
      default:
        return false;
    }
  }

  bool get isBarcodeConfigured {
    return isBarcodeKeyReady(_barcodeApiProvider, getBarcodeApiKey(_barcodeApiProvider));
  }

  bool get barcodeUseLocal => _barcodeUseLocal;
  bool get barcodeUseServer => _barcodeUseServer;

  /// 本机线路是否具备可用配置（不改 isBarcodeConfigured 原语义）。
  bool get isLocalBarcodeAvailable =>
      isBarcodeConfigured ||
      isBarcodeKeyReady(_barcodeBackupProvider, getBarcodeApiKey(_barcodeBackupProvider)) ||
      _barcodeIntlMasterEnabled;

  Future<void> setBarcodeUseLocal(bool v) async {
    _barcodeUseLocal = v;
    notifyListeners();
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setBool(_keyBarcodeUseLocal, v);
  }

  Future<void> setBarcodeUseServer(bool v) async {
    _barcodeUseServer = v;
    notifyListeners();
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setBool(_keyBarcodeUseServer, v);
  }

  static bool _isRollapiKeyValid(String key) {
    if (key.isEmpty) return false;
    final parts = key.split(',');
    return parts.length == 2 && parts[0].trim().isNotEmpty && parts[1].trim().isNotEmpty;
  }

  Future<void> init() async {
    final prefs = await NamespacedPrefs.getInstance();

    // v1.4.1 默认从 30 改为 7；已存过偏好的老用户不受影响
    _expiringThresholdDays = prefs.getInt(_keyExpiringThresholdDays) ?? 7;

    final offsetsString = prefs.getString(_keyExpireWarningOffsets);
    if (offsetsString != null) {
      _expireWarningOffsets = offsetsString.split(',').map((s) => int.parse(s)).toList();
    } else {
      _expireWarningOffsets = [0, 7];
    }

    final hour = prefs.getInt(_keyExpireNotificationHour) ?? 9;
    final minute = prefs.getInt(_keyExpireNotificationMinute) ?? 0;
    _expireNotificationTime = TimeOfDay(hour: hour, minute: minute);

    _enableExpireNotification = prefs.getBool(_keyEnableExpireNotification) ?? false;

    _enableDailySummary = prefs.getBool(_keyEnableDailySummary) ?? false;
    _summaryIncludeExpiry = prefs.getBool(_keySummaryIncludeExpiry) ?? true;
    _summaryIncludeWarranty = prefs.getBool(_keySummaryIncludeWarranty) ?? true;
    _summaryIncludeMaintenance = prefs.getBool(_keySummaryIncludeMaintenance) ?? true;
    _summaryIncludeStock = prefs.getBool(_keySummaryIncludeStock) ?? true;
    _summaryIncludeActivity = prefs.getBool(_keySummaryIncludeActivity) ?? false;
    _summaryIncludeLoans = prefs.getBool(_keySummaryIncludeLoans) ?? false;
    final dsHour = prefs.getInt(_keyDailySummaryHour) ?? 8;
    final dsMinute = prefs.getInt(_keyDailySummaryMinute) ?? 0;
    _dailySummaryTime = TimeOfDay(hour: dsHour, minute: dsMinute);

    _barcodeApiProvider = prefs.getString(_keyBarcodeApiProvider) ?? 'apizero';
    _barcodeApiKeyApizero = prefs.getString(_keyBarcodeApiKeyApizero) ?? '';
    _barcodeApiKeyApizeroPro = prefs.getString(_keyBarcodeApiKeyApizeroPro) ?? '';
    _barcodeApiKeyApibyte = prefs.getString(_keyBarcodeApiKeyApibyte) ?? '';
    _barcodeApiKeyRollapi = prefs.getString(_keyBarcodeApiKeyRollapi) ?? '';
    // v1.11.3
    _barcodeBackupProvider = prefs.getString(_keyBarcodeBackupProvider) ?? 'apizero-pro';
    _barcodeIntlFallbackEnabled = prefs.getBool(_keyBarcodeIntlFallbackEnabled) ?? true;
    _barcodeUpcitemdbEnabled = prefs.getBool(_keyBarcodeUpcitemdbEnabled) ?? false;
    // v1.11.4 F1：默认开（老用户升级后国际源行为不变）
    _barcodeIntlMasterEnabled = prefs.getBool(_keyBarcodeIntlMasterEnabled) ?? true;
    _barcodeUseLocal = prefs.getBool(_keyBarcodeUseLocal) ?? true;
    _barcodeUseServer = prefs.getBool(_keyBarcodeUseServer) ?? true;
    _bookSvcUrl = prefs.getString(_keyBookSvcUrl) ?? '';
    _bookSourceConfig =
        BookSourceConfig.fromPrefsString(prefs.getString(_keyBookSourceConfig) ?? '');
    _bookLocalFallback = prefs.getBool(_keyBookLocalFallback) ?? true;
    _dataSaverMode = prefs.getBool(_keyDataSaverMode) ?? false;
    final savedViewMode = prefs.getString(_keyListViewMode);
    _listViewMode = savedViewMode == 'grid' ? 'grid' : 'list';
    _cardDensity = prefs.getString(_keyCardDensity) == 'compact'
        ? 'compact'
        : 'comfortable';
    _avatarPath = prefs.getString(_keyAvatarPath);
    _avatarSyncPrompted = prefs.getBool(_keyAvatarSyncPrompted) ?? false;
    _preserveExif = prefs.getBool(_keyPreserveExif) ?? false;
    // v1.11.0 A5：默认开——老用户升级后借出/盘点功能直接可见，无需手动开
    _enableLoans = prefs.getBool(_keyEnableLoans) ?? true;
    _enableInventory = prefs.getBool(_keyEnableInventory) ?? true;

    notifyListeners();
  }

  Future<void> setExpiringThresholdDays(int days) async {
    _expiringThresholdDays = days;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setInt(_keyExpiringThresholdDays, days);
    notifyListeners();
  }

  Future<void> setExpireWarningOffsets(List<int> offsets) async {
    _expireWarningOffsets = offsets;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setString(_keyExpireWarningOffsets, offsets.join(','));
    notifyListeners();
  }

  Future<void> setExpireNotificationTime(TimeOfDay time) async {
    _expireNotificationTime = time;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setInt(_keyExpireNotificationHour, time.hour);
    await prefs.setInt(_keyExpireNotificationMinute, time.minute);
    notifyListeners();
  }

  Future<void> toggleExpireNotification(bool enabled) async {
    _enableExpireNotification = enabled;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setBool(_keyEnableExpireNotification, enabled);
    notifyListeners();
  }

  /// C 项：每日巡检汇总开关与时间。
  Future<void> toggleDailySummary(bool enabled) async {
    _enableDailySummary = enabled;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setBool(_keyEnableDailySummary, enabled);
    notifyListeners();
  }

  Future<void> setDailySummaryTime(TimeOfDay time) async {
    _dailySummaryTime = time;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setInt(_keyDailySummaryHour, time.hour);
    await prefs.setInt(_keyDailySummaryMinute, time.minute);
    notifyListeners();
  }

  /// v1.8.1 F4：巡检内容三开关（过期到期 / 保修将至 / 库存待购）。
  Future<void> setSummaryIncludeExpiry(bool value) async {
    _summaryIncludeExpiry = value;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setBool(_keySummaryIncludeExpiry, value);
    notifyListeners();
  }

  Future<void> setSummaryIncludeWarranty(bool value) async {
    _summaryIncludeWarranty = value;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setBool(_keySummaryIncludeWarranty, value);
    notifyListeners();
  }

  Future<void> setSummaryIncludeMaintenance(bool value) async {
    _summaryIncludeMaintenance = value;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setBool(_keySummaryIncludeMaintenance, value);
    notifyListeners();
  }

  Future<void> setSummaryIncludeStock(bool value) async {
    _summaryIncludeStock = value;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setBool(_keySummaryIncludeStock, value);
    notifyListeners();
  }

  /// A 组：巡检内容开关——家庭动态段。
  Future<void> setSummaryIncludeActivity(bool value) async {
    _summaryIncludeActivity = value;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setBool(_keySummaryIncludeActivity, value);
    notifyListeners();
  }

  /// v1.11.0 §3.5：巡检内容开关——借出待还段（默认关）。
  Future<void> setSummaryIncludeLoans(bool value) async {
    _summaryIncludeLoans = value;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setBool(_keySummaryIncludeLoans, value);
    notifyListeners();
  }

  Future<void> toggleDataSaverMode(bool enabled) async {
    _dataSaverMode = enabled;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setBool(_keyDataSaverMode, enabled);
    notifyListeners();
  }

  Future<void> setListViewMode(String mode) async {
    _listViewMode = mode == 'grid' ? 'grid' : 'list';
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setString(_keyListViewMode, _listViewMode);
    notifyListeners();
  }

  /// v1.15.3 B4：切换卡片密度并持久化（默认舒适）。
  Future<void> setCardDensity(String mode) async {
    _cardDensity = mode == 'compact' ? 'compact' : 'comfortable';
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setString(_keyCardDensity, _cardDensity);
    notifyListeners();
  }

  /// 设置 / 移除本地头像（null 或空串 = 移除）。
  Future<void> setAvatarPath(String? path) async {
    _avatarPath = (path != null && path.isNotEmpty) ? path : null;
    final prefs = await NamespacedPrefs.getInstance();
    if (_avatarPath == null) {
      await prefs.remove(_keyAvatarPath);
    } else {
      await prefs.setString(_keyAvatarPath, _avatarPath!);
    }
    notifyListeners();
  }

  Future<void> setBarcodeApiProvider(String provider) async {
    _barcodeApiProvider = provider;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setString(_keyBarcodeApiProvider, provider);
    notifyListeners();
  }

  Future<void> setBarcodeApiKey(String provider, String key) async {
    final prefs = await NamespacedPrefs.getInstance();
    switch (provider) {
      case 'apizero':
        _barcodeApiKeyApizero = key;
        await prefs.setString(_keyBarcodeApiKeyApizero, key);
        break;
      case 'apizero-pro':
        _barcodeApiKeyApizeroPro = key;
        await prefs.setString(_keyBarcodeApiKeyApizeroPro, key);
        break;
      case 'apibyte':
        _barcodeApiKeyApibyte = key;
        await prefs.setString(_keyBarcodeApiKeyApibyte, key);
        break;
      case 'rollapi':
        _barcodeApiKeyRollapi = key;
        await prefs.setString(_keyBarcodeApiKeyRollapi, key);
        break;
    }
    notifyListeners();
  }

  /// v1.11.3：国内备用源（'none' = 不启用；其余 3 国内源复用该源已配 Key）。
  Future<void> setBarcodeBackupProvider(String provider) async {
    _barcodeBackupProvider = provider;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setString(_keyBarcodeBackupProvider, provider);
    notifyListeners();
  }

  /// v1.11.3：国际源（OFF 四库）总开关，默认开。
  Future<void> setBarcodeIntlFallbackEnabled(bool value) async {
    _barcodeIntlFallbackEnabled = value;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setBool(_keyBarcodeIntlFallbackEnabled, value);
    notifyListeners();
  }

  /// v1.11.4 F1：国际源总开关（父级），默认开。
  /// OFF 四库与 UPCitemdb 都受它控制——关掉后两者即使开着也不发任何国际请求。
  Future<void> setBarcodeIntlMasterEnabled(bool value) async {
    _barcodeIntlMasterEnabled = value;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setBool(_keyBarcodeIntlMasterEnabled, value);
    notifyListeners();
  }

  /// v1.11.3：UPCitemdb 兜底开关，默认关；v1.11.4 F1 起受
  /// [barcodeIntlMasterEnabled] 控制（撤销 v9「与四库互不依赖」的独立语义）。
  Future<void> setBarcodeUpcitemdbEnabled(bool value) async {
    _barcodeUpcitemdbEnabled = value;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setBool(_keyBarcodeUpcitemdbEnabled, value);
    notifyListeners();
  }

  Future<void> setBookSvcUrl(String url) async {
    _bookSvcUrl = url.trim();
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setString(_keyBookSvcUrl, _bookSvcUrl);
    notifyListeners();
  }

  Future<void> setBookSourceConfig(BookSourceConfig config) async {
    _bookSourceConfig = config;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setString(_keyBookSourceConfig, config.toPrefsString());
    notifyListeners();
  }

  Future<void> setBookLocalFallback(bool value) async {
    _bookLocalFallback = value;
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setBool(_keyBookLocalFallback, value);
    notifyListeners();
  }
}
