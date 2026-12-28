// v1.13.14 第 4 项（P1，§3-E.1 / §3-E.11）：写后增量替代全量重载 + 大文件长超时。
//
// 服务端已补 GET /api/items?updated_since= 与 GET /api/items/changes（墓碑），
// 客户端在同家庭再次 loadItems 时只拉游标之后的变更，失败/切家回落全量；
// 导入/导出端点走 ApiClient.longTimeout（默认 20 秒会假失败）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  String readRel(String rel) {
    final f = File(rel);
    if (!f.existsSync()) {
      fail('文件不存在：$rel');
    }
    return f.readAsStringSync();
  }

  test('ItemsApi 支持 updated_since 与删除墓碑端点', () {
    final api = readRel('lib/api/items_api.dart');
    expect(api, contains('String? updatedSince'));
    expect(api, contains("'updated_since': updatedSince"));
    expect(api, contains("client.get('/api/items/changes'"));
    expect(api, contains('Future<List<String>> changes'));
  });

  test('ItemProvider 有游标 + 增量路径 + 失败回落全量', () {
    final src = readRel('lib/providers/item_provider.dart');
    expect(src, contains('DateTime? _syncCursor;'));
    expect(src, contains('Future<bool> _loadIncremental('));
    expect(src, contains('_rememberCursor('));
    expect(src, contains('updatedSince: since'));
    expect(src, contains('_itemsApi.changes(houseId: houseId, since: since)'));
    // 回看重叠窗口，避免同秒写入被游标漏掉
    expect(src, contains('const Duration(seconds: 2)'));
    // 增量失败回落全量（catch 返回 false → 走全量分支）
    expect(src, contains('return false;'));
  });

  test('大文件端点走长超时', () {
    final client = readRel('lib/api/api_client.dart');
    expect(client, contains('static const Duration longTimeout = Duration(minutes: 5);'));
    expect(client, contains('Future<T> _guard<T>(Future<T> future, {Duration? timeout})'));

    final exportApi = readRel('lib/api/export_api.dart');
    expect(exportApi, contains('ApiClient.longTimeout'));
    expect(exportApi, contains('timeout: ApiClient.longTimeout'));
  });

  test('服务端 /changes 只把物理删除算墓碑', () {
    final server = readRel('../server/app/routers/items.py');
    expect(server, contains('@router.get("/changes"'));
    expect(server, contains('deleted_ids'));
    // 物理删除留痕带 target_id（墓碑来源）
    expect(server, contains('target_id=item_id'));
  });
}
