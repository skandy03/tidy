import 'package:flutter/foundation.dart';
import '../api/api_client.dart';
import '../api/items_api.dart';
import '../api/meta_api.dart';
import '../models/models.dart' as models;

class CategoryProvider extends ChangeNotifier {
  final ApiClient _api;
  late final MetaApi _metaApi;
  late final ItemsApi _itemsApi;
  List<models.Category> _categories = [];
  List<models.Subcategory> _subcategories = [];

  CategoryProvider(this._api) {
    _metaApi = MetaApi(_api);
    _itemsApi = ItemsApi(_api);
  }

  List<models.Category> get categories => _categories;
  List<models.Subcategory> get subcategories => _subcategories;

  Future<void> loadCategories() async {
    _categories = await _metaApi.listCategories();
    await loadAllSubcategories();
    notifyListeners();
  }

  Future<bool> isCategoryNameExists(String name, {String? excludeId}) async {
    final results = await _metaApi.listCategories();
    if (excludeId != null) {
      return results.any((c) => c.name == name && c.id != excludeId);
    }
    return results.any((c) => c.name == name);
  }

  static const List<String> defaultCategoryNames = [
    '食品', '药品', '美妆', '日用品', '数码', '其他'
  ];

  bool isDefaultCategory(String? categoryName) {
    return categoryName != null && defaultCategoryNames.contains(categoryName);
  }

  Future<void> addCategory({
    required String houseId,
    required String name,
    String? icon,
    String? categoryType,
  }) async {
    if (await isCategoryNameExists(name)) {
      return;
    }

    final maxOrder = _categories.isEmpty
        ? 0
        : _categories.map((c) => c.sortOrder).reduce((a, b) => a > b ? a : b);
    final created = await _metaApi.createCategory(
      name: name,
      icon: icon,
      sortOrder: maxOrder + 1,
    );
    await loadCategories();

    if (categoryType != null) {
      await _createDefaultAttributes(houseId, created.id, categoryType);
    }
  }

  Future<void> _createDefaultAttributes(
      String houseId, String categoryId, String categoryType) async {
    final attributeConfigs = _getDefaultAttributeConfigs(categoryType);
    for (int i = 0; i < attributeConfigs.length; i++) {
      final config = attributeConfigs[i];
      final existingAttrs = await _metaApi.listAttributes();
      final matched =
          existingAttrs.where((a) => a.name == config['name']).toList();

      String attrId;
      if (matched.isNotEmpty) {
        attrId = matched.first.id;
      } else {
        final created = await _metaApi.createAttribute(
          name: config['name']!,
          type: config['type']!,
          hint: config['hint'] as String?,
          options: config['options'] as String?,
          required: (config['required'] as bool?) ?? false,
          sortOrder: i,
        );
        attrId = created.id;
      }

      final existingLink = await _metaApi.listBoundAttributes(categoryId);
      if (!existingLink.any((a) => a.id == attrId)) {
        final ids = existingLink.map((a) => a.id).toList()..add(attrId);
        // v1.13.9 第 6 项：默认属性绑定是尽力而为的播种——服务端拒绝（如实例管理员闸）
        // 不得中断分类创建流程
        try {
          await _metaApi.bindAttributes(categoryId, ids);
        } on ApiException {
          // 跳过该绑定，继续播种其余默认属性
        }
      }
    }
  }

  List<Map<String, dynamic>> _getDefaultAttributeConfigs(String categoryType) {
    switch (categoryType) {
      case 'food':
        return [
          {'name': '品牌', 'type': 'text', 'hint': null, 'options': null, 'required': false},
          {'name': '颜色', 'type': 'text', 'hint': null, 'options': null, 'required': false},
          {'name': '储存方式', 'type': 'text', 'hint': null, 'options': null, 'required': false},
          {'name': '生产日期', 'type': 'date', 'hint': null, 'options': null, 'required': false},
          {'name': '保质期', 'type': 'shelf_life', 'hint': null, 'options': '天;月;年', 'required': false},
          {'name': '过期日期', 'type': 'date', 'hint': null, 'options': null, 'required': false},
          {'name': '开封日期', 'type': 'date', 'hint': null, 'options': null, 'required': false},
          {'name': '过期提醒', 'type': 'number', 'hint': null, 'options': null, 'required': false},
          {'name': '条形码', 'type': 'text', 'hint': null, 'options': null, 'required': false},
        ];
      case 'medicine':
        return [
          {'name': '品牌', 'type': 'text', 'hint': null, 'options': null, 'required': false},
          {'name': '颜色', 'type': 'text', 'hint': null, 'options': null, 'required': false},
          {'name': '储存方式', 'type': 'text', 'hint': null, 'options': null, 'required': false},
          {'name': '生产日期', 'type': 'date', 'hint': null, 'options': null, 'required': false},
          {'name': '保质期', 'type': 'shelf_life', 'hint': null, 'options': '天;月;年', 'required': false},
          {'name': '过期日期', 'type': 'date', 'hint': null, 'options': null, 'required': false},
          {'name': '开封日期', 'type': 'date', 'hint': null, 'options': null, 'required': false},
          {'name': '过期提醒', 'type': 'number', 'hint': null, 'options': null, 'required': false},
          {'name': '条形码', 'type': 'text', 'hint': null, 'options': null, 'required': false},
        ];
      case 'cosmetics':
        return [
          {'name': '品牌', 'type': 'text', 'hint': null, 'options': null, 'required': false},
          {'name': '颜色', 'type': 'text', 'hint': null, 'options': null, 'required': false},
          {'name': '储存方式', 'type': 'text', 'hint': null, 'options': null, 'required': false},
          {'name': '生产日期', 'type': 'date', 'hint': null, 'options': null, 'required': false},
          {'name': '保质期', 'type': 'shelf_life', 'hint': null, 'options': '天;月;年', 'required': false},
          {'name': '过期日期', 'type': 'date', 'hint': null, 'options': null, 'required': false},
          {'name': '开封日期', 'type': 'date', 'hint': null, 'options': null, 'required': false},
          {'name': '过期提醒', 'type': 'number', 'hint': null, 'options': null, 'required': false},
          {'name': '条形码', 'type': 'text', 'hint': null, 'options': null, 'required': false},
        ];
      case 'daily':
        return [
          {'name': '品牌', 'type': 'text', 'hint': null, 'options': null, 'required': false},
          {'name': '颜色', 'type': 'text', 'hint': null, 'options': null, 'required': false},
          {'name': '条形码', 'type': 'text', 'hint': null, 'options': null, 'required': false},
        ];
      case 'digital':
        return [
          {'name': '品牌', 'type': 'text', 'hint': null, 'options': null, 'required': false},
          {'name': '颜色', 'type': 'text', 'hint': null, 'options': null, 'required': false},
          {'name': '购买日期', 'type': 'date', 'hint': null, 'options': null, 'required': false},
          {'name': '保修期', 'type': 'warranty', 'hint': null, 'options': '天;月;年', 'required': false},
          {'name': '过保日期', 'type': 'date', 'hint': null, 'options': null, 'required': false},
          {'name': '使用次数', 'type': 'number', 'hint': null, 'options': null, 'required': false},
          {'name': '条形码', 'type': 'text', 'hint': null, 'options': null, 'required': false},
        ];
      case 'other':
        return [
          {'name': '品牌', 'type': 'text', 'hint': null, 'options': null, 'required': false},
          {'name': '颜色', 'type': 'text', 'hint': null, 'options': null, 'required': false},
          {'name': '条形码', 'type': 'text', 'hint': null, 'options': null, 'required': false},
        ];
      default:
        return [];
    }
  }

  Future<void> addCategoryWithType({
    required String houseId,
    required String name,
    required String categoryType,
    String? icon,
  }) async {
    final maxOrder = _categories.isEmpty
        ? 0
        : _categories.map((c) => c.sortOrder).reduce((a, b) => a > b ? a : b);
    final created = await _metaApi.createCategory(
      name: name,
      icon: icon,
      sortOrder: maxOrder + 1,
    );
    await loadCategories();
    await _createDefaultAttributes(houseId, created.id, categoryType);
  }

  Future<void> updateCategory(models.Category category, String newName,
      {String? newIcon, String? newDescription}) async {
    if (await isCategoryNameExists(newName, excludeId: category.id)) {
      return;
    }
    await _metaApi.updateCategory(
      category.id,
      name: newName,
      icon: newIcon ?? category.icon,
      description: newDescription ?? category.description,
      sortOrder: category.sortOrder,
    );
    await loadCategories();
  }

  Future<void> updateCategoryIcon(models.Category category, String? newIcon) async {
    await _metaApi.updateCategory(
      category.id,
      name: category.name,
      icon: newIcon,
      sortOrder: category.sortOrder,
    );
    await loadCategories();
  }

  Future<void> deleteCategory(models.Category category) async {
    // 服务端：删除二级分类、属性绑定，物品的 category_id/subcategory_id 置空（保留名称冗余）
    await _metaApi.deleteCategory(category.id);
    await loadCategories();
  }

  Future<bool> isCategoryUsedByItems(String categoryId) async {
    final items = await _itemsApi.list();
    return items.any((item) => item.categoryId == categoryId);
  }

  Future<void> reorderCategories(int oldIndex, int newIndex) async {
    if (oldIndex < newIndex) {
      newIndex -= 1;
    }
    final item = _categories.removeAt(oldIndex);
    _categories.insert(newIndex, item);

    for (int i = 0; i < _categories.length; i++) {
      await _metaApi.updateCategory(
        _categories[i].id,
        name: _categories[i].name,
        icon: _categories[i].icon,
        sortOrder: i,
      );
    }
    notifyListeners();
  }

  Future<void> loadSubcategories(String categoryId) async {
    final newSubcategories =
        await _metaApi.listSubcategories(categoryId: categoryId);
    _subcategories = _subcategories
        .where((s) => s.categoryId != categoryId)
        .followedBy(newSubcategories)
        .toList();
    notifyListeners();
  }

  Future<void> loadAllSubcategories() async {
    // 服务端一次返回全部二级分类
    _subcategories = await _metaApi.listSubcategories();
    notifyListeners();
  }

  List<models.Subcategory> getSubcategoriesForCategory(String categoryId) {
    return _subcategories.where((s) => s.categoryId == categoryId).toList();
  }

  Future<bool> isSubcategoryNameExists(String categoryId, String name, {String? excludeId}) async {
    final results = await _metaApi.listSubcategories(categoryId: categoryId);
    if (excludeId != null) {
      return results.any((s) => s.name == name && s.id != excludeId);
    }
    return results.any((s) => s.name == name);
  }

  Future<void> addSubcategory({
    required String categoryId,
    required String name,
  }) async {
    if (await isSubcategoryNameExists(categoryId, name)) {
      return;
    }

    final existingSubcategories =
        await _metaApi.listSubcategories(categoryId: categoryId);
    final maxOrder = existingSubcategories.isEmpty
        ? 0
        : existingSubcategories.map((s) => s.sortOrder).reduce((a, b) => a > b ? a : b);

    await _metaApi.createSubcategory(
      categoryId: categoryId,
      name: name,
      sortOrder: maxOrder + 1,
    );
    await loadSubcategories(categoryId);
  }

  /// v1.13.8 第 2 项：走服务端 PUT，原地改名（保持 id 与物品 subcategory_id 关联）
  Future<void> updateSubcategory(models.Subcategory subcategory, String newName) async {
    if (await isSubcategoryNameExists(subcategory.categoryId, newName, excludeId: subcategory.id)) {
      return;
    }
    await _metaApi.updateSubcategory(
      subcategory.id,
      categoryId: subcategory.categoryId,
      name: newName,
      sortOrder: subcategory.sortOrder,
    );
    await loadSubcategories(subcategory.categoryId);
  }

  Future<void> deleteSubcategory(models.Subcategory subcategory) async {
    await _metaApi.deleteSubcategory(subcategory.id);
    await loadSubcategories(subcategory.categoryId);
  }

  /// 服务端无二级分类排序接口：仅内存排序，重载后恢复服务端顺序
  Future<void> reorderSubcategories(int oldIndex, int newIndex, String categoryId) async {
    if (oldIndex < newIndex) {
      newIndex -= 1;
    }
    final siblings =
        _subcategories.where((s) => s.categoryId == categoryId).toList();
    if (oldIndex < 0 || oldIndex >= siblings.length) return;
    final item = siblings.removeAt(oldIndex);
    siblings.insert(newIndex, item);

    // 更新内存列表顺序
    final others =
        _subcategories.where((s) => s.categoryId != categoryId).toList();
    _subcategories = [...others, ...siblings];
    notifyListeners();
  }
}
