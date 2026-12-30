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
  // v1.13.7 第 8 项：家庭切换代次保护
  int _generation = 0;
  // v1.13.15 G16：会话列表与我的分派各自独立代次——此前共用 _generation，
  // Future.wait 并发加载时后发起的那个会把先发起的结果作废、_error 也互相覆写。
  int _sessionsGeneration = 0;
  int _assignmentsGeneration = 0;
  int get loadGeneration => _generation;

  InventoryProvider(this._api) {
    _inventoryApi = InventoryApi(_api);
  }

  List<InventorySession> get sessions => _sessions;
  List<InventoryAssignment> get myAssignments => _myAssignments;
  bool get loading => _loading;
  String? get error => _error;

  /// v1.15.0 A3（G12）：切换服务器档案时清空旧服务器的盘点缓存。
  void resetForServerSwitch() {
    _generation++;
    _sessionsGeneration++;
    _assignmentsGeneration++;
    _loadedHouseId = null;
    _sessions = [];
    _myAssignments = [];
    _loading = false;
    _error = null;
    notifyListeners();
  }

  /// 切家后调用：清空并重载（新家庭不残留旧家庭数据）。
  Future<void> loadForHouse(String houseId) async {
    // 切家即作废所有在途请求（两条加载链各自作废）
    _generation++;
    _sessionsGeneration++;
    _assignmentsGeneration++;
    _loadedHouseId = houseId;
    _sessions = [];
    _myAssignments = [];
    _error = null;
    notifyListeners();
    await loadSessions(houseId);
    await loadMyAssignments(houseId);
  }

  Future<void> loadSessions(String houseId, {String? status}) async {
    // v1.13.15 G16：独立代次，并发加载时不再被 loadMyAssignments 作废
    final gen = ++_sessionsGeneration;
    _loadedHouseId = houseId;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final list = await _inventoryApi.listSessions(houseId, status: status);
      if (gen != _sessionsGeneration || houseId != _loadedHouseId) return;
      _sessions = list;
    } catch (e) {
      if (gen != _sessionsGeneration || houseId != _loadedHouseId) return;
      _error = e.toString();
    } finally {
      if (gen == _sessionsGeneration && houseId == _loadedHouseId) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> loadMyAssignments(String houseId) async {
    // v1.13.15 G16：独立代次，并发加载时不再作废会话列表结果
    final gen = ++_assignmentsGeneration;
    _loadedHouseId = houseId;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final list = await _inventoryApi.myAssignments(houseId);
      if (gen != _assignmentsGeneration || houseId != _loadedHouseId) return;
      _myAssignments = list;
    } catch (e) {
      if (gen != _assignmentsGeneration || houseId != _loadedHouseId) return;
      _error = e.toString();
    } finally {
      if (gen == _assignmentsGeneration && houseId == _loadedHouseId) {
        _loading = false;
        notifyListeners();
      }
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
