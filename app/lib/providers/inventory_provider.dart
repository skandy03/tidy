import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../api/inventory_api.dart';
import '../models/models.dart';

/// v1.11.0 S2：轻盘点 Provider。
///
/// 持有当前家庭的任务列表与我收到的分派；切家由
/// HouseProvider.onHouseSwitched 触发 [loadForHouse] 重载（best-effort）。
class InventoryProvider extends ChangeNotifier {
  final ApiClient _api;
  late final InventoryApi _inventoryApi;

  List<InventorySession> _sessions = [];
  List<InventoryAssignment> _myAssignments = [];
  String? _loadedHouseId;
  bool _loading = false;
  String? _error;

  InventoryProvider(this._api) {
    _inventoryApi = InventoryApi(_api);
  }

  List<InventorySession> get sessions => _sessions;
  List<InventoryAssignment> get myAssignments => _myAssignments;
  bool get loading => _loading;
  String? get error => _error;

  /// 切家后调用：清空并重载（新家庭不残留旧家庭数据）。
  Future<void> loadForHouse(String houseId) async {
    _loadedHouseId = houseId;
    _sessions = [];
    _myAssignments = [];
    _error = null;
    notifyListeners();
    await loadSessions(houseId);
    await loadMyAssignments(houseId);
  }

  Future<void> loadSessions(String houseId, {String? status}) async {
    if (houseId != _loadedHouseId) _loadedHouseId = houseId;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      _sessions = await _inventoryApi.listSessions(houseId, status: status);
    } catch (e) {
      _error = e.toString();
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> loadMyAssignments(String houseId) async {
    if (houseId != _loadedHouseId) _loadedHouseId = houseId;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      _myAssignments = await _inventoryApi.myAssignments(houseId);
    } catch (e) {
      _error = e.toString();
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// 建任务（成功后刷新列表）。
  Future<InventorySession> createSession(
    String houseId, {
    required String spaceId,
    required String title,
    String? dueDate,
    required List<String> assigneeUserIds,
    String? note,
  }) async {
    final session = await _inventoryApi.createSession(
      houseId,
      spaceId: spaceId,
      title: title,
      dueDate: dueDate,
      assigneeUserIds: assigneeUserIds,
      note: note,
    );
    await loadSessions(houseId);
    return session;
  }

  Future<InventorySession> closeSession(String houseId, String sessionId) async {
    final session = await _inventoryApi.closeSession(houseId, sessionId);
    await loadSessions(houseId);
    await loadMyAssignments(houseId);
    return session;
  }

  /// 差异报告（含与同空间上次 closed 对比；首次显示「首次盘点」）。
  Future<InventorySessionDiff> sessionDiff(String houseId, String sessionId) async {
    final data = await _inventoryApi.sessionDiff(houseId, sessionId);
    return InventorySessionDiff.fromJson(data);
  }

  /// 我的分派详情（快照物品清单 + 已检查结果）。
  Future<InventoryAssignmentDetail> assignmentDetail(
      String houseId, String assignmentId) async {
    final data = await _inventoryApi.assignmentDetail(houseId, assignmentId);
    return InventoryAssignmentDetail.fromJson(data);
  }

  /// 勾选三态（成功后刷新我的分派计数）。
  Future<InventoryCheck> check(
    String houseId,
    String assignmentId, {
    required String itemId,
    required String result,
    String? note,
  }) async {
    final check = await _inventoryApi.check(
      houseId,
      assignmentId,
      itemId: itemId,
      result: result,
      note: note,
    );
    await loadMyAssignments(houseId);
    return check;
  }
}
