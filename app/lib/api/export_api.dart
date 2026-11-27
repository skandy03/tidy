import 'dart:io';

import 'api_client.dart';

/// 数据导出 / 导入（服务器端实现）。
class ExportApi {
  final ApiClient client;
  ExportApi(this.client);

  /// 导出 JSON（不含图片）。
  Future<String> exportJson() async {
    final r = await client.getBytes('/api/export');
    return r.body;
  }

  /// 导出 zip（含三档图片），写到 [targetFile]。
  Future<void> exportZip(File targetFile) async {
    final r = await client.getBytes('/api/export', {'include_images': 'true'});
    await targetFile.writeAsBytes(r.bodyBytes, flush: true);
  }

  /// 导入 JSON 或 zip 文件。[dryRun] 为 true 只预检不写库。
  Future<Map<String, dynamic>> importFile(File file,
      {bool dryRun = true}) async {
    final data = await client.uploadFile('/api/import?dry_run=$dryRun', file);
    if (data is Map) return Map<String, dynamic>.from(data);
    throw ApiException(500, '导入响应格式异常');
  }
}
