import 'api_client.dart';

/// 扫码短码 API（v1.7.22）：bind-code 发码/绑码 + resolve-code 扫码解析。
class CodesApi {
  final ApiClient client;
  CodesApi(this.client);

  /// 绑定/发码：[code] 为空时服务端随机生成（打印空白标签场景）。
  /// 幂等：对象已有码且请求码一致时返回原码。
  Future<String> bindSpaceCode(String spaceId, {String? code}) async {
    final data = await client.post('/api/spaces/$spaceId/bind-code', {
      if (code != null && code.isNotEmpty) 'code': code,
    });
    return data['code'].toString();
  }

  Future<String> bindItemCode(String itemId, {String? code}) async {
    final data = await client.post('/api/items/$itemId/bind-code', {
      if (code != null && code.isNotEmpty) 'code': code,
    });
    return data['code'].toString();
  }

  /// 解析短码：type 为 'space'/'item'，未绑定或格式不对为 null。
  Future<ResolvedCode> resolveCode(String code) async {
    final data = await client.get('/api/resolve-code/$code');
    return ResolvedCode(
      type: data['type']?.toString(),
      id: data['id']?.toString(),
      houseId: data['house_id']?.toString(),
    );
  }
}

class ResolvedCode {
  final String? type;
  final String? id;
  final String? houseId;

  const ResolvedCode({this.type, this.id, this.houseId});

  bool get found => type != null && id != null;
}

/// P3-6：bind 短码归属兜底校验文案。
///
/// 服务端 resolve 已按“我是成员的家庭”过滤（`server/app/routers/codes.py` 的 `resolve_code`），跨家庭同码
/// 不会再返回别家；客户端仍比对 resolved.houseId 与当前家庭作第二道兜底，
/// 防止打开别家物品详情/空间或把别家物品移库。
///
/// [action] 为拒绝动作（‘打开’ / ‘移库’）。返回需要提示用户的拒绝文案；
/// null 表示放行。
String? shortCodeOwnershipMessage({
  required String? resolvedHouseId,
  required String? currentHouseId,
  required String action,
}) {
  if (currentHouseId == null) return null;
  if (resolvedHouseId == null) return null;
  if (resolvedHouseId == currentHouseId) return null;
  return '标签属于其他家庭，无法$action';
}
