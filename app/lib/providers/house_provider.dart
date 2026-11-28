import 'package:flutter/foundation.dart';
import '../api/api_client.dart';
import '../api/houses_api.dart';
import '../api/meta_api.dart';
import '../models/models.dart';

class HouseProvider extends ChangeNotifier {
  final ApiClient _api;
  late final HousesApi _housesApi;
  late final MetaApi _metaApi;
  House? _currentHouse;
  List<House> _houses = [];
  bool _isInitialized = false;
  bool _isLoading = true;

  HouseProvider(this._api) {
    _housesApi = HousesApi(_api);
    _metaApi = MetaApi(_api);
  }

  bool get isLoading => _isLoading;

  Future<void> init() async {
    _isLoading = true;
    notifyListeners();
    await _loadHouses();
    _isLoading = false;
    notifyListeners();
  }

  House? get currentHouse => _currentHouse;
  List<House> get houses => _houses;
  bool get isInitialized => _isInitialized;

  Future<void> _loadHouses() async {
    _houses = await _housesApi.list();
    if (_houses.isEmpty) {
      await _createDefaultHouse();
    } else {
      if (_currentHouse == null && _houses.isNotEmpty) {
        _currentHouse = _houses.firstWhere(
          (h) => h.isDefault,
          orElse: () => _houses.first,
        );
      }
      // 补全缺失的默认属性和分类关联
      if (_currentHouse != null) {
        await _createDefaultCategories(_currentHouse!.id);
      }
      _isInitialized = true;
      notifyListeners();
    }
  }

  Future<void> _createDefaultHouse() async {
    // 服务端建 house 自动生成 pending/trash/recycle 三个特殊空间
    final house = await _housesApi.create(name: '我的家', isDefault: true);

    await _createDefaultCategories(house.id);

    _houses = await _housesApi.list();
    _currentHouse = _houses.firstWhere(
      (h) => h.isDefault,
      orElse: () => _houses.first,
    );
    _isInitialized = true;
    notifyListeners();
  }

  static const List<Map<String, String?>> _foodAttributes = [
    {'name': '品牌', 'type': 'text', 'hint': '产品品牌名称', 'options': null, 'required': 'false'},
    {'name': '厂商', 'type': 'text', 'hint': '生产厂商或供应商名称', 'options': null, 'required': 'false'},
    {'name': '规格', 'type': 'text', 'hint': '产品规格型号，如500ml、10片装等', 'options': null, 'required': 'false'},
    {'name': '颜色', 'type': 'text', 'hint': '产品颜色', 'options': null, 'required': 'false'},
    {'name': '储存方式', 'type': 'multi_select', 'hint': '选择适宜的储存条件', 'options': '常温;冷藏;冷冻;阴凉;通风;干燥;遮光;密封', 'required': 'false'},
    {'name': '生产日期', 'type': 'date', 'hint': '产品生产的日期', 'options': null, 'required': 'false'},
    {'name': '保质期', 'type': 'duration', 'hint': '产品保质期', 'options': '天;月;年', 'required': 'false'},
    {'name': '过期日期', 'type': 'date', 'hint': '产品过期的日期，可通过生产日期和保质期自动计算', 'options': null, 'required': 'false'},
    {'name': '开封日期', 'type': 'date', 'hint': '产品开封的日期', 'options': null, 'required': 'false'},
    {'name': '过期提醒', 'type': 'number', 'hint': '过期提前提醒天数', 'options': null, 'required': 'false'},
    {'name': '条形码', 'type': 'text', 'hint': '产品条形码或二维码', 'options': null, 'required': 'false'},
  ];

  static const Map<String, List<Map<String, String?>>> _categoryAttributeConfigs = {
    '食品': _foodAttributes,
    '药品': _foodAttributes,
    '美妆': _foodAttributes,
    '日用品': [
      {'name': '品牌', 'type': 'text', 'hint': '产品品牌名称', 'options': null, 'required': 'false'},
      {'name': '厂商', 'type': 'text', 'hint': '生产厂商或供应商名称', 'options': null, 'required': 'false'},
      {'name': '规格', 'type': 'text', 'hint': '产品规格型号，如10卷装、500ml等', 'options': null, 'required': 'false'},
      {'name': '颜色', 'type': 'text', 'hint': '产品颜色', 'options': null, 'required': 'false'},
      {'name': '条形码', 'type': 'text', 'hint': '产品条形码或二维码', 'options': null, 'required': 'false'},
    ],
    '数码': [
      {'name': '品牌', 'type': 'text', 'hint': '产品品牌名称', 'options': null, 'required': 'false'},
      {'name': '厂商', 'type': 'text', 'hint': '生产厂商或供应商名称', 'options': null, 'required': 'false'},
      {'name': '规格', 'type': 'text', 'hint': '产品规格型号，如64GB、iPhone 15等', 'options': null, 'required': 'false'},
      {'name': '颜色', 'type': 'text', 'hint': '产品颜色', 'options': null, 'required': 'false'},
      {'name': '条形码', 'type': 'text', 'hint': '产品条形码或二维码', 'options': null, 'required': 'false'},
    ],
    '书籍': [
      {'name': '作者', 'type': 'text', 'hint': '书籍作者', 'options': null, 'required': 'false'},
      {'name': '出版社', 'type': 'text', 'hint': '出版社名称', 'options': null, 'required': 'false'},
      {'name': '条形码', 'type': 'text', 'hint': 'ISBN 条码', 'options': null, 'required': 'false'},
    ],
    '其他': [
      {'name': '品牌', 'type': 'text', 'hint': '产品品牌名称', 'options': null, 'required': 'false'},
      {'name': '厂商', 'type': 'text', 'hint': '生产厂商或供应商名称', 'options': null, 'required': 'false'},
      {'name': '规格', 'type': 'text', 'hint': '产品规格型号', 'options': null, 'required': 'false'},
      {'name': '颜色', 'type': 'text', 'hint': '产品颜色', 'options': null, 'required': 'false'},
      {'name': '条形码', 'type': 'text', 'hint': '产品条形码或二维码', 'options': null, 'required': 'false'},
    ],
  };

  Future<void> _createDefaultCategories(String houseId) async {
    final categoryNames = ['食品', '药品', '日用品', '数码', '美妆', '书籍', '其他'];

    // 全局共享分类/属性，先查服务端已有记录
    final existingCats = await _metaApi.listCategories();
    final catNameToId = {for (var c in existingCats) c.name: c.id};
    final existingAttrs = await _metaApi.listAttributes();
    final attrNameToId = {for (var a in existingAttrs) a.name: a.id};

    for (int i = 0; i < categoryNames.length; i++) {
      final categoryName = categoryNames[i];

      // 复用已有分类，避免 UNIQUE 冲突
      String categoryId;
      if (catNameToId.containsKey(categoryName)) {
        categoryId = catNameToId[categoryName]!;
      } else {
        final created =
            await _metaApi.createCategory(name: categoryName, sortOrder: i);
        categoryId = created.id;
        catNameToId[categoryName] = categoryId;
      }

      final attrConfigs = _categoryAttributeConfigs[categoryName];
      if (attrConfigs != null) {
        for (int j = 0; j < attrConfigs.length; j++) {
          final config = attrConfigs[j];
          final attrName = config['name']!;

          // 复用已有属性，避免 UNIQUE 冲突
          String attrId;
          if (attrNameToId.containsKey(attrName)) {
            attrId = attrNameToId[attrName]!;
          } else {
            final created = await _metaApi.createAttribute(
              name: attrName,
              type: config['type']!,
              hint: config['hint'],
              options: config['options'],
              required: config['required'] == 'true',
              sortOrder: attrNameToId.length,
            );
            attrId = created.id;
            attrNameToId[attrName] = attrId;
          }

          // 避免重复关联：查绑定后整体替换
          final bound = await _metaApi.listBoundAttributes(categoryId);
          if (!bound.any((b) => b.id == attrId)) {
            final ids = bound.map((b) => b.id).toList()..add(attrId);
            await _metaApi.bindAttributes(categoryId, ids);
          }
        }
      }
    }
  }

  Future<void> switchHouse(House house) async {
    _currentHouse = house;
    notifyListeners();
  }

  Future<void> updateHouse(String houseId, String newName) async {
    await _housesApi.update(houseId, name: newName);
    if (_currentHouse?.id == houseId) {
      _houses = await _housesApi.list();
      _currentHouse = _houses.firstWhere(
        (h) => h.id == houseId,
        orElse: () => _houses.first,
      );
    }
    await _loadHouses();
  }

  Future<void> createHouse(String name) async {
    // 服务端自动生成特殊空间
    await _housesApi.create(name: name);
    // 分类、属性、标签是全局共享的，新家庭不再创建默认分类
    await _loadHouses();
  }

  Future<void> deleteHouse(String houseId) async {
    // 服务端级联删除 spaces/items 并清理图片
    await _housesApi.delete(houseId);
    await _loadHouses();
  }
}
