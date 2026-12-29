import 'package:flutter/foundation.dart';
import '../api/api_client.dart';
import '../api/items_api.dart';
import '../api/meta_api.dart';
import '../models/models.dart';

class AttributeProvider extends ChangeNotifier {
  final ApiClient _api;
  late final MetaApi _metaApi;
  late final ItemsApi _itemsApi;
  List<Attribute> _attributes = [];
  final Map<String, List<Attribute>> _categoryAttributes = {};

  AttributeProvider(this._api) {
    _metaApi = MetaApi(_api);
    _itemsApi = ItemsApi(_api);
  }

  List<Attribute> get attributes => _attributes;

  Future<void> loadAttributes() async {
    _attributes = await _metaApi.listAttributes();
    notifyListeners();
  }

  Future<bool> isAttributeNameExists(String name, {String? excludeId}) async {
    final results = await _metaApi.listAttributes();
    if (excludeId != null) {
      return results.any((a) => a.name == name && a.id != excludeId);
    }
    return results.any((a) => a.name == name);
  }

  Future<void> addAttribute({
    required String houseId,
    required String name,
    required String type,
    String? hint,
    List<String>? options,
    bool required = false,
  }) async {
    final existingAttrs = await _metaApi.listAttributes();
    if (existingAttrs.any((a) => a.name == name)) {
      return;
    }

    final maxOrder = _attributes.isEmpty
        ? 0
        : _attributes.map((a) => a.sortOrder).reduce((a, b) => a > b ? a : b);
    await _metaApi.createAttribute(
      name: name,
      type: type,
      hint: hint,
      options: options?.join(';'),
      required: required,
      sortOrder: maxOrder + 1,
    );
    await loadAttributes();
  }

  Future<void> updateAttribute(Attribute attribute, {
    String? name,
    String? type,
    String? hint,
    List<String>? options,
    bool? required,
  }) async {
    await _metaApi.updateAttribute(
      attribute.id,
      name: name ?? attribute.name,
      type: type ?? attribute.type,
      hint: hint ?? attribute.hint,
      options: options?.join(';') ?? attribute.options,
      required: required ?? attribute.required,
      sortOrder: attribute.sortOrder,
    );
    await loadAttributes();
  }

  Future<void> deleteAttribute(Attribute attribute) async {
    // 服务端级联删除绑定与物品属性值
    await _metaApi.deleteAttribute(attribute.id);
    await loadAttributes();
  }

  Future<void> updateAttributeOptions(String attributeId, String newOptions) async {
    // v1.13.15 G3：未命中直接返回，绝不回退首项（空列表 first 会 StateError，
    // 非空则把首项的 name/type 等原样写到目标 id 上，误覆盖首项）。
    final idx = _attributes.indexWhere((a) => a.id == attributeId);
    if (idx == -1) return;
    final attr = _attributes[idx];
    await _metaApi.updateAttribute(
      attributeId,
      name: attr.name,
      type: attr.type,
      hint: attr.hint,
      options: newOptions,
      required: attr.required,
      sortOrder: attr.sortOrder,
    );
    await loadAttributes();
  }

  Future<void> reorderAttributes(int oldIndex, int newIndex) async {
    if (oldIndex < newIndex) {
      newIndex -= 1;
    }
    final item = _attributes.removeAt(oldIndex);
    _attributes.insert(newIndex, item);

    for (int i = 0; i < _attributes.length; i++) {
      final attr = _attributes[i];
      await _metaApi.updateAttribute(
        attr.id,
        name: attr.name,
        type: attr.type,
        hint: attr.hint,
        options: attr.options,
        required: attr.required,
        sortOrder: i,
      );
    }
    notifyListeners();
  }

  Future<List<Attribute>> getAttributesForCategory(String categoryId) async {
    final bound = await _metaApi.listBoundAttributes(categoryId);
    _categoryAttributes[categoryId] = bound;
    return bound;
  }

  /// v1.13.8 第 7 项：同步读已缓存的分类绑定，避免详情页 build 阶段发请求。
  bool hasUsageCountForCategory(String categoryId) {
    final bound = _categoryAttributes[categoryId];
    if (bound == null) return false;
    return bound.any((a) => a.name == '使用次数');
  }

  Future<void> setCategoryAttributes(String categoryId, List<String> attributeIds) async {
    await _metaApi.bindAttributes(categoryId, attributeIds);
    _categoryAttributes[categoryId] =
        _attributes.where((a) => attributeIds.contains(a.id)).toList();
    notifyListeners();
  }

  Future<void> saveItemAttributes(String itemId, Map<String, String?> attributes) async {
    final attrs = attributes.entries
        .where((e) => e.value != null && e.value!.isNotEmpty)
        .map((e) => ItemAttribute(
              itemId: itemId,
              attributeId: e.key,
              value: e.value,
            ))
        .toList();
    await _itemsApi.replaceAttributes(itemId, attrs);
  }

  Future<Map<String, String>> getItemAttributes(String itemId) async {
    final rows = await _itemsApi.listAttributes(itemId);
    return {for (var row in rows) row.attributeId: row.value ?? ''};
  }

  List<String> getAttributeOptions(Attribute attribute) {
    if (attribute.options == null || attribute.options!.isEmpty) {
      return [];
    }
    return attribute.options!.split(';');
  }
}
