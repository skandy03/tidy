import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';

class ImagesApi {
  final ApiClient client;
  ImagesApi(this.client);

  /// 上传图片，返回服务端 original 文件名（存入 imagePath / image_file）。
  /// v1.9.1 D：读取本地「保留 EXIF」开关（与 SettingsProvider 的 preserve_exif 键一致），
  /// 开启时附带 preserve_exif=true；调用点零改动。
  Future<String> uploadImage(File file, {bool? preserveExif}) async {
    final keep = preserveExif ?? await _readPreserveExif();
    final data = await client.uploadFile(
      '/api/images/upload',
      file,
      fields: keep ? {'preserve_exif': 'true'} : const {},
    );
    if (data is Map && data['original'] != null) {
      return data['original'].toString();
    }
    throw ApiException(500, '上传响应缺少 original 字段');
  }

  Future<bool> _readPreserveExif() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool('preserve_exif') ?? false;
    } catch (_) {
      return false;
    }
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
