import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/domain/item_quantity.dart';
import 'package:tidy/models/models.dart';

ItemLoan _loan(
  String id,
  String itemId,
  int quantity, {
  int returned = 0,
  String status = 'active',
}) {
  return ItemLoan(
    id: id,
    houseId: 'h1',
    itemId: itemId,
    borrowerNameSnapshot: '小明',
    quantity: quantity,
    returnedQuantity: returned,
    loanedAt: DateTime(2026, 1, 1),
    loanedBy: 'me',
    status: status,
  );
}

void main() {
  test('v1.15.0 V1：总计 - 借出中 = 可用', () {
    final t = itemQuantityTriple(
      total: 5,
      loans: [_loan('l1', 'i1', 2), _loan('l2', 'i1', 1)],
      itemId: 'i1',
    );
    expect(t.total, 5);
    expect(t.borrowed, 3);
    expect(t.available, 2);
    expect(t.hasBorrowed, isTrue);
  });

  test('已归还 / 已取消的单不计入，别的物品不计入', () {
    final t = itemQuantityTriple(
      total: 4,
      loans: [
        _loan('l1', 'i1', 2, status: 'returned'),
        _loan('l2', 'i1', 3, status: 'cancelled'),
        _loan('l3', 'i2', 3),
      ],
      itemId: 'i1',
    );
    expect(t.borrowed, 0);
    expect(t.available, 4);
    expect(t.hasBorrowed, isFalse);
  });

  test('部分归还按 remaining 计', () {
    final t = itemQuantityTriple(
      total: 3,
      loans: [_loan('l1', 'i1', 3, returned: 1)],
      itemId: 'i1',
    );
    expect(t.borrowed, 2);
    expect(t.available, 1);
  });

  test('借出模块关闭（loans 为空）→ 借出 0、可用 = 总计', () {
    final t = itemQuantityTriple(total: 6, loans: const [], itemId: 'i1');
    expect(t.borrowed, 0);
    expect(t.available, 6);
  });

  test('数据不一致（借出 > 总计）可用兜底 0', () {
    final t = itemQuantityTriple(
      total: 1,
      loans: [_loan('l1', 'i1', 5)],
      itemId: 'i1',
    );
    expect(t.available, 0);
    expect(t.borrowed, 5);
  });

  test('源码守卫：详情页三元行 + 借出跳转 + 保存 SnackBar 带「前 → 后」', () {
    final detail = File('lib/pages/item/detail_sections/summary_sections.dart')
        .readAsStringSync();
    expect(detail.contains('itemQuantityTriple('), isTrue);
    expect(detail.contains('_buildQuantityTripleRow()'), isTrue);
    expect(detail.contains('LoanListPage()'), isTrue);
    expect(detail.contains('借出 \${triple.borrowed} 件'), isTrue);
    expect(detail.contains('数量合计：总计'), isTrue);

    final save =
        File('lib/pages/item/detail_sections/save_flow.dart').readAsStringSync();
    expect(save.contains('qtyChanged'), isTrue);
    expect(save.contains('数量 \${widget.item.quantity} → \$newQuantity'), isTrue);
  });

  test('v1.15.0 V2 源码守卫：借出摘要行 + 输入阶段拦截超可用量 + 归还三元摘要', () {
    final sheet =
        File('lib/pages/loan/loan_create_sheet.dart').readAsStringSync();
    expect(sheet.contains("'借出摘要'"), isTrue);
    expect(sheet.contains("'借出后可用'"), isTrue);
    expect(sheet.contains("'借用人'"), isTrue);
    expect(sheet.contains("'预计归还'"), isTrue);
    expect(sheet.contains('最多可借'), isTrue);
    expect(sheet.contains('triple.available'), isTrue);

    final detail =
        File('lib/pages/loan/loan_detail_page.dart').readAsStringSync();
    expect(detail.contains('_dlgSummaryRow('), isTrue);
    expect(detail.contains("'本次归还'"), isTrue);
    expect(detail.contains("'尚未归还'"), isTrue);
    expect(detail.contains("'归还后可用'"), isTrue);
    expect(detail.contains('q <= 1 ? null'), isTrue);
    expect(detail.contains('value > remaining ? remaining : value'), isTrue);
  });
}
