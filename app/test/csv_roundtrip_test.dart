// v1.13.14 第 7 项（P2，§3-F F5）：CSV 编码嗅探与往返保真。
//
// 旧实现：只认 UTF-8 精确中文表头（GBK / UTF-16LE 打开乱码）；数字被自动转类型
// 导致前导零丢失；每行都发新 id，重复导入整批翻倍；坏行只跳空名、不说第几行。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:tidy/services/import_export_service.dart';
import 'package:tidy/utils/csv_codec.dart';

void main() {
  group('编码嗅探', () {
    test('GBK 字节解码为中文（硬编码字节，校验内置映射表）', () {
      // Python：'名称'.encode('gbk') == C3 FB B3 C6；'抽纸' == B3 E9 D6 BD
      expect(decodeGbk([0xC3, 0xFB, 0xB3, 0xC6]), '名称');
      expect(decodeGbk([0xB3, 0xE9, 0xD6, 0xBD]), '抽纸');
      expect(encodeGbkBytes('名称'), [0xC3, 0xFB, 0xB3, 0xC6]);
    });

    test('GBK 文件整份解码 + CSV 解析', () {
      final bytes = encodeGbkBytes('名称,数量,位置\r\n抽纸,2,厨房>抽屉\r\n');
      final r = decodeCsvBytes(bytes);
      expect(r.encoding, 'gbk');
      final rows = parseCsvRows(r.text);
      expect(rows.length, 2);
      expect(rows[1][0], '抽纸');
      expect(rows[1][2], '厨房>抽屉');
    });

    test('UTF-16LE（带 BOM / 无 BOM）都能识别', () {
      const text = '名称,数量\r\n抽纸,2\r\n';
      final body =
          text.codeUnits.expand((c) => [c & 0xFF, c >> 8]).toList();
      final r1 = decodeCsvBytes([0xFF, 0xFE, ...body]);
      expect(r1.encoding, 'utf-16le');
      expect(r1.text, text);
      final r2 = decodeCsvBytes(body);
      expect(r2.encoding, 'utf-16le');
      expect(r2.text, text);
    });

    test('UTF-8 BOM 仍按 UTF-8 解码且不带 BOM 字符', () {
      final bytes = [
        0xEF,
        0xBB,
        0xBF,
        ...utf8.encode('名称,数量\r\n抽纸,2\r\n'),
      ];
      final r = decodeCsvBytes(bytes);
      expect(r.encoding, 'utf-8');
      expect(r.text.startsWith('名称'), isTrue);
    });
  });

  group('数字不转类型 / 表头别名', () {
    test('条码与短码的前导零不被吃掉', () {
      final rows = parseCsvRows('名称,条码,短码\r\n抽纸,007,000123\r\n');
      expect(rows[1][1], isA<String>());
      expect(rows[1][1], '007');
      expect(rows[1][2], '000123');
    });

    test('英文 / 常见别名表头也能识别', () {
      final rows = parseCsvRows('Name,Qty,Price,Brand\r\n抽纸,2,12.9,清风\r\n');
      final plan = planCsvRows(
        rows: rows,
        existingIds: {},
        shortCodeToId: {},
        newId: () => 'n1',
      );
      expect(plan.rows.single.name, '抽纸');
      expect(plan.rows.single.quantity, 2);
      expect(plan.rows.single.price, 12.9);
      expect(plan.rows.single.brand, '清风');
    });

    test('数字列容忍整值小数与千分位/货币符号', () {
      expect(parseCsvInt('2.0'), 2);
      expect(parseCsvInt('1.5'), isNull);
      expect(parseCsvDouble('¥1,299.50'), 1299.5);
      expect(parseCsvDouble('很贵'), isNull);
    });
  });

  group('重复导入不翻倍', () {
    test('同家庭再导一次：id 复用，不新增', () {
      final rows = parseCsvRows('ID,名称,数量,短码\r\nid-1,抽纸,2,SC001\r\n');
      final plan = planCsvRows(
        rows: rows,
        existingIds: {'id-1'},
        shortCodeToId: {'SC001': 'id-1'},
        newId: () => 'NEW-ID',
      );
      expect(plan.rows.single.id, 'id-1');
      expect(plan.rows.single.reusedExisting, isTrue);
    });

    test('短码命中（无 ID 列）也复用已有物品 id', () {
      final rows = parseCsvRows('名称,数量,短码\r\n抽纸,2,SC001\r\n');
      final plan = planCsvRows(
        rows: rows,
        existingIds: {'id-1'},
        shortCodeToId: {'SC001': 'id-1'},
        newId: () => 'NEW-ID',
      );
      expect(plan.rows.single.id, 'id-1');
      expect(plan.rows.single.reusedExisting, isTrue);
    });

    test('别家的 id 不复用（服务端会按归属冲突整批拒绝）', () {
      final rows = parseCsvRows('ID,名称,数量\r\nother-house-id,抽纸,2\r\n');
      final plan = planCsvRows(
        rows: rows,
        existingIds: {'id-1'},
        shortCodeToId: {},
        newId: () => 'NEW-ID',
      );
      expect(plan.rows.single.id, 'NEW-ID');
      expect(plan.rows.single.reusedExisting, isFalse);
    });

    test('同一文件里同一件物品出现两次：只导一次，并报行号', () {
      final rows = parseCsvRows('ID,名称,数量\r\nid-1,抽纸,2\r\nid-1,抽纸,2\r\n');
      final plan = planCsvRows(
        rows: rows,
        existingIds: {'id-1'},
        shortCodeToId: {},
        newId: () => 'NEW',
      );
      expect(plan.rows.length, 1);
      expect(plan.errors.single.lineNumber, 3);
      expect(plan.errors.single.message, contains('同一件物品'));
    });
  });

  group('坏行报出具体行号', () {
    test('空名 / 数量非法 / 单价非法 各自带行号，好行照常导入', () {
      final rows = parseCsvRows(
        '名称,数量,单价\r\n'
        '抽纸,2,12.9\r\n'
        ',3,1\r\n'
        '洗衣液,abc,5\r\n'
        '垃圾袋,1,很贵\r\n'
        '牙膏,1,9.9\r\n',
      );
      var seq = 0;
      final plan = planCsvRows(
        rows: rows,
        existingIds: {},
        shortCodeToId: {},
        newId: () => 'n-${seq++}',
      );
      expect(plan.rows.map((r) => r.name).toList(), ['抽纸', '牙膏']);
      expect(plan.errors.map((e) => e.lineNumber).toList(), [3, 4, 5]);
      expect(plan.errors[0].message, contains('名称为空'));
      expect(plan.errors[1].message, contains('数量'));
      expect(plan.errors[2].message, contains('单价'));
    });

    test('错误清单可拼成一行给用户看（带行号）', () {
      const e = CsvRowError(lineNumber: 7, message: '数量「abc」无法识别');
      expect(e.toString(), '第 7 行：数量「abc」无法识别');
    });
  });

  group('往返字段保真', () {
    test('导出表头含 ID/短码/条码/品牌/颜色/计数方式，导入端能读回', () {
      final src =
          File('lib/services/import_export_service.dart').readAsStringSync();
      expect(src, contains("'家庭', 'ID', '名称'"));
      expect(
        src,
        contains("'最低库存阈值', '短码', '条码', '品牌', '颜色', '计数方式'"),
      );
      expect(src, contains("'barcode': row.barcode.isEmpty ? null : row.barcode,"));
      expect(src, contains("'brand': row.brand.isEmpty ? null : row.brand,"));
      expect(src, contains("'color': row.color.isEmpty ? null : row.color,"));
      expect(src, contains("'tracking_mode': row.trackingMode,"));
      expect(src, contains('final id = row.id;'));
      expect(src, contains('errors: plan.errors,'));
    });

    test('导出→导入：整行字段经 CSV 往返后不丢', () {
      final rows = parseCsvRows(
        'ID,名称,数量,单位,单价,分类,位置,标签,最低库存阈值,短码,条码,品牌,颜色,计数方式,备注\r\n'
        'id-1,抽纸,2,包,12.90,纸品,客厅>电视柜,"囤货,日化",1,SC001,6901234567890,清风,白色,serial,家里最后一包\r\n',
      );
      final plan = planCsvRows(
        rows: rows,
        existingIds: {'id-1'},
        shortCodeToId: {},
        newId: () => 'NEW',
      );
      final r = plan.rows.single;
      expect(r.id, 'id-1');
      expect(r.unit, '包');
      expect(r.price, 12.9);
      expect(r.spacePath, '客厅>电视柜');
      expect(r.tags, '囤货,日化');
      expect(r.lowStockThreshold, 1);
      expect(r.shortCode, 'SC001');
      expect(r.barcode, '6901234567890');
      expect(r.brand, '清风');
      expect(r.color, '白色');
      expect(r.trackingMode, 'serial');
      expect(r.note, '家里最后一包');
      expect(plan.errors, isEmpty);
    });

    test('自定义属性列仍进 extendedValues（已知列不算自定义属性）', () {
      final rows = parseCsvRows('名称,数量,保质期\r\n抽纸,2,365\r\n');
      final plan = planCsvRows(
        rows: rows,
        existingIds: {},
        shortCodeToId: {},
        newId: () => 'n1',
      );
      expect(plan.rows.single.extendedValues, {'保质期': '365'});
    });

    test('M4 别名命中的主列不再作为自定义属性重复导入', () {
      final rows = parseCsvRows('名称,品名,数量,价格\r\n抽纸,品名列,2,12.9\r\n');
      final plan = planCsvRows(
        rows: rows,
        existingIds: {},
        shortCodeToId: {},
        newId: () => 'n1',
      );
      final r = plan.rows.single;
      expect(r.name, '抽纸');
      expect(r.quantity, 2);
      expect(r.price, 12.9);
      expect(r.extendedValues, isEmpty,
          reason: '品名/价格已映射主字段，不得再进自定义属性');
    });
  });

  group('接入点', () {
    test('预检与导入都走嗅探，且不再自动转数字', () {
      final src =
          File('lib/services/import_export_service.dart').readAsStringSync();
      expect('decodeCsvBytes('.allMatches(src).length, 2);
      expect(src, isNot(contains('utf8.decode(bytes)')));
      expect(src, contains('shouldParseNumbers: false'));
      expect('CsvToListConverter()'.allMatches(src).length, 0);
    });

    test('GBK 映射表随包内置（依赖未新增）', () {
      final f = File('lib/utils/gbk_table_data.dart');
      expect(f.existsSync(), isTrue);
      expect(f.lengthSync(), greaterThan(20000));
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, isNot(contains('fast_gbk')));
      expect(pubspec, isNot(contains('charset_converter')));
    });
  });
}
