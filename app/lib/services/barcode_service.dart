import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// 来源标识常量（纯客户端本地版：一律 `local:` 前缀，供角标与缓存 key 使用）。
/// 命中即停不合并，source 名固定。
abstract final class BarcodeSources {
  static const String none = 'none';
  static const String localApizero = 'local:apizero';
  static const String localApizeroPro = 'local:apizero-pro';
  static const String localApibyte = 'local:apibyte';
  static const String localRollapi = 'local:rollapi';
  static const String localOff = 'local:off';
  static const String localBeauty = 'local:beauty';
  static const String localProducts = 'local:products';
  static const String localPetfood = 'local:petfood';
  static const String localUpcitemdb = 'local:upcitemdb';

  /// 由 [source] 派生商品名旁角标的显示名（去 `local:` 前缀）。
  /// 非本批来源（如 'none'）返回 null，调用侧不显示。
  static String? badgeLabel(String source) {
    if (source == none) return null;
    if (source.startsWith('local:')) return source.substring('local:'.length);
    return null;
  }

  /// 商品表单角标文案（§4.5）：`本机·<源名>`。国际源用中文俗称
  /// （OFF / 美妆 / 日用品 / 宠物 / UPCitemdb）；国内源保留英文名。
  /// 非本批来源返回 null，调用侧不显示角标。
  static String? badgeText(String source) {
    const m = <String, String>{
      localApizero: '本机·apizero',
      localApizeroPro: '本机·apizero-pro',
      localApibyte: '本机·apibyte',
      localRollapi: '本机·rollapi',
      localOff: '本机·OFF',
      localBeauty: '本机·美妆',
      localProducts: '本机·日用品',
      localPetfood: '本机·宠物',
      localUpcitemdb: '本机·UPCitemdb',
    };
    return m[source];
  }
}

class BarcodeResult {
  final String barcode;
  final bool found;
  final String? name;
  final String? brand;
  final String? manufacturer;
  final String? spec;
  final double? price;
  final String? category;
  final String? description;
  final String? imageUrl;
  final String source;

  BarcodeResult({
    required this.barcode,
    required this.found,
    required this.source,
    this.name,
    this.brand,
    this.manufacturer,
    this.spec,
    this.price,
    this.category,
    this.description,
    this.imageUrl,
  });
}

class BarcodeService {
  static const String _factsUserAgent =
      'TidyApp/1.11.3 (self-hosted; contact: local)';

  /// 可注入的 http client（单测用 MockClient 拦截）。
  static http.Client _client = http.Client();
  @visibleForTesting
  static set client(http.Client c) => _client = c;

  /// OFF 四库：type token -> 域名 与 source 名。
  /// token 为 `status_verbose` 里 "different product type: <type>" 的实测值
  /// （food/beauty/product/petfood，勿用 other）。
  static const Map<String, String> _factsHosts = {
    'food': 'world.openfoodfacts.org',
    'beauty': 'world.openbeautyfacts.org',
    'product': 'world.openproductsfacts.org',
    'petfood': 'world.openpetfoodfacts.org',
  };
  static const Map<String, String> _factsSource = {
    'food': BarcodeSources.localOff,
    'beauty': BarcodeSources.localBeauty,
    'product': BarcodeSources.localProducts,
    'petfood': BarcodeSources.localPetfood,
  };
  static const List<String> _factsOrder = ['food', 'beauty', 'product', 'petfood'];

  /// 现有主源单查（保留原签名，供本机测试卡等调用点使用，只测单主源）。
  static Future<BarcodeResult> queryBarcode({
    required String provider,
    required String apiKey,
    required String barcode,
  }) async {
    switch (provider) {
      case 'apizero':
        return _queryApizero(apiKey, barcode);
      case 'apizero-pro':
        return _queryApizeroPro(apiKey, barcode);
      case 'apibyte':
        return _queryApibyte(apiKey, barcode);
      case 'rollapi':
        return _queryRollapi(apiKey, barcode);
      default:
        return _queryApizero(apiKey, barcode);
    }
  }

  /// v1.11.3 本机三级链：主源 → 国内备源 → 国际段（OFF 四库 → UPCitemdb）。
  /// 命中即停不合并；任一级 found=false / 异常都继续下一级；全失败返回 source:'none' 不抛。
  ///
  /// v1.11.4 F1：国际段改为真父子——[intlMasterEnabled] 关闭时，
  /// [intlEnabled] 与 [upcEnabled] 即使为真也不发任何国际请求（撤销 v9「UPC 独立」语义）。
  static Future<BarcodeResult> queryBarcodeWithFallback({
    required String barcode,
    required String provider,
    required String backupProvider,
    required String apiKey,
    required String backupApiKey,
    required bool intlMasterEnabled,
    required bool intlEnabled,
    required bool upcEnabled,
  }) async {
    // 1. 主源
    try {
      final r = await queryBarcode(provider: provider, apiKey: apiKey, barcode: barcode);
      if (r.found) return r;
    } catch (_) {}
    // 2. 国内备源（'none' 或 == 主源时跳过）
    if (backupProvider.isNotEmpty &&
        backupProvider != 'none' &&
        backupProvider != provider) {
      try {
        final r = await queryBarcode(provider: backupProvider, apiKey: backupApiKey, barcode: barcode);
        if (r.found) return r;
      } catch (_) {}
    }
    // 3. 国际段（仅在总开关打开时参与；OFF 四库在前、UPCitemdb 兜底在后）
    if (intlMasterEnabled) {
      if (intlEnabled) {
        final r = await _queryOpenFactsChain(barcode);
        if (r.found) return r;
      }
      if (upcEnabled) {
        final r = await _queryUpcItemdb(barcode);
        if (r != null && r.found) return r;
      }
    }
    // 4. 全失败
    return BarcodeResult(barcode: barcode, found: false, source: BarcodeSources.none);
  }

  // ---------- OFF 四库轮询 ----------

  static Future<BarcodeResult> _queryOpenFactsChain(String barcode) async {
    // 队列 + visited：命中即停；status_verbose 提示跳库时把目标插到队首，
    // visited 保证已试库不重访（防 A→B→A 死循环），重复插入无害。
    final queue = _factsOrder.toList();
    final visited = <String>{};
    while (queue.isNotEmpty) {
      final type = queue.removeAt(0);
      if (visited.contains(type)) continue;
      visited.add(type);
      final probe = await _queryOpenFacts(type, barcode);
      if (probe.hit != null) return probe.hit!;
      // redirectType 是 public final 字段，!= null 不触发类型提升，故用局部变量。
      final redirect = probe.redirectType;
      if (redirect != null && !visited.contains(redirect)) {
        queue.insert(0, redirect);
      }
    }
    return BarcodeResult(barcode: barcode, found: false, source: BarcodeSources.none);
  }

  static Future<_FactsProbe> _queryOpenFacts(String type, String barcode) async {
    final host = _factsHosts[type];
    if (host == null) return const _FactsProbe();
    try {
      final uri = Uri.https(
        host,
        '/api/v2/product/$barcode.json',
        {'fields': 'product_name,brands,quantity,categories,image_front_url,image_url'},
      );
      // 用 send + Response.fromStream：404 不抛异常，仍可读到含 status_verbose 的 body，
      // 用于「条码在别的库」的跨库路由判读（http.get 对 4xx 抛 ClientException，message 不含 body）。
      final request = http.Request('GET', uri);
      request.headers['User-Agent'] = _factsUserAgent;
      final stream = await _client.send(request).timeout(const Duration(seconds: 6));
      final response = await http.Response.fromStream(stream);
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      if (json['status'] == 1) {
        final p = json['product'] as Map<String, dynamic>? ?? const {};
        return _FactsProbe(
          hit: BarcodeResult(
            barcode: barcode,
            found: true,
            source: _factsSource[type] ?? BarcodeSources.none,
            name: _strOrNull(p['product_name']),
            brand: _strOrNull(p['brands']),
            spec: _strOrNull(p['quantity']),
            category: _strOrNull(p['categories']),
            imageUrl: _strOrNull(p['image_front_url']) ?? _strOrNull(p['image_url']),
          ),
        );
      }
      final verbose = _strOrNull(json['status_verbose']) ?? '';
      final m = RegExp('different product type:\\s*(\\w+)').firstMatch(verbose);
      if (m != null) return _FactsProbe(redirectType: m.group(1));
    } catch (_) {}
    return const _FactsProbe();
  }

  // ---------- UPCitemdb 可选兜底 ----------

  static Future<BarcodeResult?> _queryUpcItemdb(String barcode) async {
    try {
      final uri = Uri.https('api.upcitemdb.com', '/prod/trial/lookup', {'upc': barcode});
      final response = await _client
          .get(uri, headers: {'User-Agent': _factsUserAgent})
          .timeout(const Duration(seconds: 6));
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      if (json['code'] == 'OK') {
        final items = json['items'] as List<dynamic>?;
        if (items != null && items.isNotEmpty) {
          final it = items.first as Map<String, dynamic>;
          return BarcodeResult(
            barcode: barcode,
            found: true,
            source: BarcodeSources.localUpcitemdb,
            name: _strOrNull(it['title']),
            brand: _strOrNull(it['brand']),
            category: _strOrNull(it['category']),
            imageUrl: _firstImage(it['images']),
          );
        }
      }
    } catch (_) {}
    return null;
  }

  // ---------- 国内源（现有 4 解析器，仅回填 source） ----------

  static Future<BarcodeResult> _queryApizero(String apiKey, String barcode) async {
    final uri = Uri.https('v1.apizero.cn', '/api/barcode-lookup', {
      'barcode': barcode,
    });
    final headers = <String, String>{};
    if (apiKey.isNotEmpty) {
      headers['Authorization'] = apiKey;
    }
    final response = await _client.get(uri, headers: headers);
    final json = jsonDecode(response.body) as Map<String, dynamic>;

    if (json['code'] == 0 && json['data'] != null) {
      final data = json['data'] as Map<String, dynamic>;
      return BarcodeResult(
        barcode: data['barcode'] as String? ?? barcode,
        found: data['found'] as bool? ?? false,
        source: BarcodeSources.localApizero,
        name: data['name'] as String?,
        brand: data['brand'] as String?,
        manufacturer: data['manufacturer'] as String?,
        spec: data['spec'] as String?,
        price: (data['price'] as num?)?.toDouble(),
        category: data['category'] as String?,
        description: data['description'] as String?,
        imageUrl: data['image'] as String?,
      );
    }

    throw Exception(json['msg'] ?? '请求失败');
  }

  static Future<BarcodeResult> _queryApizeroPro(String apiKey, String barcode) async {
    final uri = Uri.https('v1.apizero.cn', '/api/barcode-gs1', {
      'code': barcode,
    });
    final headers = <String, String>{};
    if (apiKey.isNotEmpty) {
      headers['Authorization'] = apiKey;
    }
    final response = await _client.get(uri, headers: headers);
    final json = jsonDecode(response.body) as Map<String, dynamic>;

    if (json['code'] == 0 && json['data'] != null) {
      final data = json['data'] as Map<String, dynamic>;
      final images = data['images'] as List<dynamic>?;
      final firstImage = (images != null && images.isNotEmpty) ? images.first as String : null;
      return BarcodeResult(
        barcode: data['barcode'] as String? ?? barcode,
        found: data['found'] as bool? ?? false,
        source: BarcodeSources.localApizeroPro,
        name: data['name'] as String?,
        brand: data['brand'] as String?,
        manufacturer: data['manufacturer'] as String?,
        spec: data['specification'] as String?,
        price: double.tryParse(data['price']?.toString() ?? ''),
        category: data['category'] as String?,
        description: data['feature'] as String?,
        imageUrl: firstImage,
      );
    }

    throw Exception(json['msg'] ?? '请求失败');
  }

  static Future<BarcodeResult> _queryApibyte(String apiKey, String barcode) async {
    final uri = Uri.https('apione.apibyte.cn', '/api/barcode', {
      'key': apiKey,
      'barcode': barcode,
    });
    final response = await _client.get(uri);
    final json = jsonDecode(response.body) as Map<String, dynamic>;

    if (json['code'] == 200 && json['data'] != null) {
      final data = json['data'] as Map<String, dynamic>;
      return BarcodeResult(
        barcode: data['barcode'] as String? ?? barcode,
        found: data['found'] as bool? ?? false,
        source: BarcodeSources.localApibyte,
        name: data['goods_name'] as String?,
        brand: data['brand'] as String?,
        manufacturer: data['company'] as String?,
        spec: data['specification'] as String?,
        price: double.tryParse(data['price']?.toString() ?? ''),
        category: data['category'] as String?,
        description: data['description'] as String?,
        imageUrl: data['image'] as String?,
      );
    }

    throw Exception(json['msg'] ?? '请求失败');
  }

  static Future<BarcodeResult> _queryRollapi(String apiKey, String barcode) async {
    final parts = apiKey.split(',');
    if (parts.length != 2 || parts[0].isEmpty || parts[1].isEmpty) {
      throw Exception('rollapi 需要 app_id 和 app_secret，格式：app_id,app_secret');
    }
    final appId = parts[0].trim();
    final appSecret = parts[1].trim();

    final uri = Uri.https('www.mxnzp.com', '/api/barcode/goods/details', {
      'barcode': barcode,
      'app_id': appId,
      'app_secret': appSecret,
    });
    final response = await _client.get(uri);
    final json = jsonDecode(response.body) as Map<String, dynamic>;

    if (json['code'] == 1 && json['data'] != null) {
      final data = json['data'] as Map<String, dynamic>;
      return BarcodeResult(
        barcode: data['barcode'] as String? ?? barcode,
        found: true,
        source: BarcodeSources.localRollapi,
        name: data['goodsName'] as String?,
        brand: data['brand'] as String?,
        manufacturer: data['supplier'] as String?,
        spec: data['standard'] as String?,
        price: double.tryParse(data['price']?.toString() ?? ''),
        category: null,
        description: null,
        imageUrl: null,
      );
    }

    throw Exception(json['msg'] ?? '请求失败');
  }

  // ---------- 私有工具 ----------

  static String? _strOrNull(dynamic v) {
    if (v == null) return null;
    final s = v.toString().trim();
    return s.isEmpty ? null : s;
  }

  static String? _firstImage(dynamic images) {
    if (images is! List) return null;
    for (final i in images) {
      final s = _strOrNull(i);
      if (s != null) return s;
    }
    return null;
  }
}

/// OFF 单库探测结果：命中返回 [hit]，跨库提示返回 [redirectType]。
class _FactsProbe {
  final BarcodeResult? hit;
  final String? redirectType;
  const _FactsProbe({this.hit, this.redirectType});
}
