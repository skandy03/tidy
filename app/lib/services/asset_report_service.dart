import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/models.dart';
import '../utils/money_format.dart';

/// 资产清单 PDF 报告（v1.11.9 改动 2）。
///
/// 口径与「物品总价」详情页一致：只导 [price] 非空的已估值物品。
/// 聚合维度由调用方决定（本页按 house 全量），服务只负责排版成文。
/// 全程本地生成，不上传云。中文字体走 rootBundle 读打包的 Noto Sans SC
/// 子集字节；字体缺失时降级到 pdf 内置 Helvetica（保证不崩，中文可能缺字）。
class AssetReportService {
  static const String _fontAsset = 'assets/fonts/NotoSansSC-Regular.ttf';
  static const String _logoAsset = 'assets/logo_brand.png';

  /// v1.15.3 B2：PDF 封面页眉 24pt logo（资源缺失时降级不画）。
  static Future<pw.ImageProvider?> _loadHeaderLogo() async {
    try {
      final bytes = (await rootBundle.load(_logoAsset)).buffer.asUint8List();
      return pw.MemoryImage(bytes);
    } catch (_) {
      return null;
    }
  }

  /// 生成 PDF 字节。
  ///
  /// [items] 已估值物品（price != null）；[spaces] 用于空间名称查找；
  /// [houseName] 家庭名；[totalValue] 由调用方按同口径算好，避免两处口径漂移。
  Future<Uint8List> build({
    required List<Item> items,
    required List<Space> spaces,
    required String houseName,
    required double totalValue,
  }) async {
    final font = await _loadFont();
    final headerLogo = await _loadHeaderLogo();
    final baseFont = font ?? pw.Font.helvetica();
    final theme = pw.ThemeData.withFont(base: baseFont, bold: baseFont);

    final doc = pw.Document();
    final generatedAt = DateTime.now();
    final dateStr = _fmtDate(generatedAt);

    // ---- 封面 ----
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(40),
      theme: theme,
      build: (ctx) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          if (headerLogo != null) ...[
            pw.Image(headerLogo, width: 24, height: 24),
            pw.SizedBox(height: 12),
          ],
          pw.SizedBox(height: 68),
          pw.Text('资产清单', style: pw.TextStyle(fontSize: 30, font: baseFont)),
          pw.SizedBox(height: 16),
          pw.Text(_safeText(houseName), style: pw.TextStyle(fontSize: 18, font: baseFont)),
          pw.Text('生成日期：$dateStr', style: pw.TextStyle(fontSize: 12, font: baseFont)),
          pw.SizedBox(height: 40),
          pw.Divider(),
          pw.SizedBox(height: 20),
          pw.Text('汇总', style: pw.TextStyle(fontSize: 18, font: baseFont)),
          pw.SizedBox(height: 12),
          pw.Text('总件数：${items.length} 种',
              style: pw.TextStyle(fontSize: 13, font: baseFont)),
          pw.SizedBox(height: 6),
          pw.Text('物品总价：¥${_fmtMoney(totalValue)}',
              style: pw.TextStyle(fontSize: 13, font: baseFont)),
        ],
      ),
    ));

    // ---- 明细表（按分类分组计数）----
    final categoryCounts = <String, int>{};
    for (final it in items) {
      final c = (it.category ?? '').trim().isEmpty ? '未分类' : it.category!.trim();
      categoryCounts[c] = (categoryCounts[c] ?? 0) + 1;
    }

    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      theme: theme,
      build: (ctx) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text('分类分布', style: pw.TextStyle(fontSize: 16, font: baseFont)),
          pw.SizedBox(height: 10),
          pw.Table(
            border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
            columnWidths: {
              0: const pw.FlexColumnWidth(3),
              1: const pw.FlexColumnWidth(1),
            },
            children: [
              pw.TableRow(children: [
                _cell('分类', baseFont, bold: true),
                _cell('件数', baseFont, bold: true),
              ]),
              for (final entry in categoryCounts.entries)
                pw.TableRow(children: [
                  _cell(entry.key, baseFont),
                  _cell('${entry.value}', baseFont),
                ]),
            ],
          ),
        ],
      ),
    ));

    // ---- 明细表分页：每页约 20 行 ----
    const rowsPerPage = 18;
    final spaceNames = <String, String>{
      for (final s in spaces) s.id: s.name,
    };
    for (var start = 0; start < items.length; start += rowsPerPage) {
      final chunk = items.sublist(
          start, (start + rowsPerPage).clamp(0, items.length));
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat.a4,
        orientation: pw.PageOrientation.landscape,
        margin: const pw.EdgeInsets.all(28),
        theme: theme,
        build: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Text('物品明细（第 ${start + 1}–${start + chunk.length} 项）',
                style: pw.TextStyle(fontSize: 14, font: baseFont)),
            pw.SizedBox(height: 8),
            pw.Table(
              border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
              columnWidths: {
                0: const pw.FlexColumnWidth(3),
                1: const pw.FlexColumnWidth(2),
                2: const pw.FlexColumnWidth(2),
                3: const pw.FlexColumnWidth(1),
                4: const pw.FlexColumnWidth(2),
                5: const pw.FlexColumnWidth(2),
                6: const pw.FlexColumnWidth(2),
              },
              children: [
                pw.TableRow(children: [
                  _cell('名称', baseFont, bold: true),
                  _cell('分类', baseFont, bold: true),
                  _cell('空间', baseFont, bold: true),
                  _cell('数量', baseFont, bold: true),
                  _cell('单价', baseFont, bold: true),
                  _cell('小计', baseFont, bold: true),
                  _cell('购买/保修', baseFont, bold: true),
                ]),
                for (final it in chunk)
                  pw.TableRow(children: [
                    _cell(it.name, baseFont),
                    _cell(it.category ?? '-', baseFont),
                    _cell(spaceNames[it.spaceId] ?? '-', baseFont),
                    _cell('${it.quantity}${it.unit}', baseFont),
                    // v1.15.4 W6：未估价不写 ¥0.00（PDF 与页面同一口径）
                    _cell(it.price == null ? '未估价' : '¥${_fmtMoney(it.price!)}', baseFont),
                    _cell(it.price == null
                        ? '未估价'
                        : '¥${_fmtMoney(it.price! * it.quantity)}', baseFont),
                    _cell(_warrantyText(it), baseFont),
                  ]),
              ],
            ),
          ],
        ),
      ));
    }

    if (items.isEmpty) {
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat.a4,
        theme: theme,
        build: (ctx) => pw.Center(
          child: pw.Text('暂无已估值的物品',
              style: pw.TextStyle(fontSize: 16, font: baseFont)),
        ),
      ));
    }

    return doc.save();
  }

  pw.Widget _cell(String text, pw.Font font, {bool bold = false}) => pw.Padding(
        padding: const pw.EdgeInsets.all(4),
        child: pw.Text(
          _safeText(text),
          style: pw.TextStyle(fontSize: 8, font: font, fontWeight: bold ? pw.FontWeight.bold : null),
        ),
      );

  /// 过滤字体子集覆盖不到的字符（emoji / 生僻扩展汉字 / 控制字符），
  /// 统一替换为 '?'，避免 pdf 包对缺字抛异常中断整份报告生成。
  String _safeText(String s) {
    final buf = StringBuffer();
    for (final r in s.runes) {
      if (r == 0x0A || r == 0x09) {
        buf.writeCharCode(r);
      } else if (_isCovered(r)) {
        buf.writeCharCode(r);
      } else {
        buf.write('?');
      }
    }
    return buf.toString();
  }

  bool _isCovered(int r) =>
      (r >= 0x20 && r <= 0x7E) || // ASCII
      (r >= 0xA1 && r <= 0xFF) || // 拉丁补充（¥ · ° 等）
      (r >= 0x2000 && r <= 0x206F) || // 常用标点
      (r >= 0x3000 && r <= 0x303F) || // CJK 标点
      (r >= 0x4E00 && r <= 0x9FA5) || // CJK 基本区（GB2312 一级覆盖常用）
      (r >= 0xFF00 && r <= 0xFFEF); // 全角标点（含 ￥、，、。、（、）等）

  String _warrantyText(Item it) {
    final parts = <String>[];
    if (it.purchaseDate != null) parts.add('购 ${_fmtDate(it.purchaseDate!)}');
    if (it.purchaseDate != null && it.warrantyMonths != null && it.warrantyMonths! > 0) {
      final exp = DateTime(
        it.purchaseDate!.year,
        it.purchaseDate!.month + it.warrantyMonths!,
        it.purchaseDate!.day,
      );
      parts.add('保至 ${_fmtDate(exp)}');
    }
    return parts.isEmpty ? '-' : parts.join('\n');
  }

  String _fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  // v1.13.13 第 7 项：金额统一千分位 + 两位小数（不再把 >=10000 截成整数）
  String _fmtMoney(double v) => formatMoney(v);

  Future<pw.Font?> _loadFont() async {
    try {
      final data = await rootBundle.load(_fontAsset);
      return pw.Font.ttf(data.buffer.asByteData());
    } catch (_) {
      return null;
    }
  }
}
