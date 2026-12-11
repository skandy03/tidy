import '../models/models.dart';
import 'api_client.dart';

/// v6 家庭共享 API：成员管理 / 邀请码 / 家庭动态 / 已登录凭码加入。
class FamilyApi {
  final ApiClient client;
  FamilyApi(this.client);

  /// 已登录用户凭邀请码加入已有家庭（验收 14）。
  Future<House> joinHouse(String inviteCode) async {
    final data =
        await client.post('/api/houses/join', {'invite_code': inviteCode});
    return House.fromJson(data);
  }

  Future<List<Map<String, dynamic>>> members(String houseId) async {
    final data = await client.get('/api/houses/$houseId/members');
    return (data as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  /// 改角色 / 改显示名（owner）。role: editor / viewer。
  Future<void> patchMember(String houseId, String userId,
      {String? role, String? displayName}) async {
    await client.patch('/api/houses/$houseId/members/$userId', {
      if (role != null) 'role': role,
      if (displayName != null) 'display_name': displayName,
    });
  }

  Future<void> removeMember(String houseId, String userId) async {
    await client.delete('/api/houses/$houseId/members/$userId');
  }

  Future<Map<String, dynamic>> createInvite(
    String houseId, {
    required String role,
    int expiresHours = 72,
    int maxUses = 1,
  }) async {
    final data = await client.post('/api/houses/$houseId/invites', {
      'role': role,
      'expires_hours': expiresHours,
      'max_uses': maxUses,
    });
    return Map<String, dynamic>.from(data);
  }

  Future<List<Map<String, dynamic>>> invites(String houseId) async {
    final data = await client.get('/api/houses/$houseId/invites');
    return (data as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> revokeInvite(String houseId, String code) async {
    await client.delete('/api/houses/$houseId/invites/$code');
  }

  /// v1.8.1 F3：物理删除已失效邀请记录（已撤销/已用完/已过期，owner）。
  Future<void> deleteInvite(String houseId, String code) async {
    await client.delete('/api/houses/$houseId/invites/$code?purge=true');
  }

  /// 家庭动态（倒序游标分页，before 传上一页最后一条 id）。
  Future<List<Map<String, dynamic>>> activity(String houseId,
      {int limit = 50, int? before}) async {
    final query = <String, String>{'limit': '$limit'};
    if (before != null) query['before'] = '$before';
    final data = await client.get('/api/houses/$houseId/activity', query);
    return (data as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }
}
