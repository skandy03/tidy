import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/services/thermal_printer_service.dart';
import 'package:tidy/widgets/thermal_label_card.dart';

/// v1.12.2 D 批：58mm 热敏标签渲染与自实现 ESC/POS raster 编码纯函数单测。
void main() {
  test('58mm 203dpi 行宽 384 dots，紧凑版式常量与可用宽一致', () {
    expect(ThermalLabelCard.widthDots, 384);
    expect(ThermalLabelCard.heightDots, lessThanOrEqualTo(360));
    expect(ThermalLabelCard.qrSizeDots, greaterThanOrEqualTo(200));
    expect(ThermalLabelCard.widthDots - 40, 344);
  });

  test('二值化输出只有 0/255，且低于阈值判黑点', () {
    final gray = Uint8List.fromList([0, 159, 160, 255, 80, 200]);
    final mono = thresholdToBitmap(gray, 3, 2, threshold: 160);
    expect(mono, [0, 0, 255, 255, 0, 255]);
    expect(mono.every((p) => p == 0 || p == 255), isTrue);
  });

  test('GS v 0 指令头与位图打包：bit7 为最左点，0 表示黑点', () {
    // 宽 9 dots → 2 字节/行，高 2 行
    final mono = Uint8List.fromList([
      0, 255, 255, 255, 255, 255, 255, 255, 255, // 第 1 行：仅最左点为黑 → 0x80
      255, 255, 255, 255, 255, 255, 255, 255, 0, // 第 2 行：仅最右点为黑 → 0x01
    ]);
    final packed = EscPosRasterEncoder.packBits(mono, 9, 2);
    expect(packed, [0x80, 0x00, 0x00, 0x80]);

    expect(EscPosRasterEncoder.gsV0Header(2, 2), [0x1D, 0x76, 0x30, 0x00, 2, 0, 2, 0]);

    final cmd = EscPosRasterEncoder.encode(mono, 9, 2);
    expect(cmd.sublist(0, 2), [0x1B, 0x40]); // ESC @
    expect(cmd.sublist(2, 10), [0x1D, 0x76, 0x30, 0x00, 2, 0, 2, 0]);
    expect(cmd.sublist(10, 14), [0x80, 0x00, 0x00, 0x80]);
    expect(cmd.sublist(14), [0x1B, 0x64, 0x04]); // ESC d 4
  });

  test('384 dots 整行编码：48 字节/行', () {
    const w = 384;
    const h = 4;
    final mono = Uint8List.fromList(List<int>.filled(w * h, 255));
    expect(EscPosRasterEncoder.gsV0Header((w + 7) >> 3, h),
        [0x1D, 0x76, 0x30, 0x00, 48, 0, 4, 0]);
    final cmd = EscPosRasterEncoder.encode(mono, w, h);
    expect(cmd.length, 2 + 8 + 48 * h + 3);
  });

  test('BLE 分包 ≤180B 且拼回原字节完全一致', () {
    final bytes = Uint8List.fromList(List<int>.generate(451, (i) => i % 256));
    final packets = splitEscPosPackets(bytes);
    expect(packets.length, 3);
    expect(packets.map((p) => p.length), [180, 180, 91]);
    expect(packets.every((p) => p.length <= 180), isTrue);
    final joined = Uint8List.fromList(packets.expand((p) => p).toList());
    expect(joined, bytes);
  });

  test('非法尺寸与点阵长度抛 ArgumentError', () {
    expect(() => EscPosRasterEncoder.encode(Uint8List(0), 0, 1),
        throwsA(isA<ArgumentError>()));
    expect(() => EscPosRasterEncoder.encode(Uint8List(3), 2, 2),
        throwsA(isA<ArgumentError>()));
    expect(() => thresholdToBitmap(Uint8List(3), 2, 2),
        throwsA(isA<ArgumentError>()));
  });
}
