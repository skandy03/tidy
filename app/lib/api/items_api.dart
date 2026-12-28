import '../models/models.dart';
import 'api_client.dart';

/// v1.13.7：普通编辑 CAS 失败（服务端 409）——调用方据此弹「已被他人修改」并保留草稿。
class ItemConflictException extends ApiException {
  ItemConflictException([String message = '该物品已被其他成员修改，请刷新后重新编辑'])
      : super(409, message);
}

class ItemsApi {
  final ApiClient client;
  ItemsApi(this.client);

  /// [updatedSince] 为 ISO8601 UTC 字符串；传入则只返回该时刻之后有变更的物品
  /// （v1.13.14 第 4 项：写后增量拉取，替代全量重载）。
  Future<List<Item>> list({String? houseId, String? spaceId, String? updatedSince}) async {
    final query = <String, String>{
      if (houseId != null && houseId.isNotEmpty) 'house_id': houseId,
      if (spaceId != null && spaceId.isNotEmpty) 'space_id': spaceId,
      if (updatedSince != null && updatedSince.isNotEmpty) 'updated_since': updatedSince,
    };
    final data = await client.get('/api/items', query);
    return (data as List).map((e) => Item.fromJson(e)).toList();
  }

  /// v1.13.14 第 4 项：删除墓碑——返回 [since] 之后被物理删除的物品 id（软删进回收站的不算）。
  Future<List<String>> changes({required String houseId, required String since}) async {
    final data = await client.get('/api/items/changes', {
      'house_id': houseId,
      'updated_since': since,
    });
    final raw = (data is Map ? data['deleted_ids'] : null) ?? const [];
    return (raw as List).map((e) => e.toString()).toList();
  }

  Future<Item> get(String id) async {
    final data = await client.get('/api/items/$id');
    return Item.fromJson(data);
  }

  Future<Item> create(Item item) async {
    final data = await client.post('/api/items', item.toJson());
    return Item.fromJson(data);
  }

  Future<Item> update(String id, Item item) async {
    final data = await client.put('/api/items/$id', item.toJson());
    return Item.fromJson(data);
  }

  /// v1.13.7：普通编辑统一走 CAS——带 expected_updated_at，服务端不一致返 409。
  Future<Item> updateCas(String id, Item item, String expectedUpdatedAt) async {
    final q = 'expected_updated_at=${Uri.encodeComponent(expectedUpdatedAt)}';
    final data = await client.put('/api/items/$id?$q', item.toJson());
    return Item.fromJson(data);
  }

  /// v1.13.10 第 12 项：批量补 category_id（一次请求替代首载逐条 update 的 N 次 HTTP）。
  Future<int> fixMissingCategories(List<Map<String, String>> items) async {
    final data =
        await client.postJson('/api/items/fix-missing-categories', items);
    return (data is Map ? (data['fixed'] as int?) : null) ?? 0;
  }

  /// 服务端原子增减；减至 0 自动移入垃圾桶并重置为 1。
  /// v1.13.12 第 11 项：可选 `source` 透传（manual/scan/barcode/ai/import/loan），
  /// 不传时服务端按 manual 记流水。
  /// v1.13.13 第 1 项：可选 `expectedUpdatedAt` 走 CAS（不一致服务端 409）。
  Future<Item> changeQuantity(
    String id,
    int delta, {
    String? source,
    String? expectedUpdatedAt,
  }) async {
    final q = expectedUpdatedAt == null
        ? ''
        : '?expected_updated_at=${Uri.encodeComponent(expectedUpdatedAt)}';
    final data = await client
        .post('/api/items/$id/quantity$q', quantityBody(delta, source));
    return Item.fromJson(data);
  }

  /// 改量请求体：source 缺省不传（服务端默认 manual），传了才带上。
  static Map<String, dynamic> quantityBody(int delta, String? source) => {
        'delta': delta,
        'source': ?source,
      };

  Future<Item> move(String id, String spaceId) async {
    final data =
        await client.post('/api/items/$id/move', {'space_id': spaceId});
    return Item.fromJson(data);
  }

  /// v6 CAS 变体：撤销/并发编辑用——expected_updated_at 不一致时服务端 409。
  /// query 直接拼进 path（_uri 用 Uri.parse 解析，query 合法）。
  Future<Item> updateWithCas(
    String id,
    Map<String, dynamic> body, {
    String? expectedUpdatedAt,
    bool isUndo = false,
  }) async {
    final q = <String>[
      if (expectedUpdatedAt != null)
        'expected_updated_at=${Uri.encodeComponent(expectedUpdatedAt)}',
      if (isUndo) 'is_undo=true',
    ].join('&');
    final data = await client.put('/api/items/$id${q.isEmpty ? '' : '?$q'}', body);
    return Item.fromJson(data);
  }

  Future<Item> moveWithCas(
    String id,
    String spaceId, {
    String? expectedUpdatedAt,
    bool isUndo = false,
  }) async {
    final q = <String>[
      if (expectedUpdatedAt != null)
        'expected_updated_at=${Uri.encodeComponent(expectedUpdatedAt)}',
      if (isUndo) 'is_undo=true',
    ].join('&');
    final data =
        await client.post('/api/items/$id/move${q.isEmpty ? '' : '?$q'}', {'space_id': spaceId});
    return Item.fromJson(data);
  }

  /// 软删（移入回收站）；[permanent] 为 true 时物理删除。
  /// v1.13.13 第 1 项：可选 `expectedUpdatedAt` 走 CAS（不一致服务端 409）。
  Future<void> delete(
    String id, {
    bool permanent = false,
    String? expectedUpdatedAt,
  }) async {
    final query = <String, String>{
      if (permanent) 'permanent': 'true',
      'expected_updated_at': ?expectedUpdatedAt,
    };
    await client.delete('/api/items/$id', query.isEmpty ? null : query);
  }

  Future<List<ItemAttribute>> listAttributes(String itemId) async {
    final data = await client.get('/api/items/$itemId/attributes');
    return (data as List).map((e) => ItemAttribute.fromJson(e)).toList();
  }

  /// 批量拉取扩展属性：一次请求带回整个家庭（或全部家庭）的属性。
  Future<List<ItemAttribute>> listAllAttributes({String? houseId}) async {
    final query = <String, String>{
      if (houseId != null && houseId.isNotEmpty) 'house_id': houseId,
    };
    final data = await client.get('/api/items/attributes', query);
    return (data as List).map((e) => ItemAttribute.fromJson(e)).toList();
  }

  /// 整体替换物品属性（服务端为 merge-upsert）。
  /// v1.13.13 第 1 项：可选 `expectedUpdatedAt` 走 CAS（不一致服务端 409）。
  Future<List<ItemAttribute>> replaceAttributes(
      String itemId, List<ItemAttribute> attributes,
      {String? expectedUpdatedAt}) async {
    final q = expectedUpdatedAt == null
        ? ''
        : '?expected_updated_at=${Uri.encodeComponent(expectedUpdatedAt)}';
    final data = await client.put('/api/items/$itemId/attributes$q', {
      'attributes': attributes.map((a) => a.toJson()).toList(),
    });
    return (data as List).map((e) => ItemAttribute.fromJson(e)).toList();
  }

  /// 数量变更流水（新→旧）。
  Future<List<QuantityLog>> quantityLogs(
    String itemId, {
    int limit = 20,
    int offset = 0,
  }) async {
    final data = await client.get('/api/items/$itemId/quantity-logs', {
      'limit': '$limit',
      'offset': '$offset',
    });
    return (data as List).map((e) => QuantityLog.fromJson(e)).toList();
  }
}
