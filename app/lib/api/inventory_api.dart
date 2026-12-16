import '../models/models.dart';
import 'api_client.dart';

/// v1.11.0 S2：轻盘点 API（服务端 routers/inventory.py）。
///
/// 端点一律 `/api/houses/{house_id}/inventory/...`（v7 C6：house_id 入路径，
/// 服务端走 require_house_role 依赖裁决，客户端无需自持权限逻辑）。
class InventoryApi {
  final ApiClient client;
  InventoryApi(this.client);

  /// 建任务 + 批量分派（"自领"= 把 assignee_user_ids 设为 [自己]）。
  Future<InventorySession> createSession(
    String houseId, {
    required String spaceId,
    required String title,
    String? dueDate,
    required List<String> assigneeUserIds,
    String? note,
  }) async {
    final data = await client.post(
        '/api/houses/$houseId/inventory/sessions', {
      'space_id': spaceId,
      'title': title,
      if (dueDate != null && dueDate.isNotEmpty) 'due_date': dueDate,
      'assignee_user_ids': assigneeUserIds,
      if (note != null && note.isNotEmpty) 'note': note,
    });
    return InventorySession.fromJson(Map<String, dynamic>.from(data));
  }

  /// 任务列表（status: active / closed）。
  Future<List<InventorySession>> listSessions(
    String houseId, {
    String? status,
  }) async {
    final query = <String, String>{
      if (status != null && status.isNotEmpty) 'status': status,
    };
    final data = await client.get(
        '/api/houses/$houseId/inventory/sessions', query);
    return (data as List)
        .map((e) => InventorySession.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<InventorySession> getSession(String houseId, String sessionId) async {
    final data = await client
        .get('/api/houses/$houseId/inventory/sessions/$sessionId');
    return InventorySession.fromJson(Map<String, dynamic>.from(data));
  }

  /// 差异报告（含与同空间上次 closed 对比；首次显示「首次盘点」）。
  /// v1.11.0 C1 先返回原始 Map，C2 建模差异行。
  Future<Map<String, dynamic>> sessionDiff(String houseId, String sessionId) async {
    final data = await client
        .get('/api/houses/$houseId/inventory/sessions/$sessionId/diff');
    return Map<String, dynamic>.from(data);
  }

  Future<InventorySession> closeSession(String houseId, String sessionId) async {
    final data = await client
        .post('/api/houses/$houseId/inventory/sessions/$sessionId/close', {});
    return InventorySession.fromJson(Map<String, dynamic>.from(data));
  }

  /// 我收到的分派。
  Future<List<InventoryAssignment>> myAssignments(String houseId) async {
    final data = await client
        .get('/api/houses/$houseId/inventory/assignments/mine');
    return (data as List)
        .map((e) => InventoryAssignment.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  /// 分派详情（快照物品清单 + 已检查结果）。C1 先返回原始 Map，C2 建模。
  Future<Map<String, dynamic>> assignmentDetail(
      String houseId, String assignmentId) async {
    final data = await client
        .get('/api/houses/$houseId/inventory/assignments/$assignmentId');
    return Map<String, dynamic>.from(data);
  }

  /// 勾选三态（present / missing / skipped），按 (assignment_id, item_id) upsert 覆盖。
  Future<InventoryCheck> check(
    String houseId,
    String assignmentId, {
    required String itemId,
    required String result,
    String? note,
  }) async {
    final data = await client.post(
        '/api/houses/$houseId/inventory/assignments/$assignmentId/check', {
      'item_id': itemId,
      'result': result,
      if (note != null && note.isNotEmpty) 'note': note,
    });
    return InventoryCheck.fromJson(Map<String, dynamic>.from(data));
  }
}
