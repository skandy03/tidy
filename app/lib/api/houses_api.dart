import '../models/models.dart';
import 'api_client.dart';

class HousesApi {
  final ApiClient client;
  HousesApi(this.client);

  Future<List<House>> list() async {
    final data = await client.get('/api/houses');
    return (data as List).map((e) => House.fromJson(e)).toList();
  }

  Future<House> create({required String name, bool isDefault = false}) async {
    final data = await client
        .post('/api/houses', {'name': name, 'is_default': isDefault});
    return House.fromJson(data);
  }

  Future<House> update(String id, {required String name, bool isDefault = false}) async {
    final data =
        await client.put('/api/houses/$id', {'name': name, 'is_default': isDefault});
    return House.fromJson(data);
  }

  Future<void> delete(String id) async {
    await client.delete('/api/houses/$id');
  }

  /// v6 已登录凭码加入家庭（POST /api/houses/join），返回加入后的家庭。
  Future<House> joinByInvite(String inviteCode) async {
    final data = await client
        .post('/api/houses/join', {'invite_code': inviteCode.trim().toUpperCase()});
    return House.fromJson(data);
  }
}
