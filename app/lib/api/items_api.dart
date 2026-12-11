import '../models/models.dart';
import 'api_client.dart';

class ItemsApi {
  final ApiClient client;
  ItemsApi(this.client);

  Future<List<Item>> list({String? houseId, String? spaceId}) async {
    final query = <String, String>{
      if (houseId != null && houseId.isNotEmpty) 'house_id': houseId,
      if (spaceId != null && spaceId.isNotEmpty) 'space_id': spaceId,
    };
    final data = await client.get('/api/items', query);
    return (data as List).map((e) => Item.fromJson(e)).toList();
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

  /// 服务端原子增减；减至 0 自动移入垃圾桶并重置为 1。
  Future<Item> changeQuantity(String id, int delta) async {
    final data = await client.post('/api/items/$id/quantity', {'delta': delta});
    return Item.fromJson(data);
  }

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
  Future<void> delete(String id, {bool permanent = false}) async {
    await client.delete('/api/items/$id',
        permanent ? {'permanent': 'true'} : null);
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

  /// 整体替换物品属性。
  Future<List<ItemAttribute>> replaceAttributes(
      String itemId, List<ItemAttribute> attributes) async {
    final data = await client.put('/api/items/$itemId/attributes', {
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
