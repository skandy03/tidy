import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../api/loans_api.dart';
import '../models/models.dart';

/// v1.11.0 S2：借出归还 Provider。
///
/// 持有当前家庭的借出主单列表；切家由
/// HouseProvider.onHouseSwitched 触发 [loadForHouse] 重载（best-effort）。
///
/// 数量口径（v7 C1）：借出/归还不改 items.quantity，也不写 quantity_logs；
/// 「可用量」由服务端实时算（quantity − 未归还借出量），客户端不自行推导。
class LoanProvider extends ChangeNotifier {
  final ApiClient _api;
  late final LoansApi _loansApi;

  List<ItemLoan> _loans = [];
  String? _loadedHouseId;
  bool _loading = false;
  String? _error;
  // v1.13.7 第 8 项：家庭切换代次保护
  int _generation = 0;
  int get loadGeneration => _generation;

  LoanProvider(this._api) {
    _loansApi = LoansApi(_api);
  }

  List<ItemLoan> get loans => _loans;
  bool get loading => _loading;
  String? get error => _error;

  /// 当前家庭「借出中」笔数（进度页角标 / 入口卡副标题用）。
  int get activeCount => _loans.where((l) => l.isActive).length;

  /// v1.15.0 A3（G12）：切换服务器档案时清空旧服务器的借出缓存。
  void resetForServerSwitch() {
    _generation++;
    _loadedHouseId = null;
    _loans = [];
    _loading = false;
    _error = null;
    notifyListeners();
  }

  /// 切家后调用：清空并重载（新家庭不残留旧家庭数据）。
  Future<void> loadForHouse(String houseId) async {
    _generation++; // 切家即作废所有在途请求
    _loadedHouseId = houseId;
    _loans = [];
    _error = null;
    notifyListeners();
    await loadLoans(houseId);
  }

  Future<void> loadLoans(String houseId,
      {String? status, bool mine = false, bool overdue = false}) async {
    final gen = ++_generation;
    _loadedHouseId = houseId;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final loanList = await _loansApi.list(houseId,
          status: status, mine: mine, overdue: overdue);
      // v1.13.7 第 8 项：旧家庭响应晚到 → 直接丢弃，不写字段不 notify
      if (gen != _generation || houseId != _loadedHouseId) return;
      _loans = loanList;
    } catch (e) {
      if (gen != _generation || houseId != _loadedHouseId) return;
      _error = e.toString();
    } finally {
      if (gen == _generation && houseId == _loadedHouseId) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  Future<ItemLoan> create(
    String houseId, {
    required String itemId,
    String? borrowerUserId,
    String? borrowerName,
    int quantity = 1,
    String? dueDate,
    String? note,
  }) async {
    final loan = await _loansApi.create(
      houseId,
      itemId: itemId,
      borrowerUserId: borrowerUserId,
      borrowerName: borrowerName,
      quantity: quantity,
      dueDate: dueDate,
      note: note,
    );
    await loadLoans(houseId);
    return loan;
  }

  Future<void> returnLine(
    String houseId,
    String loanId, {
    required String lineId,
    int quantity = 1,
    required String result,
    String? note,
  }) async {
    await _loansApi.returnLine(houseId, loanId,
        lineId: lineId, quantity: quantity, result: result, note: note);
    await loadLoans(houseId);
  }

  Future<ItemLoan> extend(
    String houseId,
    String loanId, {
    required String dueDate,
    String? note,
  }) async {
    final loan = await _loansApi.extend(houseId, loanId,
        dueDate: dueDate, note: note);
    await loadLoans(houseId);
    return loan;
  }

  Future<ItemLoan> cancel(String houseId, String loanId, {String? note}) async {
    final loan = await _loansApi.cancel(houseId, loanId, note: note);
    await loadLoans(houseId);
    return loan;
  }
}
