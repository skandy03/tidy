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
