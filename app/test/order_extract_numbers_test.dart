import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:tidy/services/order_extract_service.dart';

/// v1.13.12 第 12 项（F5）：订单提取数值解析修整。
void main() {
  group('parseInt / parseDouble 严格数值提取', () {
    test('负号不被吞：-2 / -12.9 保留符号', () {
      expect(OrderExtractService.parseInt('-2'), -2);
      expect(OrderExtractService.parseDouble('-12.9'), -12.9);
      expect(OrderExtractService.parseDouble('-12.9元'), -12.9);
    });

    test('小数不放大：1.5 得 1.5；整数位不吞小数点', () {
      expect(OrderExtractService.parseDouble('1.5'), 1.5);
      expect(OrderExtractService.parseDouble('12.90'), 12.9);
      expect(OrderExtractService.parseInt('1.5'), isNull,
          reason: '数量必须是整数，1.5 不能截成 15 也不能当 1');
      expect(OrderExtractService.parseInt('3'), 3);
    });

    test('科学计数法：1e3 得 1000', () {
      expect(OrderExtractService.parseDouble('1e3'), 1000.0);
      expect(OrderExtractService.parseDouble('1.5E2'), 150.0);
      expect(OrderExtractService.parseInt('1e3'), 1000);
    });

    test('日期串不被当成数量', () {
      expect(OrderExtractService.parseInt('2026-01-02'), isNull);
      expect(OrderExtractService.parseDouble('2026-01-02'), isNull);
      expect(OrderExtractService.parseInt('2026/1/2'), isNull);
      expect(OrderExtractService.parseInt('2026年1月2日'), isNull);
    });

    test('带货币符号/单位/千分位仍取到数值', () {
      expect(OrderExtractService.parseDouble('¥12.90'), 12.9);
      expect(OrderExtractService.parseDouble('1,234.50'), 1234.5);
      expect(OrderExtractService.parseInt('3 件'), 3);
    });

    test('非数字与空值一律 null（NaN/Infinity 也拒绝）', () {
      expect(OrderExtractService.parseInt('abc'), isNull);
      expect(OrderExtractService.parseDouble('abc'), isNull);
      expect(OrderExtractService.parseInt(''), isNull);
      expect(OrderExtractService.parseDouble(''), isNull);
      expect(OrderExtractService.parseInt(null), isNull);
      expect(OrderExtractService.parseDouble(null), isNull);
      expect(OrderExtractService.parseDouble('NaN'), isNull);
      expect(OrderExtractService.parseDouble('Infinity'), isNull);
    });

    test('数值类型直接透传', () {
      expect(OrderExtractService.parseInt(3), 3);
      expect(OrderExtractService.parseInt(3.0), 3);
      expect(OrderExtractService.parseDouble(12), 12.0);
      expect(OrderExtractService.parseInt(double.nan), isNull);
    });
  });

  group('parseDraftItems 过滤与去重', () {
    test('退款/退货行不入库（不取绝对值），正常行保留', () {
      final svc = OrderExtractService();
      final items = svc.parseDraftItems(jsonEncode([
        {'name': '抽纸', 'quantity': 3, 'price': 12.9, 'purchase_date': '2026-11-20'},
        {'name': '退货-洗衣液', 'quantity': -2, 'price': -12.9},
        {'name': '退款-垃圾袋', 'quantity': 1, 'price': 9.9, 'type': 'refund'},
        {'name': '退货-洗手液', 'quantity': 1, 'price': 5, 'type': '退货'},
        {'name': '退货-毛巾', 'quantity': 1, 'price': -8, 'type': 'return'},
      ]));
      expect(items.map((e) => e.name).toList(), ['抽纸']);
      expect(items.single.quantity, 3);
      expect(items.single.price, 12.9);
      expect(items.single.purchaseDate, '2026-11-20');
      svc.close();
    });

    test('批内以订单号 + 行号去重，不同行号/不同订单保留', () {
      final svc = OrderExtractService();
      final items = svc.parseDraftItems(jsonEncode([
        {'name': '牛奶', 'quantity': 1, 'price': 9.9, 'order_no': 'A1', 'line_no': 1},
        {'name': '牛奶', 'quantity': 1, 'price': 9.9, 'order_no': 'A1', 'line_no': 1},
        {'name': '牛奶', 'quantity': 2, 'price': 9.9, 'order_no': 'A1', 'line_no': 2},
        {'name': '牛奶', 'quantity': 1, 'price': 9.9, 'order_no': 'B2', 'line_no': 1},
        // 没有订单号的行不参与去重（避免不同订单同一行号被误合并）
        {'name': '面包', 'quantity': 1, 'price': 8.0},
        {'name': '面包', 'quantity': 1, 'price': 8.0},
      ]));
      expect(items.length, 5);
      expect(items.map((e) => e.quantity).toList(), [1, 2, 1, 1, 1]);
      svc.close();
    });

    test('只有总价时单价为 null，不拿总价冒充单价', () {
      final svc = OrderExtractService();
      final items = svc.parseDraftItems(jsonEncode([
        {'name': '抽纸', 'quantity': 3, 'total': 38.7},
        {'name': '洗手液', 'quantity': 2, 'price': 19.9, 'total': 39.8},
      ]));
      expect(items[0].price, isNull);
      expect(items[0].quantity, 3);
      expect(items[1].price, 19.9);
      svc.close();
    });

    test('数量写成 1.5 时视为不完整行（不放大成 15）', () {
      final svc = OrderExtractService();
      final items = svc.parseDraftItems(jsonEncode([
        {'name': '散装米', 'quantity': '1.5', 'price': '4.8'},
      ]));
      expect(items.single.quantity, isNull);
      expect(items.single.isComplete, isFalse);
      expect(items.single.price, 4.8);
      svc.close();
    });

    test('parseDraftItemsDetailed：退款行不计入失败行（v1.13.14 第 8 项）', () {
      final svc = OrderExtractService();
      final r = svc.parseDraftItemsDetailed(jsonEncode([
        {'name': '抽纸', 'quantity': 3},
        {'name': '退货-洗衣液', 'quantity': -2, 'type': 'return'},
      ]));
      expect(r.items.length, 1);
      expect(r.droppedRows, isEmpty);
      expect(r.totalRows, 1);
      svc.close();
    });
  });
}
