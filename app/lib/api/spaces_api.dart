import '../models/models.dart';
import 'api_client.dart';

class SpacesApi {
  final ApiClient client;
  SpacesApi(this.client);

  Future<List<Space>> list({String? houseId, String? parentId}) async {
    final query = <String, String>{
      if (houseId != null && houseId.isNotEmpty) 'house_id': houseId,
      if (parentId != null && parentId.isNotEmpty) 'parent_id': parentId,
    };
    final data = await client.get('/api/spaces', query);
    return (data as List).map((e) => Space.fromJson(e)).toList();
  }

  Future<Space> create({
    required String houseId,
    required String name,
    String? icon,
    String? imageFile,
    String? parentId,
    String type = 'container',
    String? position,
    String? defaultCategoryId,
  }) async {
    final data = await client.post('/api/spaces', {
      'house_id': houseId,
      'name': name,
      'icon': icon,
      'image_file': imageFile,
      'parent_id': parentId,
      'type': type,
      'position': position,
      'default_category_id': defaultCategoryId,
    });
    return Space.fromJson(data);
  }

  Future<Space> update(
    String id, {
    required String houseId,
    required String name,
    String? icon,
    String? imageFile,
    String? parentId,
    String type = 'container',
    String? position,
    String? defaultCategoryId,
  }) async {
    final data = await client.put('/api/spaces/$id', {
      'house_id': houseId,
      'name': name,
      'icon': icon,
      // 全字段覆盖：调用方必须传入最终值（保留旧封面传旧值，删除传 null），
      // 这里不做 ?? 回退，否则无法清空封面。
      'image_file': imageFile,
      'parent_id': parentId,
      'type': type,
      'position': position,
      'default_category_id': defaultCategoryId,
    });
    return Space.fromJson(data);
  }

  Future<void> delete(String id) async {
    await client.delete('/api/spaces/$id');
  }

  /// H2 空间（含整棵子树）跨家庭转移：POST /api/spaces/{id}/move-house。
  /// 返回 (迁移空间数, 迁移物品数, 因冲突重置的短码数)。
  Future<(int, int, int)> moveHouse(String id, String targetHouseId) async {
    final data = await client
        .post('/api/spaces/$id/move-house', {'house_id': targetHouseId});
    return (
      (data['spaces'] as num?)?.toInt() ?? 0,
      (data['items'] as num?)?.toInt() ?? 0,
      (data['reset_short_codes'] as num?)?.toInt() ?? 0,
    );
  }
}
