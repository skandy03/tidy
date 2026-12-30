import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../models/models.dart';
import '../utils/money_format.dart';

/// v1.12.0 只读清单快照（纯客户端，不碰服务端、不含附件/PII/内部路径）。
///
/// 口径：列出范围内全部物品（未估值也列，估值列留空 `—`）；合计金额仅累加 price 非空。
/// 文件首行固定标注「只读快照 · 非实时数据」。
class SnapshotReportService {
  static const String snapshotHint = '只读快照 · 非实时数据';
  static const String _fontAsset = 'assets/fonts/NotoSansSC-Regular.ttf';
  static const String _logoAsset = 'assets/logo_brand.png';

  /// v1.15.3 B2：PDF 页眉 24pt logo（资源缺失时降级不画，不影响导出）。
  static Future<pw.ImageProvider?> _loadHeaderLogo() async {
    try {
      final bytes = (await rootBundle.load(_logoAsset)).buffer.asUint8List();
      return pw.MemoryImage(bytes);
    } catch (_) {
      return null;
    }
  }

  /// 收集子树空间 id（含根）。spaces 为当前家庭的完整空间列表。
  static Set<String> subtreeSpaceIds(List<Space> spaces, String rootId) {
    final result = <String>{};
    if (rootId.isEmpty || !spaces.any((s) => s.id == rootId)) return result;
    final children = <String, List<String>>{};
    for (final s in spaces) {
      final parent = s.parentId;
      if (parent != null && parent.isNotEmpty) {
        children.putIfAbsent(parent, () => []).add(s.id);
      }
    }
    final queue = <String>[rootId];
    while (queue.isNotEmpty) {
      final id = queue.removeLast();
      if (!result.add(id)) continue;
      final kids = children[id];
      if (kids != null) queue.addAll(kids);
    }
    return result;
  }

  /// 全家庭（spaceId==null）返回全部；单空间只含该空间及全部后代子树。
  static List<Item> itemsInScope({
    required List<Space> spaces,
    required List<Item> items,
    String? spaceId,
  }) {
    if (spaceId == null || spaceId.isEmpty) return List<Item>.from(items);
    final allowed = subtreeSpaceIds(spaces, spaceId);
    return items.where((e) => allowed.contains(e.spaceId)).toList();
  }

  /// 合计仅累加已估值物品（price 非空）；price 为 0 计 0，未估值不计。
  static double totalValue(List<Item> items) => items
      .where((e) => e.price != null)
      .fold(0.0, (s, e) => s + e.price! * e.quantity);

  static String _fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  // v1.13.13 第 7 项：金额统一千分位 + 两位小数（不再把 >=10000 截成整数）
  static String _fmtMoney(double v) => formatMoney(v);

  /// 纯文本快照（每行固定排序：空间名 → 物品名）。
  static String buildText({
    required String scopeLabel,
    required List<Space> spaces,
    required List<Item> items,
    DateTime? now,
  }) {
    final dt = now ?? DateTime.now();
    final scoped = _sorted(items, spaces);
    final spaceNames = {for (final s in spaces) s.id: s.name};
    final buf = StringBuffer()
      ..writeln('只读快照 · 导出于 ${_fmtDate(dt)} · 非实时数据')
      ..writeln('范围：$scopeLabel')
      ..writeln('共 ${scoped.length} 件物品 · 合计估值 ¥${_fmtMoney(totalValue(scoped))}（仅累加已估值物品）')
      ..writeln('----------------------------------------');
    var idx = 1;
    for (final it in scoped) {
      final category = (it.category ?? '').trim().isEmpty ? '未分类' : it.category!.trim();
      final location = spaceNames[it.spaceId] ?? '未知空间';
      final price = it.price == null ? '—' : '¥${_fmtMoney(it.price!)}';
      final note = (it.note ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
      final noteClipped = note.length > 60 ? '${note.substring(0, 60)}…' : note;
      buf.writeln('${idx++}. ${it.name} | $category | $location | ${it.quantity}${it.unit} | $price | $noteClipped');
    }
    return buf.toString();
  }

  /// PDF 快照：A4 横向明细表，18 行/页；不含附件/标签/条码/PII。
  Future<Uint8List> buildPdf({
    required String scopeLabel,
    required List<Space> spaces,
    required List<Item> items,
    DateTime? now,
  }) async {
    final font = await _loadFont();
    final baseFont = font ?? pw.Font.helvetica();
    final theme = pw.ThemeData.withFont(base: baseFont, bold: baseFont);
    final dt = now ?? DateTime.now();
    final scoped = _sorted(items, spaces);
    final spaceNames = {for (final s in spaces) s.id: s.name};
    final doc = pw.Document();
    final headerLogo = await _loadHeaderLogo();

    const rowsPerPage = 18;
    if (scoped.isEmpty) {
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat.a4,
        theme: theme,
        build: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            if (headerLogo != null) ...[
              pw.Row(
                children: [
                  pw.Image(headerLogo, width: 24, height: 24),
                  pw.SizedBox(width: 8),
                  pw.Text('简物 Tidy', style: pw.TextStyle(fontSize: 12, font: baseFont)),
                ],
              ),
              pw.SizedBox(height: 8),
            ],
            pw.Text('只读快照', style: pw.TextStyle(fontSize: 22, font: baseFont)),
            pw.SizedBox(height: 8),
            pw.Text('导出于 ${_fmtDate(dt)} · 非实时数据', style: pw.TextStyle(fontSize: 11, font: baseFont)),
            pw.SizedBox(height: 16),
            pw.Text('范围：$scopeLabel', style: pw.TextStyle(fontSize: 12, font: baseFont)),
            pw.SizedBox(height: 24),
            pw.Text('暂无物品', style: pw.TextStyle(fontSize: 14, font: baseFont)),
          ],
        ),
      ));
      return doc.save();
    }

    for (var start = 0; start < scoped.length; start += rowsPerPage) {
      final chunk = scoped.sublist(start, (start + rowsPerPage).clamp(0, scoped.length));
      final isFirst = start == 0;
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat.a4,
        orientation: pw.PageOrientation.landscape,
        margin: const pw.EdgeInsets.all(28),
        theme: theme,
        build: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            if (isFirst) ...[
              if (headerLogo != null) ...[
                pw.Row(
                  children: [
                    pw.Image(headerLogo, width: 24, height: 24),
                    pw.SizedBox(width: 8),
                    pw.Text('简物 Tidy', style: pw.TextStyle(fontSize: 12, font: baseFont)),
                  ],
                ),
                pw.SizedBox(height: 6),
              ],
              pw.Text('只读快照', style: pw.TextStyle(fontSize: 20, font: baseFont)),
              pw.SizedBox(height: 4),
              pw.Text('导出于 ${_fmtDate(dt)} · 非实时数据', style: pw.TextStyle(fontSize: 10, font: baseFont)),
              pw.Text('范围：$scopeLabel', style: pw.TextStyle(fontSize: 10, font: baseFont)),
              pw.Text('共 ${scoped.length} 件物品 · 合计估值 ¥${_fmtMoney(totalValue(scoped))}（仅累加已估值物品）',
                  style: pw.TextStyle(fontSize: 10, font: baseFont)),
              pw.SizedBox(height: 10),
            ] else ...[
              pw.Text('只读快照（续，第 ${start + 1}–${start + chunk.length} 项）',
                  style: pw.TextStyle(fontSize: 12, font: baseFont)),
              pw.SizedBox(height: 8),
            ],
            pw.Table(
              border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
              columnWidths: {
                0: const pw.FlexColumnWidth(3),
                1: const pw.FlexColumnWidth(2),
                2: const pw.FlexColumnWidth(2),
                3: const pw.FlexColumnWidth(1),
                4: const pw.FlexColumnWidth(2),
                5: const pw.FlexColumnWidth(3),
              },
              children: [
                pw.TableRow(children: [
                  _cell('名称', baseFont, bold: true),
                  _cell('分类', baseFont, bold: true),
                  _cell('空间', baseFont, bold: true),
                  _cell('数量', baseFont, bold: true),
                  _cell('估值', baseFont, bold: true),
                  _cell('备注', baseFont, bold: true),
                ]),
                for (final it in chunk)
                  pw.TableRow(children: [
                    _cell(it.name, baseFont),
                    _cell((it.category ?? '').trim().isEmpty ? '未分类' : it.category!.trim(), baseFont),
                    _cell(spaceNames[it.spaceId] ?? '未知空间', baseFont),
                    _cell('${it.quantity}${it.unit}', baseFont),
                    _cell(it.price == null ? '—' : '¥${_fmtMoney(it.price!)}', baseFont),
                    _cell((it.note ?? '').replaceAll(RegExp(r'\s+'), ' ').trim(), baseFont),
                  ]),
              ],
            ),
          ],
        ),
      ));
    }
    return doc.save();
  }

  static List<Item> _sorted(List<Item> items, List<Space> spaces) {
    final spaceNames = {for (final s in spaces) s.id: s.name};
    final sorted = List<Item>.from(items);
    sorted.sort((a, b) {
      final sa = spaceNames[a.spaceId] ?? '未知空间';
      final sb = spaceNames[b.spaceId] ?? '未知空间';
      final c = sa.compareTo(sb);
      return c != 0 ? c : a.name.compareTo(b.name);
    });
    return sorted;
  }

  pw.Widget _cell(String text, pw.Font font, {bool bold = false}) => pw.Padding(
        padding: const pw.EdgeInsets.all(4),
        child: pw.Text(
          _safeText(text),
          style: pw.TextStyle(fontSize: 8, font: font, fontWeight: bold ? pw.FontWeight.bold : null),
        ),
      );

  String _safeText(String s) {
    final buf = StringBuffer();
    for (final r in s.runes) {
      if (r == 0x0A || r == 0x09) {
        buf.writeCharCode(r);
      } else if ((r >= 0x20 && r <= 0x7E) ||
          (r >= 0xA1 && r <= 0xFF) ||
          (r >= 0x2000 && r <= 0x206F) ||
          (r >= 0x3000 && r <= 0x303F) ||
          (r >= 0x4E00 && r <= 0x9FA5) ||
          (r == 0xFFE5)) {
        buf.writeCharCode(r);
      } else {
        buf.write('?');
      }
    }
    return buf.toString();
  }

  Future<pw.Font?> _loadFont() async {
    try {
      final data = await rootBundle.load(_fontAsset);
      return pw.Font.ttf(data.buffer.asByteData());
    } catch (_) {
      return null;
    }
  }
}

/// 文件名安全化：全家庭 → `全家庭`；空间 → 清洗非法字符并截断 20 字。
String safeSnapshotScope(String? spaceName) {
  if (spaceName == null || spaceName.trim().isEmpty) return '全家庭';
  final cleaned = spaceName.replaceAll(RegExp(r'[/\\:*?"<>|\x00-\x1f]'), '').trim();
  final safe = cleaned.isEmpty ? '全家庭' : cleaned;
  return safe.length > 20 ? safe.substring(0, 20) : safe;
}

String snapshotYmd8(DateTime now) =>
    '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';

Future<void> shareTextSnapshot({
  required String scopeLabel,
  String? fileNameScope,
  required List<Space> spaces,
  required List<Item> items,
  DateTime? now,
}) async {
  final dt = now ?? DateTime.now();
  final text = SnapshotReportService.buildText(
    scopeLabel: scopeLabel, spaces: spaces, items: items, now: dt,
  );
  final dir = await getTemporaryDirectory();
  final f = File('${dir.path}/快照_${safeSnapshotScope(fileNameScope)}_${snapshotYmd8(dt)}.txt');
  await f.writeAsString(text);
  await SharePlus.instance.share(ShareParams(files: [XFile(f.path)], text: text));
}

Future<void> sharePdfSnapshot({
  required String scopeLabel,
  String? fileNameScope,
  required List<Space> spaces,
  required List<Item> items,
  DateTime? now,
}) async {
  final dt = now ?? DateTime.now();
  final bytes = await SnapshotReportService().buildPdf(
    scopeLabel: scopeLabel, spaces: spaces, items: items, now: dt,
  );
  final dir = await getTemporaryDirectory();
  final f = File('${dir.path}/快照_${safeSnapshotScope(fileNameScope)}_${snapshotYmd8(dt)}.pdf');
  await f.writeAsBytes(bytes);
  await SharePlus.instance.share(ShareParams(files: [XFile(f.path)]));
}

/// 统一入口：format == 'pdf' 走 PDF，否则文本。
Future<void> shareSnapshot({
  required bool pdf,
  required String scopeLabel,
  String? fileNameScope,
  required List<Space> spaces,
  required List<Item> items,
}) {
  return pdf
      ? sharePdfSnapshot(
          scopeLabel: scopeLabel, fileNameScope: fileNameScope,
          spaces: spaces, items: items)
      : shareTextSnapshot(
          scopeLabel: scopeLabel, fileNameScope: fileNameScope,
          spaces: spaces, items: items);
}
