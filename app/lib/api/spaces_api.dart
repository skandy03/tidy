import '../models/models.dart';
import 'api_client.dart';

/// v1.12.0 D：构造 PUT /api/spaces/{id} 的请求体。
/// 未传 isBox/boxNo 时不含这两个键，靠服务端 model_fields_set 写保护兜底，
/// 避免旧调用点全字段覆盖清掉搬家箱标记。
Map<String, dynamic> buildSpaceUpdateBody({
  required String houseId,
  required String name,
  String? icon,
  String? imageFile,
  String? parentId,
  String type = 'container',
  String? position,
  String? defaultCategoryId,
  bool? isBox,
  String? boxNo,
}) =>
    {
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
      if (isBox != null) 'is_box': isBox,
      if (boxNo != null) 'box_no': boxNo,
    };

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
    bool isBox = false,
    String? boxNo,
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
      'is_box': isBox,
      'box_no': boxNo,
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
    bool? isBox,
    String? boxNo,
  }) async {
    final data = await client.put(
      '/api/spaces/$id',
      buildSpaceUpdateBody(
        houseId: houseId,
        name: name,
        icon: icon,
        imageFile: imageFile,
        parentId: parentId,
        type: type,
        position: position,
        defaultCategoryId: defaultCategoryId,
        isBox: isBox,
        boxNo: boxNo,
      ),
    );
    return Space.fromJson(data);
  }

  /// v1.12.0 D-2：服务端生成搬家箱号（幂等，复用 codes.py 的 CODE_ALPHABET）。
  Future<String> genBoxNo(String spaceId) async {
    final data = await client.post('/api/spaces/$spaceId/box-no', const {});
    return (data as Map)['box_no'] as String;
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
