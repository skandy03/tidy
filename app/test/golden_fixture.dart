// v1.15.0 R12①/G19：Golden 真实页夹具。
//
// 本地假后端（真实 HTTP）提供一套固定数据，用真实 Provider 装配后直接渲染
// 真实页面 Widget（HomeTab / SpaceTab / AddTab / StatsTab / ProfileTab），
// 不再用 `_screen()` 手写合成 mock。
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/providers/ai_provider.dart';
import 'package:tidy/providers/attribute_provider.dart';
import 'package:tidy/providers/category_provider.dart';
import 'package:tidy/providers/family_ai_provider.dart';
import 'package:tidy/providers/family_barcode_provider.dart';
import 'package:tidy/providers/house_provider.dart';
import 'package:tidy/providers/inventory_provider.dart';
import 'package:tidy/providers/item_provider.dart';
import 'package:tidy/providers/loan_provider.dart';
import 'package:tidy/providers/notification_provider.dart';
import 'package:tidy/providers/server_settings_provider.dart';
import 'package:tidy/providers/settings_provider.dart';
import 'package:tidy/providers/space_provider.dart';
import 'package:tidy/providers/tag_provider.dart';
import 'package:tidy/services/prefs_store.dart';

const String kGoldenHouseId = 'h1';

const String _created = '2026-01-01T00:00:00Z';
const String _updated = '2026-01-02T00:00:00Z';

Map<String, dynamic> _space(String id, String name, String type,
        {String? parentId, bool isBox = false, String? boxNo}) =>
    <String, dynamic>{
      'id': id,
      'house_id': kGoldenHouseId,
      'name': name,
      'icon': null,
      'image_path': null,
      'parent_id': parentId,
      'type': type,
      'position': null,
      'default_category_id': null,
      'short_code': null,
      'is_box': isBox,
      'box_no': boxNo,
      'created_at': _created,
      'updated_at': _updated,
    };

Map<String, dynamic> _item(
  String id,
  String name,
  String spaceId, {
  int quantity = 1,
  String unit = '件',
  double? price,
  String? expireDate,
  String? category,
  String? categoryId,
  int? minStock,
  String? note,
  int? warrantyMonths,
}) =>
    <String, dynamic>{
      'id': id,
      'house_id': kGoldenHouseId,
      'space_id': spaceId,
      'name': name,
      'quantity': quantity,
      'unit': unit,
      'price': price,
      'production_date': null,
      'shelf_life': null,
      'expire_date': expireDate,
      'category': category,
      'category_id': categoryId,
      'subcategory_id': null,
      'tags': null,
      'image_path': null,
      'note': note,
      'custom_attributes': null,
      'barcode': null,
      'brand': null,
      'color': null,
      'min_stock': minStock,
      'storage_method': null,
      'opened_date': null,
      'purchase_date': null,
      'warranty_months': warrantyMonths,
      'tracking_mode': 'qty',
      'short_code': null,
      'creator_id': 'u1',
      'modifier_id': 'u1',
      'created_at': _created,
      'updated_at': _updated,
    };

/// 今日待办场景数据。
///
/// - default：临期 1 件 + 低库存 1 件 + 借出 1 单 + 长名称 + 未分类（四格非零）；
/// - [calm]：无临期 / 无低库存 / 无借出（全 0 折叠为单行）；
/// - [empty]：空列表（空态）。
List<Map<String, dynamic>> goldenItems({bool empty = false, bool calm = false}) {
  if (empty) return <Map<String, dynamic>>[];
  if (calm) {
    return <Map<String, dynamic>>[
      _item('i1', '咖啡豆 · 意式拼配', 's2',
          quantity: 2, price: 89, category: '食品', categoryId: 'c1'),
      _item('i2', '无线降噪耳机', 's1',
          quantity: 1, price: 1299, category: '数码', categoryId: 'c3', warrantyMonths: 24),
      _item('i3', '不锈钢保温杯', 's1',
          quantity: 2, price: 159, category: '日用品', categoryId: 'c2'),
    ];
  }
  // V1-7：固定夹具时间，Golden 的临期状态不得随运行日期变化。
  final now = DateTime.utc(2027, 1, 2);
  final soon = now.add(const Duration(days: 6)).toIso8601String();
  return <Map<String, dynamic>>[
    _item('i1', '咖啡豆 · 意式拼配', 's2',
        quantity: 2, price: 89, expireDate: soon, category: '食品', categoryId: 'c1'),
    _item('i2', '无线降噪耳机', 's1',
        quantity: 1, price: 1299, category: '数码', categoryId: 'c3', warrantyMonths: 24),
    _item('i3', '不锈钢保温杯', 's1',
        quantity: 2, price: 159, category: '日用品', categoryId: 'c2'),
    _item('i4', '手冲滤纸', 's2',
        quantity: 1, price: 28, category: '日用品', categoryId: 'c2', minStock: 2),
    _item('i5', '这是一个非常非常长的物品名称用来验证省略号与换行边界是否正常',
        's3',
        quantity: 1, price: 12.5, category: '食品', categoryId: 'c1'),
    _item('i6', '未分类的杂物', 's4', quantity: 3, unit: '个', price: 0),
  ];
}

Future<HttpServer> startGoldenBackend({bool empty = false, bool calm = false}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final path = req.uri.path;
    req.response.headers.contentType = ContentType.json;
    Object? body;
    if (path == '/api/houses') {
      body = <Map<String, dynamic>>[
        {
          'id': kGoldenHouseId,
          'name': '我家',
          'is_default': true,
          'my_role': 'owner',
          'member_count': 4,
          'member_avatars': <String>['张', '李', '王', '赵'],
          'member_avatar_files': <String>[],
          'created_at': _created,
          'updated_at': _updated,
        }
      ];
    } else if (path == '/api/houses/$kGoldenHouseId/members') {
      body = <Map<String, dynamic>>[
        {
          'user_id': 'u1',
          'username': 'alice',
          'role': 'owner',
          'display_name': 'Alice',
        }
      ];
    } else if (path == '/api/spaces') {
      body = <Map<String, dynamic>>[
        _space('s1', '客厅', 'room'),
        _space('s2', '厨房', 'room'),
        _space('s3', '主卧', 'room'),
        _space('s4', '书房', 'room'),
        _space('s5', '搬家箱 BX-0001', 'box', isBox: true, boxNo: 'BX-0001'),
      ];
    } else if (path == '/api/items') {
      body = goldenItems(empty: empty, calm: calm);
    } else if (path == '/api/categories') {
      body = <Map<String, dynamic>>[
        {'id': 'c1', 'name': '食品', 'sort_order': 0, 'created_at': _created},
        {'id': 'c2', 'name': '日用品', 'sort_order': 1, 'created_at': _created},
        {'id': 'c3', 'name': '数码', 'sort_order': 2, 'created_at': _created},
        {'id': 'c4', 'name': '书籍', 'sort_order': 3, 'created_at': _created},
      ];
    } else if (path == '/api/tags') {
      body = <Map<String, dynamic>>[
        {'id': 't1', 'name': '常用', 'created_at': _created},
        {'id': 't2', 'name': '待处理', 'created_at': _created},
      ];
    } else if (path == '/api/attributes') {
      body = <Map<String, dynamic>>[];
    } else if (path == '/api/houses/$kGoldenHouseId/loans') {
      // calm（全 0 折叠）/ empty（空态）场景不能有活跃借单，否则「借出未还」恒为 1。
      body = (calm || empty)
          ? <Map<String, dynamic>>[]
          : <Map<String, dynamic>>[
        {
          'id': 'l1',
          'house_id': kGoldenHouseId,
          'item_id': 'i2',
          'item_name': '无线降噪耳机',
          'borrower_name': '小李',
          'quantity': 1,
          'status': 'active',
          'borrowed_at': _created,
          'due_at': null,
          'returned_at': null,
          'created_by': 'u1',
          'created_at': _created,
          'updated_at': _updated,
        }
      ];
    } else if (path == '/api/houses/$kGoldenHouseId/inventory/sessions') {
      body = <Map<String, dynamic>>[];
    } else if (path == '/api/houses/$kGoldenHouseId/inventory/assignments/mine') {
      body = <Map<String, dynamic>>[];
    } else if (path == '/api/houses/$kGoldenHouseId/invites') {
      body = <Map<String, dynamic>>[];
    } else if (path == '/api/notifications') {
      body = <Map<String, dynamic>>[];
    } else if (path == '/api/items/attributes') {
      body = <String, dynamic>{};
    } else if (path == '/api/health') {
      body = <String, dynamic>{
        'status': 'ok',
        'version': '1.15.0',
        'schema_version': 12,
        'min_client_version': '1.15.0',
      };
    } else {
      body = <dynamic>[];
    }
    req.response.write(jsonEncode(body));
    await req.response.close();
  });
  return server;
}

/// 全套真实 Provider（按 main.dart 的装配顺序创建并加载）。
class GoldenFixture {
  final HttpServer http;
  final ServerSettingsProvider server;
  final HouseProvider house;
  final SpaceProvider space;
  final ItemProvider items;
  final CategoryProvider categories;
  final TagProvider tags;
  final AttributeProvider attributes;
  final SettingsProvider settings;
  final LoanProvider loans;
  final InventoryProvider inventory;
  final AiProviderProvider aiProviders;
  final FamilyAiProvider familyAi;
  final FamilyBarcodeProvider familyBarcode;
  final NotificationProvider notifications;

  GoldenFixture({
    required this.http,
    required this.server,
    required this.house,
    required this.space,
    required this.items,
    required this.categories,
    required this.tags,
    required this.attributes,
    required this.settings,
    required this.loans,
    required this.inventory,
    required this.aiProviders,
    required this.familyAi,
    required this.familyBarcode,
    required this.notifications,
  });
}

Future<GoldenFixture> buildGoldenFixture({
  bool empty = false,
  bool calm = false,
  bool loansEnabled = true,
  String displayMode = 'default',
}) async {
  final server = await startGoldenBackend(empty: empty, calm: calm);
  // 旧裸键写法：NamespacedPrefs 读时透明回落并迁移，`enable_loans` /
  // `home_display_mode` 属设备级键，落 `dev:` 前缀。
  SharedPreferences.setMockInitialValues(<String, Object>{
    'serverUrl': 'http://127.0.0.1:${server.port}',
    'token': 'tk',
    'username': 'alice',
    'enable_loans': loansEnabled,
    'home_display_mode': displayMode,
  });
  final api = ApiClient.instance;
  await api.loadFromPrefs();
  final settings = ServerSettingsProvider(api, PrefsStore());
  await settings.init();
  final house = HouseProvider(api);
  await house.init();
  final space = SpaceProvider(api);
  await space.loadSpaces(kGoldenHouseId);
  final items = ItemProvider(api);
  await items.loadItems(kGoldenHouseId);
  final categories = CategoryProvider(api);
  await categories.loadCategories();
  final tags = TagProvider(api);
  await tags.loadTags();
  final attributes = AttributeProvider(api);
  await attributes.loadAttributes();
  final appSettings = SettingsProvider();
  await appSettings.init();
  final loans = LoanProvider(api);
  await loans.loadForHouse(kGoldenHouseId);
  final inventory = InventoryProvider(api);
  await inventory.loadForHouse(kGoldenHouseId);
  final aiProviders = AiProviderProvider(PrefsStore());
  await aiProviders.init();
  final familyAi = FamilyAiProvider(api);
  await familyAi.load(kGoldenHouseId);
  final familyBarcode = FamilyBarcodeProvider(api);
  await familyBarcode.load(kGoldenHouseId);
  final notifications = NotificationProvider(api);
  await notifications.loadNotifications();
  return GoldenFixture(
    http: server,
    server: settings,
    house: house,
    space: space,
    items: items,
    categories: categories,
    tags: tags,
    attributes: attributes,
    settings: appSettings,
    loans: loans,
    inventory: inventory,
    aiProviders: aiProviders,
    familyAi: familyAi,
    familyBarcode: familyBarcode,
    notifications: notifications,
  );
}
