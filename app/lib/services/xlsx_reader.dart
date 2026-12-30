import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// 轻量 XLSX 读取器（v1.7.15 订单导入通道 2）。
///
/// 只读首个工作表的单元格值：sharedStrings 解引用、内联字符串、数字/文本
/// 全部转为字符串，输出行矩阵供通用列映射使用。不解析样式、公式缓存以外的
/// 特性；不支持的文件抛 [FormatException]。
class XlsxReader {
  const XlsxReader._();

  // v1.9.9 A6：解压炸弹三重预算——对齐服务端 zip 导入（export.py）的
  // 「文件大小 / 条目数 / 解压总量」口径，App 端取更保守的绝对值护住手机内存。
  static const int _maxFileBytes = 50 * 1024 * 1024; // 压缩文件 50MB
  static const int _maxEntries = 2000; // 归档条目数
  static const int _maxUncompressedTotal = 200 * 1024 * 1024; // 解压总量 200MB
  // v1.13.15 G6：稀疏矩阵行列硬上限——`<row r="1048576">` 数 KB 即可让补空矩阵 OOM
  static const int _maxRows = 100000;
  static const int _maxCols = 256;

  /// 读取 .xlsx 文件，返回全部行（第一行为表头）。
  static List<List<String>> read(File file) {
    // ① 文件大小：读取前先看长度，避免把超大文件整个读进内存
    final fileLen = file.lengthSync();
    if (fileLen > _maxFileBytes) {
      throw FormatException('Excel 文件超过 50MB，请拆分后再导入');
    }

    // ①' 预算前置（v1.15.0 S1）：先读 EOCD + 中央目录头，用声明值校验条目数/
    // 解压总量，超限立即拒绝——避免 decodeBytes 为海量条目建对象或全量解压
    // 后才检查，数 KB 的恶意文件也能吃光内存。非 zip / 损坏归档不在此抛
    // 预算异常，交由 decodeBytes 统一抛「不是有效的 Excel」。
    final List<int> bytes = file.readAsBytesSync();
    _checkCentralDirectory(bytes);

    Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      throw FormatException('不是有效的 Excel(xlsx) 文件');
    }

    // ②③ 条目数 + 解压总量（声明值复核）：在解析单元格之前拦截异常归档。
    // 与 _checkCentralDirectory 互为双保险；实际解压字节累计见 _parse。
    final entries = archive.files;
    if (entries.length > _maxEntries) {
      throw FormatException('Excel 内部条目过多（超过 $_maxEntries），请更换文件');
    }
    var uncompressedTotal = 0;
    for (final entry in entries) {
      uncompressedTotal += entry.size;
      if (uncompressedTotal > _maxUncompressedTotal) {
        throw FormatException('Excel 解压后内容过大，请拆分后再导入');
      }
    }

    // v1.15.0 S1：实际解压字节累计器，逐条读取时累计复核（纵深防线）。
    final actualBudget = _ActualBudget(_maxUncompressedTotal);

    // sharedStrings：字符串单元格存索引，先解出全部字符串
    final sharedStrings = <String>[];
    final sharedFile = _findEntry(archive, 'xl/sharedStrings.xml');
    if (sharedFile != null) {
      final doc = _parse(sharedFile, actualBudget);
      for (final si in doc.findAllElements('si')) {
        // <si> 可能有多个 <t>（富文本分段），按顺序拼接
        final buf = StringBuffer();
        for (final t in si.findAllElements('t')) {
          buf.write(t.innerText);
        }
        sharedStrings.add(buf.toString());
      }
    }

    // workbook：取第一个 sheet 的 r:id
    final workbookFile = _findEntry(archive, 'xl/workbook.xml');
    if (workbookFile == null) {
      throw FormatException('Excel 文件缺少工作簿定义');
    }
    final workbook = _parse(workbookFile, actualBudget);
    final sheets = workbook.findAllElements('sheet').toList();
    if (sheets.isEmpty) {
      throw FormatException('Excel 文件没有工作表');
    }
    final firstSheet = sheets.first;
    final rid = firstSheet.getAttribute('r:id') ?? firstSheet.getAttribute('id');
    if (rid == null || rid.isEmpty) {
      throw FormatException('无法定位第一个工作表');
    }

    // workbook rels：r:id → sheet 文件路径
    final relsFile = _findEntry(archive, 'xl/_rels/workbook.xml.rels');
    if (relsFile == null) {
      throw FormatException('Excel 文件缺少工作表索引');
    }
    final rels = _parse(relsFile, actualBudget);
    String? target;
    for (final rel in rels.findAllElements('Relationship')) {
      if (rel.getAttribute('Id') == rid) {
        target = rel.getAttribute('Target');
        break;
      }
    }
    if (target == null || target.isEmpty) {
      throw FormatException('无法定位第一个工作表文件');
    }
    // Target 一般是 "worksheets/sheet1.xml"，也可能是绝对路径 "/xl/..."
    var sheetPath = target.startsWith('/') ? target.substring(1) : 'xl/$target';

    final sheetFile = _findEntry(archive, sheetPath);
    if (sheetFile == null) {
      throw FormatException('Excel 文件缺少工作表数据');
    }
    final sheet = _parse(sheetFile, actualBudget);

    // sheetData：逐行逐格填充字符串矩阵
    final rows = <List<String>>[];
    for (final row in sheet.findAllElements('row')) {
      final rowAttr = int.tryParse(row.getAttribute('r') ?? '');
      final rowIndex =
          rowAttr != null && rowAttr > 0 ? rowAttr - 1 : rows.length;
      if (rowIndex >= _maxRows) {
        throw FormatException('Excel 行数超过上限（$_maxRows 行），请拆分后再导入');
      }
      while (rows.length <= rowIndex) {
        rows.add(<String>[]);
      }
      final line = rows[rowIndex];
      for (final c in row.findElements('c').toList()) {
        final ref = c.getAttribute('r') ?? '';
        final colIndex = _colIndexFromRef(ref) ?? line.length;
        if (colIndex >= _maxCols) {
          throw FormatException('Excel 列数超过上限（$_maxCols 列），请拆分后再导入');
        }
        while (line.length <= colIndex) {
          line.add('');
        }
        line[colIndex] = _cellValue(c, sharedStrings);
      }
    }

    // 去掉尾部全空行，让「没有数据行」的判断更准确
    while (rows.isNotEmpty && rows.last.every((e) => e.trim().isEmpty)) {
      rows.removeLast();
    }
    return rows;
  }

  /// v1.15.0 S1：decode 之前的中央目录预算前置。
  ///
  /// 用 [ZipDirectory.headers] 只读中央目录头（files:false 不创建条目 reader），
  /// 校验声明条目数 ≤ [_maxEntries] 与声明解压总量 ≤ [_maxUncompressedTotal]。
  /// 非 zip / 损坏归档不在此抛预算异常（返回空迭代器），由 decodeBytes 统一
  /// 抛「不是有效的 Excel」。这是快速入口拦截；decode 后还有声明值复核
  /// 与 [_parse] 的实际解压字节累计作纵深防御。
  static void _checkCentralDirectory(List<int> bytes) {
    final input = InputMemoryStream(bytes);
    var count = 0;
    var total = 0;
    for (final header in ZipDirectory().headers(input, files: false)) {
      count++;
      if (count > _maxEntries) {
        throw FormatException('Excel 内部条目过多（超过 $_maxEntries），请更换文件');
      }
      total += header.uncompressedSize;
      if (total > _maxUncompressedTotal) {
        throw FormatException('Excel 解压后内容过大，请拆分后再导入');
      }
    }
  }

  static ArchiveFile? _findEntry(Archive archive, String path) {
    // archive 4：Archive 本身可迭代（Iterable<ArchiveFile>）
    for (final f in archive) {
      if (f.isFile && f.name.toLowerCase() == path.toLowerCase()) return f;
    }
    return null;
  }

  static XmlDocument _parse(ArchiveFile entry, _ActualBudget budget) {
    // v1.13.15 G6 + v1.15.0 S1：超预算闸不能只信中央目录声明的 entry.size
    // （可伪报绕过）；解压后的实际字节数同样受 200MB 总量预算约束，
    // 且逐条读取时**累计**复核（不只单条）。entry.content 在 archive 4 已是解压后
    // 的字节列表，直接取长度核算预算。
    final List<int> bytes = entry.content;
    budget.add(bytes.length);
    try {
      return XmlDocument.parse(utf8.decode(bytes, allowMalformed: true));
    } catch (_) {
      throw FormatException('Excel 文件内部数据损坏');
    }
  }

  /// 取单元格显示值：t="s" 共享字符串 / t="inlineStr" 内联 / 其余取 `<v>`。
  static String _cellValue(XmlElement c, List<String> sharedStrings) {
    final t = c.getAttribute('t');
    if (t == 's') {
      final v = c.findElements('v').firstOrNull?.innerText;
      final idx = int.tryParse((v ?? '').trim());
      if (idx == null || idx < 0 || idx >= sharedStrings.length) return '';
      return sharedStrings[idx];
    }
    if (t == 'inlineStr') {
      final buf = StringBuffer();
      for (final el in c.findElements('is')) {
        for (final txt in el.findAllElements('t')) {
          buf.write(txt.innerText);
        }
      }
      return buf.toString();
    }
    return c.findElements('v').firstOrNull?.innerText ?? '';
  }

  /// "B3" → 列下标 1；无字母前缀返回 null。
  static int? _colIndexFromRef(String ref) {
    var col = 0;
    var hasLetter = false;
    for (final code in ref.codeUnits) {
      if ((code >= 65 && code <= 90)) {
        col = col * 26 + (code - 64);
        hasLetter = true;
      } else if (code >= 97 && code <= 122) {
        col = col * 26 + (code - 96);
        hasLetter = true;
      } else {
        break;
      }
    }
    return hasLetter ? col - 1 : null;
  }
}

/// v1.15.0 S1：实际解压字节累计器（逐条读取时累计，纵深防线）。
///
/// [add] 每次累加一条实际解压字节，超过 [maxTotal] 即抛
/// FormatException（与既有「解压后内容过大」文案一致）。
class _ActualBudget {
  _ActualBudget(this.maxTotal);

  final int maxTotal;
  int _total = 0;

  void add(int n) {
    _total += n;
    if (_total > maxTotal) {
      throw FormatException('Excel 解压后内容过大，请拆分后再导入');
    }
  }
}
