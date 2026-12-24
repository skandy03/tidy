import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/models/models.dart';
import 'package:tidy/pages/add/item_template_store.dart';

/// P2-12：物品模板存储（ItemTemplateStore）测试。
///
/// 覆盖：字段提取（toTemplateMap 只保留预设字段，排除 id/空间/数量/图片/条码/
/// 归属/时间戳等非预设项）、按 name 去重覆盖并插最前、删除、备份导出/导入
/// （替换式）与损坏/版本不匹配时返回空列表。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Item item({
    String id = 'i1',
    String houseId = 'h1',
    String spaceId = 's1',
    String name = '可乐',
    int quantity = 12,
    String? brand = '可口可乐',
    String? category = '饮料',
    String? categoryId = 'cat1',
    String? subcategoryId = 'sub1',
    String? unit = '瓶',
    double? price = 3.5,
    int? shelfLife = 180,
    int? warrantyMonths = 12,
    String? storageMethod = '常温',
    String? tags = '饮料,碳酸',
    String? note = '常备',
    String? customAttributes = '{"_low_stock_threshold":"2"}',
  }) {
    final now = DateTime(2026, 1, 1);
    return Item(
      id: id,
      houseId: houseId,
      spaceId: spaceId,
      name: name,
      quantity: quantity,
      unit: unit ?? '个',
      brand: brand,
      category: category,
      categoryId: categoryId,
      subcategoryId: subcategoryId,
      price: price,
      shelfLife: shelfLife,
      warrantyMonths: warrantyMonths,
      storageMethod: storageMethod,
      tags: tags,
      note: note,
      customAttributes: customAttributes,
      imagePath: 'images/abc.jpg',
      barcode: '6901234567892',
      creatorId: 'u1',
      modifierId: 'u1',
      createdAt: now,
      updatedAt: now,
    );
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('toTemplateMap 只保留预设字段，排除 id/空间/数量/图片/条码/归属/时间戳', () {
    final store = ItemTemplateStore();
    final t = store.toTemplateMap(item());
    expect(t.keys.toSet(), {
      'name',
      'brand',
      'category',
      'category_id',
      'subcategory_id',
      'unit',
      'price',
      'shelf_life',
      'warranty_months',
      'storage_method',
      'tracking_mode',
      'tags',
      'note',
      'custom_attributes',
    });
    expect(t['name'], '可乐');
    expect(t['price'], 3.5);
    expect(t['tracking_mode'], 'qty');
    expect(t['custom_attributes'], '{"_low_stock_threshold":"2"}');
    // 排除项
    for (final k in [
      'id',
      'house_id',
      'space_id',
      'original_space_id',
      'original_house_id',
      'quantity',
      'image_file',
      'barcode',
      'creator_id',
      'modifier_id',
      'created_at',
      'updated_at',
      'short_code',
      'min_stock',
      'color',
    ]) {
      expect(t.containsKey(k), isFalse, reason: '应排除字段 $k');
    }
  });

  test('saveTemplate 按 name 去重覆盖并插入最前；listTemplates 读回', () async {
    final store = ItemTemplateStore();
    await store.saveTemplate({'name': 'A', 'price': 1});
    await store.saveTemplate({'name': 'B', 'price': 2});
    await store.saveTemplate({'name': 'A', 'price': 99}); // 覆盖 A
    final list = await store.listTemplates();
    expect(list, hasLength(2));
    expect(list[0]['name'], 'A'); // 最新保存在前
    expect(list[0]['price'], 99);
    expect(list[1]['name'], 'B');
  });

  test('deleteTemplate 删除指定名称', () async {
    final store = ItemTemplateStore();
    await store.saveTemplate({'name': 'A', 'price': 1});
    await store.saveTemplate({'name': 'B', 'price': 2});
    await store.deleteTemplate('A');
    final list = await store.listTemplates();
    expect(list.map((e) => e['name']).toList(), ['B']);
  });

  test('listTemplates：空存储返回空列表', () async {
    expect(await ItemTemplateStore().listTemplates(), isEmpty);
  });

  test('listTemplates：损坏 JSON 返回空列表', () async {
    SharedPreferences.setMockInitialValues({'item_templates_v1': 'not-json'});
    expect(await ItemTemplateStore().listTemplates(), isEmpty);
  });

  test('listTemplates：版本不匹配返回空列表', () async {
    SharedPreferences.setMockInitialValues({
      'item_templates_v1': '{"version":999,"templates":[{"name":"X"}]}',
    });
    expect(await ItemTemplateStore().listTemplates(), isEmpty);
  });

  test('exportBackup / importBackup 全量替换', () async {
    final store = ItemTemplateStore();
    await store.saveTemplate({'name': 'A', 'price': 1});
    final backup = await store.exportBackup();
    expect(backup, hasLength(1));
    expect(backup.first['name'], 'A');
    // 导入替换式
    await store.importBackup([
      {'name': 'C', 'price': 3},
      {'name': 'D', 'price': 4},
    ]);
    final list = await store.listTemplates();
    expect(list.map((e) => e['name']).toList(), ['C', 'D']);
  });

  // v1.13.3：renameTemplate（重命名保序且其余字段不变）
  test('renameTemplate 保序且其余字段不变', () async {
    final store = ItemTemplateStore();
    await store.saveTemplate({'name': 'A', 'price': 1, 'unit': '瓶'});
    await store.saveTemplate({'name': 'B', 'price': 2, 'unit': '盒'});
    // saveTemplate 是「最新在前」（list.insert(0, …)），故初始顺序为 [B, A]。
    final ok = await store.renameTemplate('B', 'B2');
    expect(ok, isTrue);
    final list = await store.listTemplates();
    expect(list.map((e) => e['name']).toList(), ['B2', 'A']); // 保序：仅改名项被改名
    expect(list[0]['price'], 2); // 其余字段不变
    expect(list[0]['unit'], '盒');
  });

  test('renameTemplate 与已有模板重名拒绝且原列表不变', () async {
    final store = ItemTemplateStore();
    await store.saveTemplate({'name': 'A', 'price': 1});
    await store.saveTemplate({'name': 'B', 'price': 2});
    final ok = await store.renameTemplate('B', 'A');
    expect(ok, isFalse);
    final list = await store.listTemplates();
    expect(list.map((e) => e['name']).toList(), ['B', 'A']); // 拒绝后原列表（最新在前）不变
  });

  test('renameTemplate 空白名拒绝', () async {
    final store = ItemTemplateStore();
    await store.saveTemplate({'name': 'A', 'price': 1});
    expect(await store.renameTemplate('A', '   '), isFalse);
    expect(await store.renameTemplate('A', ''), isFalse);
  });

  test('renameTemplate 原模板不存在拒绝', () async {
    final store = ItemTemplateStore();
    await store.saveTemplate({'name': 'A', 'price': 1});
    expect(await store.renameTemplate('NOPE', 'X'), isFalse);
  });
}
