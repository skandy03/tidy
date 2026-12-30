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
      'role': ?role,
      'display_name': ?displayName,
    });
  }

  Future<void> removeMember(String houseId, String userId) async {
    await client.delete('/api/houses/$houseId/members/$userId');
  }

  /// v1.9.1：成员自助退出当前家庭（owner 不可，服务端 400）。
  Future<void> leaveHouse(String houseId) async {
    await client.post('/api/houses/$houseId/leave', {});
  }

  /// v1.9.1：owner 转移——body 带目标 user_id + owner 登录密码二次确认。
  /// 成功返回新 owner 的 MemberOut；密码错误服务端 403（detail「登录密码错误，转移已取消」）。
  Future<Map<String, dynamic>> transferOwner(
    String houseId,
    String userId,
    String password,
  ) async {
    final data = await client.post('/api/houses/$houseId/transfer-owner', {
      'user_id': userId,
      'password': password,
    });
    return Map<String, dynamic>.from(data as Map);
  }

  /// v1.9.1：成员给自己改家庭内显示名（复用 PATCH，不带 role）。
  Future<void> patchSelfDisplayName(String houseId, String userId, String name) async {
    await client.patch('/api/houses/$houseId/members/$userId', {
      'display_name': name,
    });
  }

  /// v1.15.0 P1-3：`expiresHours` 留空 = 用服务端默认有效期（可配，默认 72h），
  /// 客户端不再写死小时数；显式传入时照传。
  Future<Map<String, dynamic>> createInvite(
    String houseId, {
    required String role,
    int? expiresHours,
    int maxUses = 1,
  }) async {
    final data = await client.post('/api/houses/$houseId/invites', {
      'role': role,
      'expires_hours': ?expiresHours,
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

  /// v1.13.6：屋主删除家庭动态（指定 ids 或 all=true 全清），返回删除条数。
  Future<int> deleteActivity(String houseId,
      {List<int>? ids, bool all = false}) async {
    final data = await client.deleteWithBody(
      '/api/houses/$houseId/activity',
      {'ids': ids, 'all': all},
    );
    return (data as Map)['deleted'] as int? ?? 0;
  }
}
