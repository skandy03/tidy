import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'barcode_service.dart';

/// v1.11.3 扫码结果本地缓存：SharedPreferences 单键存 `Map<cacheKey, entry>`。
/// cacheKey 按「源组合」隔离——主源 / 备源 / 国际源总开关 / 国际源开关 / UPC 开关
/// 任一变化即不读旧缓存（v1.11.4 F1 起总开关也进 key）。
/// 已知限制：cacheKey 不含 apiKey，重配同一主源的 Key 后仍读旧缓存（Key 变化不改变源组合）。
class BarcodeCache {
  static const String _key = 'barcode_cache_v1';
  static const int _maxEntries = 500;
  static const Duration _hitTtl = Duration(days: 30);
  static const Duration _missTtl = Duration(days: 7);

  /// cacheKey：`provider|backupProvider|intlMaster|intl|upc|barcode`。
  static String buildKey({
    required String provider,
    required String backupProvider,
    required bool intlMasterEnabled,
    required bool intlEnabled,
    required bool upcEnabled,
    required String barcode,
  }) {
    return '$provider|$backupProvider|${intlMasterEnabled ? 'm' : 'nm'}'
        '|${intlEnabled ? 'on' : 'off'}|${upcEnabled ? 'upc' : 'off'}|$barcode';
  }

  /// 未过期直接返回；过期删除该条并返回 null（由调用侧走网络）。
  static Future<BarcodeResult?> read({
    required String provider,
    required String backupProvider,
    required bool intlMasterEnabled,
    required bool intlEnabled,
    required bool upcEnabled,
    required String barcode,
  }) async {
    final key = buildKey(
      provider: provider,
      backupProvider: backupProvider,
      intlMasterEnabled: intlMasterEnabled,
      intlEnabled: intlEnabled,
      upcEnabled: upcEnabled,
      barcode: barcode,
    );
    final map = await _load();
    final raw = map[key];
    if (raw is! Map<String, dynamic>) return null;
    final q = DateTime.tryParse(raw['queriedAt']?.toString() ?? '');
    if (q == null) {
      map.remove(key);
      await _save(map);
      return null;
    }
    final ttl = raw['found'] == true ? _hitTtl : _missTtl;
    final age = DateTime.now().toUtc().difference(q.toUtc());
    if (age > ttl) {
      map.remove(key);
      await _save(map);
      return null;
    }
    return BarcodeResult(
      barcode: raw['barcode']?.toString() ?? barcode,
      found: raw['found'] == true,
      source: raw['source']?.toString() ?? BarcodeSources.none,
      name: _strOrNull(raw['name']),
      brand: _strOrNull(raw['brand']),
      manufacturer: _strOrNull(raw['manufacturer']),
      spec: _strOrNull(raw['spec']),
      price: (raw['price'] is num) ? (raw['price'] as num).toDouble() : null,
      category: _strOrNull(raw['category']),
      description: _strOrNull(raw['description']),
      imageUrl: _strOrNull(raw['imageUrl']),
    );
  }

  /// 写最终结果（含 found=false）；写后按 queriedAt 升序 LRU 裁剪到 [\_maxEntries]。
  static Future<void> write({
    required BarcodeResult result,
    required String provider,
    required String backupProvider,
    required bool intlMasterEnabled,
    required bool intlEnabled,
    required bool upcEnabled,
    required String barcode,
  }) async {
    final map = await _load();
    map[buildKey(
      provider: provider,
      backupProvider: backupProvider,
      intlMasterEnabled: intlMasterEnabled,
      intlEnabled: intlEnabled,
      upcEnabled: upcEnabled,
      barcode: barcode,
    )] = <String, dynamic>{
      'barcode': result.barcode,
      'found': result.found,
      'source': result.source,
      'name': result.name,
      'brand': result.brand,
      'manufacturer': result.manufacturer,
      'spec': result.spec,
      'price': result.price,
      'category': result.category,
      'description': result.description,
      'imageUrl': result.imageUrl,
      'queriedAt': DateTime.now().toUtc().toIso8601String(),
    };
    if (map.length > _maxEntries) {
      final entries = map.entries.toList()
        ..sort((a, b) => _q(a.value).compareTo(_q(b.value)));
      // 超限量先算一次再删：若在循环条件里每轮重算 map.length - _maxEntries，
      // 删除后上限随之缩小，会少删（如 502 条只删 1 条）。
      final excess = map.length - _maxEntries;
      for (int i = 0; i < excess; i++) {
        map.remove(entries[i].key);
      }
    }
    await _save(map);
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }

  static DateTime _q(Map<String, dynamic> entry) {
    return DateTime.tryParse(entry['queriedAt']?.toString() ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  }

  static String? _strOrNull(dynamic v) {
    if (v == null) return null;
    final s = v.toString().trim();
    return s.isEmpty ? null : s;
  }

  static Future<Map<String, dynamic>> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return <String, dynamic>{};
    try {
      final j = jsonDecode(raw);
      if (j is Map<String, dynamic>) return j;
    } catch (_) {}
    return <String, dynamic>{};
  }

  static Future<void> _save(Map<String, dynamic> map) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(map));
  }
}
