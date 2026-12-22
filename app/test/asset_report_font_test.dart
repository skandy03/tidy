import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;

/// v1.11.9 改动 2：验证裁剪后的 Noto Sans SC 子集能被 pdf 包正确解析，
/// 且能生成含中文的 PDF 字节（CFF/OpenType 字体兼容性回归）。
void main() {
  test('Noto Sans SC 子集字体可被 pdf 包加载并生成中文 PDF', () async {
    final fontFile = File('assets/fonts/NotoSansSC-Regular.ttf');
    expect(fontFile.existsSync(), isTrue, reason: '字体文件应已打包到 assets/fonts');
    final bytes = fontFile.readAsBytesSync();
    expect(bytes.length, lessThan(2 * 1024 * 1024), reason: '字体体积应 ≤2MB');

    final font = pw.Font.ttf(ByteData.sublistView(bytes));
    final doc = pw.Document();
    doc.addPage(pw.Page(
      theme: pw.ThemeData.withFont(base: font, bold: font),
      build: (_) => pw.Column(children: [
        pw.Text('资产清单 · 物品总价'),
        pw.Text('建议补货 · 家庭 · ¥1234.56'),
      ]),
    ));
    final pdfBytes = await doc.save();
    expect(pdfBytes.length, greaterThan(1000), reason: '应生成有效 PDF');
    expect(pdfBytes.sublist(0, 4), equals([0x25, 0x50, 0x44, 0x46]), reason: 'PDF 头应为 %PDF');
  });
}
