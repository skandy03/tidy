import 'api_client.dart';

/// 维护接口：孤儿图片 GC 预览 / 手动执行。
class MaintenanceApi {
  final ApiClient _client;

  MaintenanceApi(this._client);

  Future<Map<String, dynamic>> previewImageGc({int graceHours = 24}) async {
    final data = await _client.get('/api/maintenance/image-gc/preview', {
      'grace_hours': graceHours.toString(),
    });
    return data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
  }

  Future<Map<String, dynamic>> runImageGc({int graceHours = 24}) async {
    // post 不支持 query 参数，直接拼进路径（_uri 会保留路径自带 query）
    final data = await _client.post(
      '/api/maintenance/image-gc/run?grace_hours=$graceHours',
      const <String, dynamic>{},
    );
    return data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
  }

  /// v1.9.7 O 组：孤儿图只读预览 URL（owner-only + 孤儿白名单双闸）。
  /// 供 RemoteImage.urlBuilder 使用——Bearer headers 仍由 RemoteImage 自带。
  String orphanImageUrl(String name, String tier) {
    final base = _client.baseUrl.endsWith('/')
        ? _client.baseUrl.substring(0, _client.baseUrl.length - 1)
        : _client.baseUrl;
    return '$base/api/maintenance/image-gc/image?name=$name&tier=$tier';
  }
}
