import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/services/import_export_service.dart';

/// v1.13.9 第 9 项：CSV 公式注入转义（导出前置单引号、导入剥离还原原文）。
void main() {
  test('导出：以 = + - @ 或制表符/回车开头的单元格前置单引号', () {
    expect(escapeCsvFormulaCell('=HYPERLINK("http://x","y")'),
        '\'=HYPERLINK("http://x","y")');
    expect(escapeCsvFormulaCell('+1+2'), "'+1+2");
    expect(escapeCsvFormulaCell('-2'), "'-2");
    expect(escapeCsvFormulaCell('@SUM(A1)'), "'@SUM(A1)");
    expect(escapeCsvFormulaCell('\t=1'), "'\t=1");
    expect(escapeCsvFormulaCell('\r=1'), "'\r=1");
  });

  test('导出：普通文本与空串原样输出', () {
    expect(escapeCsvFormulaCell('牛奶'), '牛奶');
    expect(escapeCsvFormulaCell(''), '');
    expect(escapeCsvFormulaCell("'已有单引号"), "'已有单引号");
    expect(escapeCsvFormulaCell('a=b'), 'a=b');
  });

  test('导入：命中转义前缀才剥离，往返物品名保持原文', () {
    const names = [
      '=HYPERLINK("http://x","y")',
      '+1+2',
      '-2',
      '@SUM(A1)',
      '\t=1',
      '普通名称',
      "'不是公式",
    ];
    for (final n in names) {
      expect(unescapeCsvFormulaCell(escapeCsvFormulaCell(n)), n, reason: '往返：$n');
    }
    // 仅前导单引号、后面不是公式前缀 → 不剥离
    expect(unescapeCsvFormulaCell("'hello"), "'hello");
    expect(unescapeCsvFormulaCell("'"), "'");
    expect(isCsvFormulaEscaped("'=x"), isTrue);
    expect(isCsvFormulaEscaped("'x"), isFalse);
  });
}
