import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/services/barcode_cache.dart';
import 'package:tidy/services/barcode_service.dart';
import 'package:tidy/services/settings_backup_service.dart';
import 'package:tidy/utils/prefs_namespace.dart';

/// v1.11.3 F1 专项单测：本机三级扫码链 + OFF 四库轮询 + UPCitemdb 独立开关
/// + 扫码结果本地缓存（源组合隔离 / TTL / LRU / UTC）+ 设置备份往返。
///
/// 手法：`BarcodeService.client` 注入 MockClient 拦截全部请求；
/// 四库段走 `send` + `Response.fromStream`（404 不抛，仍可读 status_verbose）。
void main() {
  /// 国内源响应：code/data 命中即 found=true，否则抛（由链层吞掉继续下一级）。
  String domesticOk(String name) => jsonEncode({
        'code': 0,
        'msg': 'ok',
        'data': {'barcode': '123', 'found': true, 'name': name},
      });
  String domesticMiss() => jsonEncode({
        'code': 0,
        'msg': 'ok',
        'data': {'barcode': '123', 'found': false},
      });

  /// OFF 单库命中响应。
  String offHit(String productType, {String? name}) => jsonEncode({
        'status': 1,
        'product': {'product_name': name ?? '$productType name'},
      });

  /// OFF 未命中响应：`product not found` 与跨库提示 `different product type: <type>`。
  String offMiss([String? productType]) => jsonEncode({
        'status': 0,
        'status_verbose': productType == null
            ? 'product not found'
            : 'product found with a different product type: $productType',
      });

  /// UPCitemdb 响应：注意有 `items` 包裹层。
  String upcOk(String title) => jsonEncode({
        'code': 'OK',
        'total': 1,
        'items': [
          {
            'title': title,
            'brand': 'brand',
            'category': 'cat',
            'images': ['https://i/a.jpg'],
          }
        ],
      });

  http.Response json(int status, Map<String, dynamic> body) => http.Response(
        jsonEncode(body),
        status,
        headers: const {'Content-Type': 'application/json'},
      );

  Future<BarcodeResult> fallback(
    http.Client c, {
    String provider = 'apizero',
    String backupProvider = 'none',
    bool intlMaster = true,
    bool intl = false,
    bool upc = false,
    String barcode = '123',
  }) {
    BarcodeService.client = c;
    return BarcodeService.queryBarcodeWithFallback(
      barcode: barcode,
      provider: provider,
      backupProvider: backupProvider,
      apiKey: '',
      backupApiKey: '',
      intlMasterEnabled: intlMaster,
      intlEnabled: intl,
      upcEnabled: upc,
    );
  }

  group('三级链', () {
    test('主源命中即停，不触发备源', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        return json(200, jsonDecode(domesticOk('P1')) as Map<String, dynamic>);
      });
      final r = await fallback(client, backupProvider: 'apizero-pro');
      expect(r.found, isTrue);
      expect(r.source, BarcodeSources.localApizero);
      expect(r.name, 'P1');
      expect(calls, 1);
    });

    test('主源 found=false → 备源命中', () async {
      final client = MockClient((req) async {
        if (req.url.path.endsWith('/api/barcode-lookup')) {
          return json(
              200, jsonDecode(domesticMiss()) as Map<String, dynamic>);
        }
        return json(
            200, jsonDecode(domesticOk('B')) as Map<String, dynamic>);
      });
      final r = await fallback(client, backupProvider: 'apizero-pro');
      expect(r.found, isTrue);
      expect(r.source, BarcodeSources.localApizeroPro);
      expect(r.name, 'B');
    });

    test('备源 == 主源时跳过，只调 1 次', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        return json(
            200, jsonDecode(domesticMiss()) as Map<String, dynamic>);
      });
      final r = await fallback(client,
          backupProvider: 'apizero', intl: true);
      expect(r.found, isFalse);
      expect(r.source, BarcodeSources.none);
      expect(calls, 1 + 4); // 主源 1 + 四库 4
    });

    test("备源 'none' 时跳过，只走主源与后级", () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        return json(
            200, jsonDecode(domesticMiss()) as Map<String, dynamic>);
      });
      final r = await fallback(client, backupProvider: 'none');
      expect(r.found, isFalse);
      expect(r.source, BarcodeSources.none);
      expect(calls, 1);
    });

    test('四级全 miss 返回 found=false / source:none，不抛', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        if (req.url.host == 'api.upcitemdb.com') {
          return json(200, {'code': 'NOT_OK', 'items': const <Map>[]});
        }
        if (req.url.host.endsWith('facts.org')) {
          return json(
              404, jsonDecode(offMiss()) as Map<String, dynamic>);
        }
        return json(
            200, jsonDecode(domesticMiss()) as Map<String, dynamic>);
      });
      final r = await fallback(client,
          backupProvider: 'apizero-pro', intl: true, upc: true);
      expect(r.found, isFalse);
      expect(r.source, BarcodeSources.none);
      expect(calls, 1 + 1 + 4 + 1);
    });
  });

  group('OFF 四库轮询', () {
    test('跨库路由：FOOD 提示 product → 跳到 PRODUCTS 命中（beauty/petfood 被跳过）',
        () async {
      final order = <String>[];
      final client = MockClient((req) async {
        if (req.url.host.endsWith('facts.org')) order.add(req.url.host);
        switch (req.url.host) {
          case 'world.openfoodfacts.org':
            return json(
                404, jsonDecode(offMiss('product')) as Map<String, dynamic>);
          case 'world.openproductsfacts.org':
            return json(
                200, jsonDecode(offHit('product', name: 'P')) as Map<String, dynamic>);
          default:
            return json(
                404, jsonDecode(offMiss()) as Map<String, dynamic>);
        }
      });
      final r = await fallback(client,
          backupProvider: 'none', intl: true);
      expect(r.found, isTrue);
      expect(r.source, BarcodeSources.localProducts);
      expect(r.name, 'P');
      expect(order,
          ['world.openfoodfacts.org', 'world.openproductsfacts.org']);
    });

    test('四个 token 全覆盖：food → beauty → product → petfood 逐个命中',
        () async {
      final order = <String>[];
      final client = MockClient((req) async {
        if (req.url.host.endsWith('facts.org')) order.add(req.url.host);
        switch (req.url.host) {
          case 'world.openfoodfacts.org':
            return json(
                404, jsonDecode(offMiss('beauty')) as Map<String, dynamic>);
          case 'world.openbeautyfacts.org':
            return json(
                404, jsonDecode(offMiss('product')) as Map<String, dynamic>);
          case 'world.openproductsfacts.org':
            return json(
                404, jsonDecode(offMiss('petfood')) as Map<String, dynamic>);
          case 'world.openpetfoodfacts.org':
            return json(
                200,
                jsonDecode(
                    offHit('petfood', name: 'F')) as Map<String, dynamic>);
          default:
            return json(
                404, jsonDecode(offMiss()) as Map<String, dynamic>);
        }
      });
      final r = await fallback(client,
          backupProvider: 'none', intl: true);
      expect(r.found, isTrue);
      expect(r.source, BarcodeSources.localPetfood);
      expect(r.name, 'F');
      expect(order.length, 4);
      expect(order.first, 'world.openfoodfacts.org');
      expect(order.last, 'world.openpetfoodfacts.org');
    });

    test("无效 token 'other' 不崩溃、不插假域名，按序继续四库", () async {
      final order = <String>[];
      final client = MockClient((req) async {
        if (req.url.host.endsWith('facts.org')) {
          order.add(req.url.host);
          return req.url.host == 'world.openfoodfacts.org'
              ? json(404,
                  jsonDecode(offMiss('other')) as Map<String, dynamic>)
              : json(
                  404, jsonDecode(offMiss()) as Map<String, dynamic>);
        }
        return json(
            200, jsonDecode(domesticMiss()) as Map<String, dynamic>);
      });
      final r = await fallback(client,
          backupProvider: 'none', intl: true);
      expect(r.found, isFalse);
      expect(order, const [
        'world.openfoodfacts.org',
        'world.openbeautyfacts.org',
        'world.openproductsfacts.org',
        'world.openpetfoodfacts.org',
      ]);
    });

    test('四库全 miss → found=false / source:none，不抛', () async {
      var calls = 0;
      final client = MockClient((req) async {
        if (req.url.host.endsWith('facts.org')) calls++;
        return json(
            404, jsonDecode(offMiss()) as Map<String, dynamic>);
      });
      final r = await fallback(client,
          backupProvider: 'none', intl: true);
      expect(r.found, isFalse);
      expect(r.source, BarcodeSources.none);
      expect(calls, 4);
    });

    test('四库请求全部带自定义 User-Agent', () async {
      final uas = <String?>[];
      final client = MockClient((req) async {
        if (req.url.host.endsWith('facts.org')) {
          uas.add(req.headers['User-Agent']);
        }
        return json(
            404, jsonDecode(offMiss()) as Map<String, dynamic>);
      });
      await fallback(client, backupProvider: 'none', intl: true);
      expect(uas.length, 4);
      for (final ua in uas) {
        expect(ua, startsWith('TidyApp/'));
        expect(ua, contains('self-hosted'));
      }
    });

    test('普通 404（无跨库提示）→ 继续下一库，直到 PETFOOD 命中', () async {
      final order = <String>[];
      final client = MockClient((req) async {
        if (req.url.host.endsWith('facts.org')) order.add(req.url.host);
        switch (req.url.host) {
          case 'world.openpetfoodfacts.org':
            return json(
                200,
                jsonDecode(
                    offHit('petfood', name: 'Z')) as Map<String, dynamic>);
          case 'world.openfoodfacts.org':
          case 'world.openbeautyfacts.org':
          case 'world.openproductsfacts.org':
            return json(
                404, jsonDecode(offMiss()) as Map<String, dynamic>);
          default:
            return json(
                200, jsonDecode(domesticMiss()) as Map<String, dynamic>);
        }
      });
      final r = await fallback(client,
          backupProvider: 'none', intl: true);
      expect(r.found, isTrue);
      expect(r.source, BarcodeSources.localPetfood);
      expect(order, const [
        'world.openfoodfacts.org',
        'world.openbeautyfacts.org',
        'world.openproductsfacts.org',
        'world.openpetfoodfacts.org',
      ]);
    });
  });

  group('UPCitemdb 可选兜底', () {
    test('命中：items[0] 解析出 name/brand/category/imageUrl', () async {
      final client = MockClient((req) async {
        if (req.url.host == 'api.upcitemdb.com') {
          return json(
              200, jsonDecode(upcOk('T')) as Map<String, dynamic>);
        }
        return json(
            200, jsonDecode(domesticMiss()) as Map<String, dynamic>);
      });
      final r = await fallback(client, backupProvider: 'none', upc: true);
      expect(r.found, isTrue);
      expect(r.source, BarcodeSources.localUpcitemdb);
      expect(r.name, 'T');
      expect(r.brand, 'brand');
      expect(r.category, 'cat');
      expect(r.imageUrl, 'https://i/a.jpg');
    });

    test('429 / 网络异常 → 返回 found=false，不抛', () async {
      for (final mode in const [0, 1]) {
        final client = MockClient((req) async {
          if (req.url.host == 'api.upcitemdb.com') {
            if (mode == 0) {
              return http.Response('rate limited', 429);
            }
            throw TimeoutException('timeout');
          }
          return json(
              200, jsonDecode(domesticMiss()) as Map<String, dynamic>);
        });
        final r = await fallback(client,
            backupProvider: 'none', upc: true);
        expect(r.found, isFalse, reason: 'mode $mode');
        expect(r.source, BarcodeSources.none, reason: 'mode $mode');
      }
    });

    test('UPC 关闭时零请求', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        return json(
            200, jsonDecode(domesticMiss()) as Map<String, dynamic>);
      });
      final r = await fallback(client, backupProvider: 'none', upc: false);
      expect(r.found, isFalse);
      expect(calls, 1);
    });
  });

  group('v1.11.4 F1 国际源父子层级（撤销 v9 UPC 独立）', () {
    test('master 开 + intl 关 + upc 开 → 四库零请求，UPC 照常补查并命中', () async {
      var facts = 0;
      var upc = 0;
      final client = MockClient((req) async {
        if (req.url.host.endsWith('facts.org')) {
          facts++;
          return json(
              404, jsonDecode(offMiss()) as Map<String, dynamic>);
        }
        if (req.url.host == 'api.upcitemdb.com') {
          upc++;
          return json(
              200, jsonDecode(upcOk('U')) as Map<String, dynamic>);
        }
        return json(
            200, jsonDecode(domesticMiss()) as Map<String, dynamic>);
      });
      final r = await fallback(client,
          backupProvider: 'none', intlMaster: true, intl: false, upc: true);
      expect(facts, 0);
      expect(upc, 1);
      expect(r.found, isTrue);
      expect(r.source, BarcodeSources.localUpcitemdb);
      expect(r.name, 'U');
    });

    test('master 关 + intl 开 + upc 开 → 四库与 UPC 均零请求（父级关断子级）', () async {
      var facts = 0;
      var upc = 0;
      final client = MockClient((req) async {
        if (req.url.host.endsWith('facts.org')) facts++;
        if (req.url.host == 'api.upcitemdb.com') upc++;
        return json(
            200, jsonDecode(domesticMiss()) as Map<String, dynamic>);
      });
      final r = await fallback(client,
          backupProvider: 'none', intlMaster: false, intl: true, upc: true);
      expect(facts, 0);
      expect(upc, 0);
      expect(r.found, isFalse);
      expect(r.source, BarcodeSources.none);
    });

    test('master 关 + intl 开 + upc 关 → 四库零请求', () async {
      var facts = 0;
      final client = MockClient((req) async {
        if (req.url.host.endsWith('facts.org')) facts++;
        return json(
            200, jsonDecode(domesticMiss()) as Map<String, dynamic>);
      });
      final r = await fallback(client,
          backupProvider: 'none', intlMaster: false, intl: true, upc: false);
      expect(facts, 0);
      expect(r.found, isFalse);
      expect(r.source, BarcodeSources.none);
    });

    test('master 开 + intl 开 + upc 开 → 四库 4 + UPC 1（子级全参与）', () async {
      var facts = 0;
      var upc = 0;
      final client = MockClient((req) async {
        if (req.url.host.endsWith('facts.org')) {
          facts++;
          return json(
              404, jsonDecode(offMiss()) as Map<String, dynamic>);
        }
        if (req.url.host == 'api.upcitemdb.com') {
          upc++;
          return json(200, {'code': 'NOT_OK', 'items': const <Map>[]});
        }
        return json(
            200, jsonDecode(domesticMiss()) as Map<String, dynamic>);
      });
      final r = await fallback(client,
          backupProvider: 'none', intlMaster: true, intl: true, upc: true);
      expect(facts, 4);
      expect(upc, 1);
      expect(r.found, isFalse);
      expect(r.source, BarcodeSources.none);
    });
  });

  /// v1.11.4 G：全链路诊断 helper（与 [fallback] 同款，只换入口）。
  Future<List<BarcodeDiagnosticEntry>> diagnose(
    http.Client c, {
    String provider = 'apizero',
    String backupProvider = 'none',
    bool intlMaster = true,
    bool intl = false,
    bool upc = false,
    String barcode = '123',
  }) {
    BarcodeService.client = c;
    return BarcodeService.diagnoseBarcode(
      barcode: barcode,
      provider: provider,
      backupProvider: backupProvider,
      apiKey: '',
      backupApiKey: '',
      intlMasterEnabled: intlMaster,
      intlEnabled: intl,
      upcEnabled: upc,
    );
  }

  group('v1.11.4 G 全链路诊断（四级全跑，不受命中即停限制）', () {
    test('主源命中也照跑备源 / 四库 / UPC，逐行收集结果', () async {
      var backup = 0;
      var facts = 0;
      var upc = 0;
      final client = MockClient((req) async {
        if (req.url.host == 'v1.apizero.cn') {
          if (req.url.path == '/api/barcode-gs1') {
            backup++;
            return json(200, jsonDecode(domesticMiss()) as Map<String, dynamic>);
          }
          return json(200, jsonDecode(domesticOk('P1')) as Map<String, dynamic>);
        }
        if (req.url.host.endsWith('facts.org')) {
          facts++;
          return json(404, jsonDecode(offMiss()) as Map<String, dynamic>);
        }
        if (req.url.host == 'api.upcitemdb.com') {
          upc++;
          return json(200, jsonDecode(upcOk('U')) as Map<String, dynamic>);
        }
        return json(200, jsonDecode(domesticMiss()) as Map<String, dynamic>);
      });
      final entries = await diagnose(client,
          backupProvider: 'apizero-pro', intl: true, upc: true);
      // 主源命中也不早停：备源 / 四库 / UPC 全跑
      expect(backup, 1);
      expect(facts, 4);
      expect(upc, 1);
      // 1 主源 + 1 备源 + 4 四库 + 1 UPC
      expect(entries.length, 7);
      expect(entries.first.source, '主源 · apizero');
      expect(entries.first.status, 'hit');
      expect(entries.first.detail, 'P1');
      expect(entries[1].status, 'miss');
      expect(entries.last.source, 'UPCitemdb');
      expect(entries.last.status, 'hit');
      expect(entries.last.detail, 'U');
    });

    test('关国际源总开关 → OFF / UPC 两行跳过，零国际请求', () async {
      var facts = 0;
      var upc = 0;
      final client = MockClient((req) async {
        if (req.url.host.endsWith('facts.org')) facts++;
        if (req.url.host == 'api.upcitemdb.com') upc++;
        return json(200, jsonDecode(domesticOk('P1')) as Map<String, dynamic>);
      });
      final entries =
          await diagnose(client, intlMaster: false, intl: true, upc: true);
      expect(facts, 0);
      expect(upc, 0);
      // 主源 / 备用源(未配置) / OFF 四库(skip) / UPCitemdb(skip)
      expect(entries.length, 4);
      final off = entries.firstWhere((e) => e.source.startsWith('OFF 四库'));
      final upcRow = entries.firstWhere((e) => e.source == 'UPCitemdb');
      expect(off.status, 'skip');
      expect(off.detail, '国际源已关');
      expect(upcRow.status, 'skip');
      expect(upcRow.detail, '国际源已关');
    });

    test('某级异常只记本行失败，其余级照常执行', () async {
      final client = MockClient((req) async {
        if (req.url.host == 'v1.apizero.cn') throw Exception('boom');
        if (req.url.host.endsWith('facts.org')) {
          return json(404, jsonDecode(offMiss()) as Map<String, dynamic>);
        }
        if (req.url.host == 'api.upcitemdb.com') {
          return json(200, jsonDecode(upcOk('U')) as Map<String, dynamic>);
        }
        return json(200, jsonDecode(domesticMiss()) as Map<String, dynamic>);
      });
      final entries = await diagnose(client, intl: true, upc: true);
      // 主源 fail + 备用源 skip(none) + 四库 4 行 + UPC 1 行
      expect(entries.length, 7);
      expect(entries.first.status, 'fail');
      expect(entries.first.detail, contains('boom'));
      expect(entries.last.status, 'hit');
    });

    test('诊断不写扫码缓存', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final client = MockClient((req) async =>
          json(200, jsonDecode(domesticOk('P1')) as Map<String, dynamic>));
      await diagnose(client, intl: true, upc: true);
      final prefs = await NamespacedPrefs.getInstance();
      expect(prefs.getString('barcode_cache_v1'), isNull);
      await BarcodeCache.clear();
    });
  });

  group('Badge 角标', () {
    test('badgeLabel：local: 前缀去前缀，none 与空返回 null', () {
      expect(BarcodeSources.badgeLabel(BarcodeSources.localProducts),
          'products');
      expect(BarcodeSources.badgeLabel(BarcodeSources.localUpcitemdb),
          'upcitemdb');
      expect(BarcodeSources.badgeLabel(BarcodeSources.none), isNull);
      expect(BarcodeSources.badgeLabel(''), isNull);
    });

    test('badgeText（§4.5）：本机·源名，国际源中文俗称，未知/null 返回 null', () {
      expect(BarcodeSources.badgeText(BarcodeSources.localApizero), '本机·apizero');
      expect(BarcodeSources.badgeText(BarcodeSources.localOff), '本机·OFF');
      expect(BarcodeSources.badgeText(BarcodeSources.localBeauty), '本机·美妆');
      expect(BarcodeSources.badgeText(BarcodeSources.localProducts), '本机·日用品');
      expect(BarcodeSources.badgeText(BarcodeSources.localPetfood), '本机·宠物');
      expect(BarcodeSources.badgeText(BarcodeSources.localUpcitemdb), '本机·UPCitemdb');
      expect(BarcodeSources.badgeText(BarcodeSources.none), isNull);
      expect(BarcodeSources.badgeText(''), isNull);
    });
  });

  group('缓存', () {
    BarcodeResult mkResult(String source, {bool found = true}) =>
        BarcodeResult(barcode: '123', found: found, source: source);

    test('源组合隔离：换主源/备源/国际源总开关/国际源/UPC 开关均不读旧缓存', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await BarcodeCache.write(
        result: mkResult(BarcodeSources.localApizero),
        provider: 'apizero',
        backupProvider: 'apizero-pro',
        intlMasterEnabled: true,
        intlEnabled: true,
        upcEnabled: false,
        barcode: '123',
      );
      expect(await BarcodeCache.read(
          provider: 'apizero',
          backupProvider: 'apizero-pro',
          intlMasterEnabled: true,
          intlEnabled: true,
          upcEnabled: false,
          barcode: '123'),
          isNotNull);
      // 换主源
      expect(await BarcodeCache.read(
          provider: 'apibyte',
          backupProvider: 'apizero-pro',
          intlMasterEnabled: true,
          intlEnabled: true,
          upcEnabled: false,
          barcode: '123'),
          isNull);
      // 换备源
      expect(await BarcodeCache.read(
          provider: 'apizero',
          backupProvider: 'rollapi',
          intlMasterEnabled: true,
          intlEnabled: true,
          upcEnabled: false,
          barcode: '123'),
          isNull);
      // 国际源总开关（v1.11.4 F1：父级也进 key）
      expect(await BarcodeCache.read(
          provider: 'apizero',
          backupProvider: 'apizero-pro',
          intlMasterEnabled: false,
          intlEnabled: true,
          upcEnabled: false,
          barcode: '123'),
          isNull);
      // 国际源开关
      expect(await BarcodeCache.read(
          provider: 'apizero',
          backupProvider: 'apizero-pro',
          intlMasterEnabled: true,
          intlEnabled: false,
          upcEnabled: false,
          barcode: '123'),
          isNull);
      // UPC 开关
      expect(await BarcodeCache.read(
          provider: 'apizero',
          backupProvider: 'apizero-pro',
          intlMasterEnabled: true,
          intlEnabled: true,
          upcEnabled: true,
          barcode: '123'),
          isNull);
    });

    test('TTL：未命中缓存到期（7 天）后被删并返回 null', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await BarcodeCache.write(
        result: mkResult(BarcodeSources.none, found: false),
        provider: 'apizero',
        backupProvider: 'apizero-pro',
        intlMasterEnabled: true,
        intlEnabled: true,
        upcEnabled: false,
        barcode: '777',
      );
      final key = BarcodeCache.buildKey(
        provider: 'apizero',
        backupProvider: 'apizero-pro',
        intlMasterEnabled: true,
        intlEnabled: true,
        upcEnabled: false,
        barcode: '777',
      );
      final prefs = await NamespacedPrefs.getInstance();
      final map = jsonDecode(
          prefs.getString('barcode_cache_v1')!) as Map<String, dynamic>;
      final entry = Map<String, dynamic>.from(map[key] as Map);
      entry['queriedAt'] = DateTime.now()
          .toUtc()
          .subtract(const Duration(days: 8))
          .toIso8601String();
      map[key] = entry;
      await prefs.setString('barcode_cache_v1', jsonEncode(map));

      expect(
          await BarcodeCache.read(
            provider: 'apizero',
            backupProvider: 'apizero-pro',
            intlMasterEnabled: true,
            intlEnabled: true,
            upcEnabled: false,
            barcode: '777',
          ),
          isNull);
      final after = jsonDecode(prefs.getString('barcode_cache_v1')!)
          as Map<String, dynamic>;
      expect(after.containsKey(key), isFalse);
      await BarcodeCache.clear();
    });

    test('LRU：写第 502 条时淘汰最旧 2 条', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final base = DateTime.utc(2026, 1, 1);
      final seed = <String, dynamic>{};
      for (var i = 0; i < 501; i++) {
        seed['apizero|apizero-pro|m|on|off|$i'] = <String, dynamic>{
          'barcode': '$i',
          'found': true,
          'source': BarcodeSources.localApizero,
          'queriedAt':
              base.add(Duration(milliseconds: i * 60000)).toIso8601String(),
        };
      }
      await (await NamespacedPrefs.getInstance())
          .setString('barcode_cache_v1', jsonEncode(seed));

      await BarcodeCache.write(
        result: BarcodeResult(
            barcode: 'new', found: true, source: BarcodeSources.localApizero),
        provider: 'apizero',
        backupProvider: 'apizero-pro',
        intlMasterEnabled: true,
        intlEnabled: true,
        upcEnabled: false,
        barcode: 'new',
      );
      final prefs = await NamespacedPrefs.getInstance();
      final map = jsonDecode(
          prefs.getString('barcode_cache_v1')!) as Map<String, dynamic>;
      expect(map.length, 500);
      expect(map.containsKey('apizero|apizero-pro|m|on|off|0'), isFalse);
      expect(map.containsKey('apizero|apizero-pro|m|on|off|1'), isFalse);
      expect(map.containsKey('apizero|apizero-pro|m|on|off|new'), isTrue);
      await BarcodeCache.clear();
    });

    test('queriedAt 以 UTC ISO8601 写入', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final before = DateTime.now().toUtc();
      await BarcodeCache.write(
        result: mkResult(BarcodeSources.localBeauty),
        provider: 'apizero',
        backupProvider: 'apizero-pro',
        intlMasterEnabled: true,
        intlEnabled: true,
        upcEnabled: false,
        barcode: '456',
      );
      final prefs = await NamespacedPrefs.getInstance();
      final map = jsonDecode(
          prefs.getString('barcode_cache_v1')!) as Map<String, dynamic>;
      final q = map.values.first as Map;
      final dt = DateTime.parse(q['queriedAt'].toString());
      expect(dt.isUtc, isTrue);
      expect(dt.isBefore(before), isFalse);
      await BarcodeCache.clear();
    });

    test('cacheKey 格式：provider|backup|intlMaster|intl|upc|barcode', () {
      expect(
          BarcodeCache.buildKey(
            provider: 'apizero',
            backupProvider: 'apizero-pro',
            intlMasterEnabled: true,
            intlEnabled: true,
            upcEnabled: true,
            barcode: '123',
          ),
          'apizero|apizero-pro|m|on|upc|123');
      expect(
          BarcodeCache.buildKey(
            provider: 'apibyte',
            backupProvider: 'none',
            intlMasterEnabled: false,
            intlEnabled: false,
            upcEnabled: false,
            barcode: '456',
          ),
          'apibyte|none|nm|off|off|456');
    });
  });

  group('设置备份往返', () {
    const backupJson = '''
    {
      "version": 1,
      "serverUrl": "http://192.168.1.10:8000",
      "barcode": {
        "provider": "apibyte",
        "backupProvider": "rollapi",
        "intlFallbackEnabled": false,
        "upcitemdbEnabled": true,
        "intlMasterEnabled": false,
        "bookSvcUrl": "http://imported:8001",
        "bookSourceConfig": "local"
      }
    }
    ''';

    test('导出包含 backupProvider / intlFallbackEnabled / upcitemdbEnabled / intlMasterEnabled',
        () async {
      SharedPreferences.setMockInitialValues({
        'barcode_api_provider': 'apibyte',
        'barcode_backup_provider': 'rollapi',
        'barcode_intl_fallback_enabled': false,
        'barcode_upcitemdb_enabled': true,
        'barcode_intl_master_enabled': false,
      });
      final json = await SettingsBackupService().exportSettings();
      final data = jsonDecode(json) as Map<String, dynamic>;
      final barcode = data['barcode'] as Map<String, dynamic>;
      expect(barcode['provider'], 'apibyte');
      expect(barcode['backupProvider'], 'rollapi');
      expect(barcode['intlFallbackEnabled'], false);
      expect(barcode['upcitemdbEnabled'], true);
      expect(barcode['intlMasterEnabled'], false);
    });

    test('导入写入 4 字段，bookSvcUrl / bookSourceConfig 随备份覆盖', () async {
      SharedPreferences.setMockInitialValues({
        'book_svc_url': 'http://old:8001',
        'book_source_config': '{"legacy":1}',
      });
      final r =
          await SettingsBackupService().importSettings(backupJson);
      expect(r.$1, isTrue);
      final prefs = await NamespacedPrefs.getInstance();
      expect(prefs.getString('barcode_backup_provider'), 'rollapi');
      expect(prefs.getBool('barcode_intl_fallback_enabled'), false);
      expect(prefs.getBool('barcode_upcitemdb_enabled'), true);
      expect(prefs.getBool('barcode_intl_master_enabled'), false);
      // 备份携带的字段覆盖本地（与既有 bookSvcUrl 语义一致）
      expect(prefs.getString('book_svc_url'), 'http://imported:8001');
      expect(prefs.getString('book_source_config'), 'local');
    });

    test('旧备份缺 4 字段时导入不改变现有设置（保持默认，缺 master 不强制写）',
        () async {
      SharedPreferences.setMockInitialValues({
        'barcode_backup_provider': 'apizero-pro',
        'barcode_intl_fallback_enabled': true,
        'barcode_upcitemdb_enabled': true,
        'barcode_intl_master_enabled': false,
        'book_svc_url': 'http://keep:8001',
      });
      final oldBackup = '''
      {
        "version": 1,
        "barcode": {
          "provider": "apibyte",
          "apiKeyApizero": "",
          "bookSvcUrl": "http://new:8002",
          "bookSourceConfig": ""
        }
      }
      ''';
      await SettingsBackupService().importSettings(oldBackup);
      final prefs = await NamespacedPrefs.getInstance();
      // 未携带的 4 字段保持原值，不被默认值覆盖（含 F1 总开关）
      expect(prefs.getString('barcode_backup_provider'), 'apizero-pro');
      expect(prefs.getBool('barcode_intl_fallback_enabled'), true);
      expect(prefs.getBool('barcode_upcitemdb_enabled'), true);
      expect(prefs.getBool('barcode_intl_master_enabled'), false);
      // 携带的字段正常生效
      expect(prefs.getString('barcode_api_provider'), 'apibyte');
      expect(prefs.getString('book_svc_url'), 'http://new:8002');
    });
  });
}