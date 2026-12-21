import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/services/xlsx_reader.dart';

/// v1.11.7 P2-5：XlsxReader 解压炸弹三重预算用例。
///
/// xlsx_reader.dart（v1.9.9 A6）已实现「文件大小 / 条目数 / 解压总量」三重预算，
/// 此前无测试覆盖：三档阈值靠人读常量才能保证行为，改了阈值或调序都不会被发现。
/// 三个用例各触发一档，断言抛 FormatException 且提示语可辨（用户据此拆分文件）。
///
/// 纯 Dart：只写临时文件、不解压真实 xlsx，不依赖 Flutter binding / 网络。
void main() {
  final tmpDir = Directory.systemTemp.createTempSync('tidy-xlsx-budget-');
  var seq = 0;

  /// 把字节写成临时 .xlsx（走文件系统，模拟用户选中的真实文件）。
  File writeXlsx(List<int> bytes) {
    final f = File('${tmpDir.path}/case-${seq++}.xlsx');
    f.writeAsBytesSync(bytes);
    return f;
  }

  test('压缩文件超 50MB：读之前按文件长度直接拒绝', () {
    // 内容无需合法 zip——文件大小检查在读文件内容之前，零字节即可
    final big = Uint8List(50 * 1024 * 1024 + 1);
    final f = writeXlsx(big);
    expect(
      () => XlsxReader.read(f),
      throwsA(isA<FormatException>()
          .having((e) => e.message, 'message', contains('50MB'))),
    );
  });

  test('归档条目数超 2000：合法 zip 也能被条目数预算拦住', () {
    final arc = Archive();
    for (var i = 0; i < 2001; i++) {
      arc.addFile(ArchiveFile.string('f$i.txt', 'A'));
    }
    final f = writeXlsx(ZipEncoder().encode(arc));
    expect(
      () => XlsxReader.read(f),
      throwsA(isA<FormatException>()
          .having((e) => e.message, 'message', contains('2000'))),
    );
  });

  test('解压总量超 200MB：条目数未超但解压后膨胀（解压炸弹）', () {
    // 2000 个条目 × 110KB 零 = 解压 220MB，压缩后仅 ~1.2MB（远低于 50MB），
    // 故条目数与文件长度两档都不触发，必须由解压总量档拦住。
    final zeros = Uint8List(110 * 1024);
    final arc = Archive();
    for (var i = 0; i < 2000; i++) {
      arc.addFile(ArchiveFile('f$i.bin', zeros.length, zeros));
    }
    final bytes = ZipEncoder().encode(arc);
    // 前置守卫：压缩后确实小于 50MB，否则此用例实际测的是文件长度档
    expect(bytes.length, lessThan(50 * 1024 * 1024),
        reason: '前置条件：压缩后须小于 50MB，才单独验证解压总量档');
    final f = writeXlsx(bytes);
    expect(
      () => XlsxReader.read(f),
      throwsA(isA<FormatException>().having((e) => e.message, 'message',
          contains('解压后内容过大'))),
    );
  });
}
