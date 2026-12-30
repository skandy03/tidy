import '../models/models.dart';

/// v1.15.0 V1：物品数量三元关系（总计 / 可用 / 借出中）。
///
/// 口径与服务端 `server/app/routers/loans.py` 建借出校验一致：
/// - 借出中 = 该物品全部 active 借出单的 `remaining` 之和；
/// - 可用 = 总计 - 借出中（负值兜底为 0，数据不一致时只展示不报错）。
/// 纯函数、纯呈现层，不改 schema。
class ItemQuantityTriple {
  final int total;
  final int available;
  final int borrowed;

  const ItemQuantityTriple({
    required this.total,
    required this.available,
    required this.borrowed,
  });

  bool get hasBorrowed => borrowed > 0;
}

/// 该物品当前借出中的件数（active 借出单剩余量之和）。
int borrowedQuantityForItem(Iterable<ItemLoan> loans, String itemId) {
  var used = 0;
  for (final loan in loans) {
    if (loan.itemId == itemId && loan.isActive) {
      used += loan.remaining;
    }
  }
  return used;
}

/// 汇总三元关系；[loans] 传空列表时借出中恒为 0（借出模块关闭口径）。
ItemQuantityTriple itemQuantityTriple({
  required int total,
  required Iterable<ItemLoan> loans,
  required String itemId,
}) {
  final borrowed = borrowedQuantityForItem(loans, itemId);
  final available = total - borrowed;
  return ItemQuantityTriple(
    total: total,
    available: available < 0 ? 0 : available,
    borrowed: borrowed,
  );
}
