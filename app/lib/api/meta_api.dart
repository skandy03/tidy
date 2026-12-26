import '../models/models.dart';
import 'api_client.dart';

/// 分类 + 二级分类 + 标签 + 属性 + 属性绑定。
class MetaApi {
  final ApiClient client;
  MetaApi(this.client);

  // ---------- categories ----------

  Future<List<Category>> listCategories() async {
    final data = await client.get('/api/categories');
    return (data as List).map((e) => Category.fromJson(e)).toList();
  }

  Future<Category> createCategory(
      {required String name,
      String? icon,
      String? description,
      int sortOrder = 0}) async {
    final data = await client.post('/api/categories', {
      'name': name,
      'icon': icon,
      'description': description,
      'sort_order': sortOrder,
    });
    return Category.fromJson(data);
  }

  Future<Category> updateCategory(String id,
      {required String name,
      String? icon,
      String? description,
      int sortOrder = 0}) async {
    final data = await client.put('/api/categories/$id', {
      'name': name,
      'icon': icon,
      'description': description,
      'sort_order': sortOrder,
    });
    return Category.fromJson(data);
  }

  Future<void> deleteCategory(String id) async {
    await client.delete('/api/categories/$id');
  }

  // ---------- subcategories ----------

  Future<List<Subcategory>> listSubcategories({String? categoryId}) async {
    final query = <String, String>{
      if (categoryId != null && categoryId.isNotEmpty) 'category_id': categoryId,
    };
    final data = await client.get('/api/subcategories', query);
    return (data as List).map((e) => Subcategory.fromJson(e)).toList();
  }

  Future<Subcategory> createSubcategory(
      {required String categoryId, required String name, int sortOrder = 0}) async {
    final data = await client.post('/api/subcategories', {
      'category_id': categoryId,
      'name': name,
      'sort_order': sortOrder,
    });
    return Subcategory.fromJson(data);
  }

  // v1.13.8 第 2 项：二级分类改名走 PUT，保持 id 与物品 subcategory_id 关联
  Future<Subcategory> updateSubcategory(
    String id, {
    required String categoryId,
    required String name,
    int sortOrder = 0,
  }) async {
    final data = await client.put('/api/subcategories/$id', {
      'category_id': categoryId,
      'name': name,
      'sort_order': sortOrder,
    });
    return Subcategory.fromJson(data);
  }

  Future<void> deleteSubcategory(String id) async {
    await client.delete('/api/subcategories/$id');
  }

  // ---------- tags ----------

  Future<List<Tag>> listTags() async {
    final data = await client.get('/api/tags');
    return (data as List).map((e) => Tag.fromJson(e)).toList();
  }

  Future<Tag> createTag({required String name, int sortOrder = 0}) async {
    final data =
        await client.post('/api/tags', {'name': name, 'sort_order': sortOrder});
    return Tag.fromJson(data);
  }

  Future<Tag> updateTag(String id, {required String name, int sortOrder = 0}) async {
    final data = await client.put('/api/tags/$id',
        {'name': name, 'sort_order': sortOrder});
    return Tag.fromJson(data);
  }

  Future<void> deleteTag(String id) async {
    await client.delete('/api/tags/$id');
  }

  // ---------- attributes ----------

  Future<List<Attribute>> listAttributes() async {
    final data = await client.get('/api/attributes');
    return (data as List).map((e) => Attribute.fromJson(e)).toList();
  }

  Future<Attribute> createAttribute({
    required String name,
    String type = 'text',
    String? hint,
    String? options,
    bool required = false,
    int sortOrder = 0,
  }) async {
    final data = await client.post('/api/attributes', {
      'name': name,
      'type': type,
      'hint': hint,
      'options': options,
      'required': required,
      'sort_order': sortOrder,
    });
    return Attribute.fromJson(data);
  }

  Future<Attribute> updateAttribute(
    String id, {
    required String name,
    String type = 'text',
    String? hint,
    String? options,
    bool required = false,
    int sortOrder = 0,
  }) async {
    final data = await client.put('/api/attributes/$id', {
      'name': name,
      'type': type,
      'hint': hint,
      'options': options,
      'required': required,
      'sort_order': sortOrder,
    });
    return Attribute.fromJson(data);
  }

  Future<void> deleteAttribute(String id) async {
    await client.delete('/api/attributes/$id');
  }

  // ---------- 属性绑定 ----------

  Future<List<Attribute>> listBoundAttributes(String categoryId) async {
    final data = await client.get('/api/attributes/bind/$categoryId');
    return (data as List).map((e) => Attribute.fromJson(e)).toList();
  }

  /// 整体替换分类绑定的属性列表。
  Future<void> bindAttributes(String categoryId, List<String> attributeIds) async {
    await client.put('/api/attributes/bind/$categoryId', {
      'category_id': categoryId,
      'attribute_ids': attributeIds,
    });
  }
}
