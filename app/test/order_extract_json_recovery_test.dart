// v1.13.14 第 8 项（P2，§3-F F5）：订单 AI JSON 容错解析。
//
// 旧实现从第一个 `[` 截到最后一个 `]`：说明文字里带 `[注]`、数组尾多一个逗号、
// 尾部多一段引用，整张订单就全丢；列映射还允许两列同角色（indexOf 只取第一列）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:tidy/services/order_extract_service.dart';

void main() {
  test('说明文字含 [注] 不再吞掉真数组', () {
    final svc = OrderExtractService();
    const content = '说明[注]：以下为识别结果\n'
        '[{"name": "抽纸", "quantity": 2, "price": 12.9}]';
    final items = svc.parseDraftItems(content);
    expect(items.length, 1);
    expect(items.first.name, '抽纸');
    expect(items.first.quantity, 2);
  });

  test('数组尾逗号可解析', () {
    final svc = OrderExtractService();
    const content = '[{"name": "抽纸", "quantity": 2,},]';
    final items = svc.parseDraftItems(content);
    expect(items.single.name, '抽纸');
  });

  test('数组后跟尾随引用/文字仍可解析', () {
    final svc = OrderExtractService();
    const content = '[{"name": "洗衣液", "quantity": 1}] 以上，引用自"订单详情"';
    final items = svc.parseDraftItems(content);
    expect(items.single.name, '洗衣液');
  });

  test('字符串里的方括号不参与配平', () {
    final svc = OrderExtractService();
    const content = '[{"name": "[特价]抽纸", "quantity": 2}]';
    final items = svc.parseDraftItems(content);
    expect(items.single.name, '[特价]抽纸');
  });

  test('部分行失败：保住能解析的行，并记录失败行号', () {
    final svc = OrderExtractService();
    const content = '[{"name": "抽纸", "quantity": 1}, {"name":}, {"name": "垃圾袋", "quantity": 3}]';
    final r = svc.parseDraftItemsDetailed(content);
    expect(r.items.map((e) => e.name).toList(), ['抽纸', '垃圾袋']);
    expect(r.droppedRows, [1]);
    expect(r.totalRows, 3);
  });

  test('缺少品名的行计入失败行，不静默丢', () {
    final svc = OrderExtractService();
    final r = svc.parseDraftItemsDetailed(
      '[{"name": "抽纸", "quantity": 1}, {"name": "  ", "quantity": 2}]',
    );
    expect(r.items.length, 1);
    expect(r.droppedRows, [1]);
  });

  test('<think> 清理与代码块剥离仍生效', () {
    final svc = OrderExtractService();
    const content = '<think>先想想[注]</think>\n```json\n'
        '[{"name": "牙膏", "quantity": 2}]\n```\n以上';
    final items = svc.parseDraftItems(content);
    expect(items.single.name, '牙膏');
  });

  test('完全没有数组时仍抛异常', () {
    final svc = OrderExtractService();
    expect(() => svc.parseDraftItems('抱歉，这张图看不清'),
        throwsA(isA<OrderExtractException>()));
  });

  test('M5 连续坏行（语法破坏打捞路径）行号唯一递增', () {
    final svc = OrderExtractService();
    const content = '['
        '{"name": "抽纸", "quantity": 1},'
        '{"name":},'
        '{"price":},'
        '{"name": "垃圾袋", "quantity": 3}'
        ']';
    final r = svc.parseDraftItemsDetailed(content);
    expect(r.items.map((e) => e.name).toList(), ['抽纸', '垃圾袋']);
    expect(r.droppedRows, [1, 2]);
    expect(r.totalRows, 4);
  });

  test('M5 连续空名行（正常解析路径）行号唯一递增', () {
    final svc = OrderExtractService();
    final r = svc.parseDraftItemsDetailed(
      '[{"name": "", "quantity": 1}, {"name": "  "}, {"name": "抽纸", "quantity": 2}]',
    );
    expect(r.items.map((e) => e.name).toList(), ['抽纸']);
    expect(r.droppedRows, [0, 1]);
  });

  test('G15 同订单缺 line_no 的多件商品不得共键被丢行', () {
    final svc = OrderExtractService();
    const content = '['
        '{"name": "抽纸", "order_no": "A100", "quantity": 2},'
        '{"name": "洗衣液", "order_no": "A100", "quantity": 1},'
        '{"name": "垃圾袋", "order_no": "A100", "quantity": 3}'
        ']';
    final r = svc.parseDraftItemsDetailed(content);
    expect(r.items.map((e) => e.name).toList(), ['抽纸', '洗衣液', '垃圾袋']);
    expect(r.droppedRows, isEmpty);
  });

  test('G15 有 line_no 时去重语义不变（同订单同行只留一条）', () {
    final svc = OrderExtractService();
    const content = '['
        '{"name": "抽纸", "order_no": "A100", "line_no": 1, "quantity": 2},'
        '{"name": "抽纸", "order_no": "A100", "line_no": 1, "quantity": 2},'
        '{"name": "洗衣液", "order_no": "A100", "line_no": 2, "quantity": 1}'
        ']';
    final r = svc.parseDraftItemsDetailed(content);
    expect(r.items.map((e) => e.name).toList(), ['抽纸', '洗衣液']);
  });

  test('G15 无 order_no 时仍不参与去重', () {
    final svc = OrderExtractService();
    const content = '[{"name": "抽纸", "quantity": 1}, {"name": "抽纸", "quantity": 2}]';
    final r = svc.parseDraftItemsDetailed(content);
    expect(r.items.length, 2);
  });

  test('列映射：所有角色一列只许一个（不再只有品名去重）', () {
    final src = File('lib/pages/add/order_csv_mapping_page.dart').readAsStringSync();
    expect(src, contains('if (role != _FieldRole.ignore)'));
    expect(src, contains('_roles[i] = _FieldRole.ignore;'));
    expect(src, isNot(contains('if (role == _FieldRole.name) {')));
  });

  test('失败行清单透出到导入页（不静默丢行）', () {
    final svc = File('lib/services/order_extract_service.dart')
        .readAsStringSync();
    expect(svc, contains('Future<OrderParseResult> extractFromImage('));
    expect(svc, contains('lastResult = parseDraftItemsDetailed(content);'));

    final page =
        File('lib/pages/add/order_import_page.dart').readAsStringSync();
    expect(page, contains('final droppedRows = <String>[];'));
    expect(page, contains('for (final row in result.droppedRows)'));
    expect(page, contains('行未解析成功'));
    expect(page, contains('第\${i + 1}张第\${row + 1}行'));
  });
}
