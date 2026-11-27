import 'dart:io';

import 'api_client.dart';

class ImagesApi {
  final ApiClient client;
  ImagesApi(this.client);

  /// 上传图片，返回服务端 original 文件名（存入 imagePath / image_file）。
  Future<String> uploadImage(File file) async {
    final data = await client.uploadFile('/api/images/upload', file);
    if (data is Map && data['original'] != null) {
      return data['original'].toString();
    }
    throw ApiException(500, '上传响应缺少 original 字段');
  }

  String _url(String tier, String serverFile) {
    final base = client.baseUrl.endsWith('/')
        ? client.baseUrl.substring(0, client.baseUrl.length - 1)
        : client.baseUrl;
    return '$base/api/images/$tier/$serverFile';
  }

  String thumbUrl(String serverFile) => _url('thumb', serverFile);
  String mediumUrl(String serverFile) => _url('medium', serverFile);
  String originalUrl(String serverFile) => _url('original', serverFile);

  /// CachedNetworkImage 的 httpHeaders。
  Map<String, String> get authHeaders => client.hasToken
      ? {'Authorization': 'Bearer ${client.token}'}
      : const {};
}
