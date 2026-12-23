import 'dart:io';

import '../models/models.dart';
import 'api_client.dart';

/// v1.12.0 物品文档附件 API：原样直存、自定义展示名、逐件独立增删。
class DocumentsApi {
  final ApiClient client;
  DocumentsApi(this.client);

  Future<List<ItemDocument>> list(String itemId) async {
    final data = await client.get('/api/items/$itemId/documents');
    return (data as List)
        .map((e) => ItemDocument.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<ItemDocument> upload(String itemId, File file, {String? displayName}) async {
    final fields = <String, String>{
      if (displayName != null && displayName.trim().isNotEmpty)
        'display_name': displayName.trim(),
    };
    final data = await client.uploadFile(
      '/api/items/$itemId/documents',
      file,
      fields: fields,
    );
    return ItemDocument.fromJson(Map<String, dynamic>.from(data as Map));
  }

  Future<ItemDocument> rename(String docId, String? displayName) async {
    final data = await client.patch('/api/documents/$docId', {
      'display_name': displayName,
    });
    return ItemDocument.fromJson(Map<String, dynamic>.from(data as Map));
  }

  Future<void> delete(String docId) => client.delete('/api/documents/$docId');

  /// 下载原始字节（附件不压缩，最大 20MB；调用方自己决定落盘/预览）。
  Future<List<int>> downloadBytes(String docId) async {
    final r = await client.getBytes('/api/documents/$docId');
    return r.bodyBytes;
  }
}
