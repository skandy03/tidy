import '../models/models.dart';
import 'api_client.dart';

/// v1.11.0 S2：借出归还 API（服务端 routers/loans.py）。
///
/// 端点一律 `/api/houses/{house_id}/loans...`（v7 C6：house_id 入路径，
/// 服务端 require_house_role 裁决；权限矩阵不靠客户端隐藏入口）。
class LoansApi {
  final ApiClient client;
  LoansApi(this.client);

  /// 借出：borrowerUserId（家庭成员）与 borrowerName（外部借用人仅填名字）二选一。
  /// tracking_mode=serial 时服务端强制 quantity=1。
  Future<ItemLoan> create(
    String houseId, {
    required String itemId,
    String? borrowerUserId,
    String? borrowerName,
    int quantity = 1,
    String? dueDate,
    String? note,
  }) async {
    final data = await client.post('/api/houses/$houseId/loans', {
      'item_id': itemId,
      if (borrowerUserId != null && borrowerUserId.isNotEmpty)
        'borrower_user_id': borrowerUserId,
      if (borrowerName != null && borrowerName.isNotEmpty)
        'borrower_name': borrowerName,
      'quantity': quantity,
      if (dueDate != null && dueDate.isNotEmpty) 'due_date': dueDate,
      if (note != null && note.isNotEmpty) 'note': note,
    });
    return ItemLoan.fromJson(Map<String, dynamic>.from(data));
  }

  /// 列表。status: active / returned / cancelled；mine=我的借出；overdue=逾期未还。
  Future<List<ItemLoan>> list(
    String houseId, {
    String? status,
    bool mine = false,
    bool overdue = false,
  }) async {
    final query = <String, String>{
      if (status != null && status.isNotEmpty) 'status': status,
      if (mine) 'mine': 'true',
      if (overdue) 'overdue': 'true',
      'tz_offset_minutes': '${DateTime.now().timeZoneOffset.inMinutes}',
    };
    final data = await client.get('/api/houses/$houseId/loans', query);
    return (data as List)
        .map((e) => ItemLoan.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  /// 详情（loan + 逐行 lines + 事件流水 events）。
  /// C1 先返回原始 Map，C2 建模 LoanDetailOut。
  Future<Map<String, dynamic>> detail(String houseId, String loanId) async {
    final data = await client.get('/api/houses/$houseId/loans/$loanId');
    return Map<String, dynamic>.from(data);
  }

  /// 按 line_id 逐行归还（v7 C8：qty 型混合结果按结果拆行）。
  /// result: returned / damaged / lost。
  Future<Map<String, dynamic>> returnLine(
    String houseId,
    String loanId, {
    required String lineId,
    int quantity = 1,
    required String result,
    String? note,
  }) async {
    final data = await client.post(
        '/api/houses/$houseId/loans/$loanId/return', {
      'line_id': lineId,
      'quantity': quantity,
      'result': result,
      if (note != null && note.isNotEmpty) 'note': note,
    });
    return Map<String, dynamic>.from(data);
  }

  /// 延期。
  Future<ItemLoan> extend(
    String houseId,
    String loanId, {
    required String dueDate,
    String? note,
  }) async {
    final data = await client.post('/api/houses/$houseId/loans/$loanId/extend', {
      'due_date': dueDate,
      if (note != null && note.isNotEmpty) 'note': note,
      'tz_offset_minutes': DateTime.now().timeZoneOffset.inMinutes,
    });
    return ItemLoan.fromJson(Map<String, dynamic>.from(data));
  }

  /// 未归还前取消。
  Future<ItemLoan> cancel(
    String houseId,
    String loanId, {
    String? note,
  }) async {
    final data = await client.post(
        '/api/houses/$houseId/loans/$loanId/cancel', {
      if (note != null && note.isNotEmpty) 'note': note,
    });
    return ItemLoan.fromJson(Map<String, dynamic>.from(data));
  }
}
