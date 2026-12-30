import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/domain/ai_prefill_snapshot.dart';

void main() {
  test('v1.15.0 R17：标签编解码往返（标签内含逗号/分号也不串位）', () {
    const tags = ['易碎, 轻拿', 'a;b', '带空格 的'];
    final raw = encodeAiPrefillTags(tags);
    expect(decodeAiPrefillTags(raw), tags);
  });

  test('空串解码为空集合（旧快照缺键宽容处理）', () {
    expect(decodeAiPrefillTags(''), isEmpty);
    expect(decodeAiPrefillAttrs(''), isEmpty);
  });

  test('标签编解码：空标签项被丢弃', () {
    expect(decodeAiPrefillTags('a\u0001\u0001b'), ['a', 'b']);
  });

  test('动态属性 JSON 往返（中文键值）', () {
    const attrs = {'品牌': '无印良品', '型号': 'MJ-CTB1'};
    final raw = encodeAiPrefillAttrs(attrs);
    expect(decodeAiPrefillAttrs(raw), attrs);
  });

  test('动态属性坏快照（非法 JSON / 非 Map）回落为空，不抛异常', () {
    expect(decodeAiPrefillAttrs('{oops'), isEmpty);
    expect(decodeAiPrefillAttrs('[1,2]'), isEmpty);
  });

  test('v1.15.0 R17 源码守卫：快照 13 字段 + 字段级还原 + 二次预填先撤销', () {
    final src =
        File('lib/pages/add/form_sections/ai_prefill.dart').readAsStringSync();
    for (final key in [
      "'name'",
      "'quantity'",
      "'unit'",
      "'price'",
      "'totalPrice'",
      "'note'",
      "'category'",
      "'categoryId'",
      "'space'",
      "'subcategoryId'",
      "'tags'",
      "'customAttributes'",
      "'image'",
    ]) {
      expect(src.contains(key), isTrue, reason: '快照缺字段 $key');
    }
    expect(src.contains('void _restoreAiPrefill('), isTrue);
    expect(src.contains('void _beginAiPrefill()'), isTrue);
    expect(src.contains('if (_aiPrefillBefore != null)'), isTrue);
    expect(src.contains('onPressed: () => _restoreAiPrefill(before)'), isTrue);
    expect(src.contains('_localPickedFile = null;'), isTrue);
  });

  test('v1.15.0 R17 源码守卫：三种来源分别标注 扫码 / AI 视觉 / AI 聊天', () {
    final src =
        File('lib/pages/add/form_sections/ai_prefill.dart').readAsStringSync();
    expect(src.contains("'扫码'"), isTrue);
    expect(src.contains("'AI 视觉'"), isTrue);
    expect(src.contains("'AI 聊天'"), isTrue);
    expect(RegExp(r"_beginAiPrefill\(\);").allMatches(src).length >= 3, isTrue);
  });

  test('v1.15.0 R18 源码守卫：权限原因走结构化异常，不再靠中文 contains 判定', () {
    final printer =
        File('lib/services/thermal_printer_service.dart').readAsStringSync();
    expect(printer.contains('class ThermalPermissionDenied'), isTrue);
    expect(printer.contains('static const ThermalPermissionDenied permissionDenied'),
        isTrue);
    expect(printer.contains('throw permissionDenied;'), isTrue);

    final sheet =
        File('lib/widgets/thermal_pairing_sheet.dart').readAsStringSync();
    expect(sheet.contains('e is ThermalPermissionDenied'), isTrue);
    expect(RegExp(r"\.contains\('权限'\)").hasMatch(sheet), isFalse);
    expect(sheet.contains("Text('重试')"), isTrue);
    expect(sheet.contains('前往系统设置开启蓝牙权限'), isTrue);
    expect(sheet.contains('_errorNeedsPermission'), isTrue);
  });

  test('v1.15.0 R19 源码守卫：打印阶段逐张进度回调 + 独立进度条', () {
    final printer =
        File('lib/services/thermal_printer_service.dart').readAsStringSync();
    expect(printer.contains('void Function(int processed)? onProgress'), isTrue);
    expect(printer.contains('onProgress?.call(printed + failed);'), isTrue);

    final center =
        File('lib/pages/qr/qr_print_center_page.dart').readAsStringSync();
    expect(center.contains("label: '正在打印'"), isTrue);
    expect(center.contains('onProgress: printProgress.update'), isTrue);
  });
}
