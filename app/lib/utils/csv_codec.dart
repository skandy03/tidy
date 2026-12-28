// v1.13.14 第 7 项：CSV 文本编码嗅探与解码（UTF-8 / UTF-16LE / UTF-16BE / GBK）。
//
// 旧实现直接 `utf8.decode(bytes)`：Excel/WPS 在中文 Windows 上另存的 CSV 是
// GBK（CP936），部分工具另存的是 UTF-16LE，两者都会直接乱码或抛异常。
// 依赖不动的前提下 Dart 没有 GBK 解码能力，因此表随包内置（gbk_table_data.dart，
// 由 `_v11314_i7_table.py` 生成）。
import 'dart:convert';
import 'dart:io' show zlib;
import 'dart:typed_data';

import 'gbk_table_data.dart';

/// 解码结果：文本 + 嗅探到的编码名（供提示/日志用）。
class CsvDecodeResult {
  const CsvDecodeResult({required this.text, required this.encoding});

  final String text;

  /// `utf-8` / `utf-16le` / `utf-16be` / `gbk`
  final String encoding;
}

/// 嗅探编码并解码 CSV 字节流。顺序：
/// 1. BOM（UTF-8 / UTF-16LE / UTF-16BE）——最可靠，优先采信；
/// 2. 严格 UTF-8 解码成功即 UTF-8；
/// 3. 无 BOM 的 UTF-16 启发式（偶数长度且高位字节大量为 0x00）；
/// 4. 回落 GBK（CP936），非法字节写 U+FFFD。
CsvDecodeResult decodeCsvBytes(List<int> bytes) {
  final b = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  if (b.isEmpty) return const CsvDecodeResult(text: '', encoding: 'utf-8');

  if (b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) {
    return CsvDecodeResult(
      text: utf8.decode(b.sublist(3), allowMalformed: true),
      encoding: 'utf-8',
    );
  }
  if (b.length >= 2 && b[0] == 0xFF && b[1] == 0xFE) {
    return CsvDecodeResult(
      text: _decodeUtf16(b.sublist(2), littleEndian: true),
      encoding: 'utf-16le',
    );
  }
  if (b.length >= 2 && b[0] == 0xFE && b[1] == 0xFF) {
    return CsvDecodeResult(
      text: _decodeUtf16(b.sublist(2), littleEndian: false),
      encoding: 'utf-16be',
    );
  }

  try {
    return CsvDecodeResult(text: utf8.decode(b), encoding: 'utf-8');
  } on FormatException {
    // 不是合法 UTF-8 → 继续往下嗅探
  }

  if (b.length.isEven && b.length >= 4) {
    if (_looksLikeUtf16(b, littleEndian: true)) {
      return CsvDecodeResult(
        text: _decodeUtf16(b, littleEndian: true),
        encoding: 'utf-16le',
      );
    }
    if (_looksLikeUtf16(b, littleEndian: false)) {
      return CsvDecodeResult(
        text: _decodeUtf16(b, littleEndian: false),
        encoding: 'utf-16be',
      );
    }
  }

  return CsvDecodeResult(text: decodeGbk(b), encoding: 'gbk');
}

/// 无 BOM UTF-16 启发式：ASCII 字符在 UTF-16 里另一个字节是 0x00。
bool _looksLikeUtf16(Uint8List bytes, {required bool littleEndian}) {
  final pairs = bytes.length ~/ 2;
  if (pairs < 2) return false;
  var zeros = 0;
  for (var i = 0; i < pairs; i++) {
    final high = bytes[i * 2 + (littleEndian ? 1 : 0)];
    if (high == 0) zeros++;
  }
  return zeros * 10 >= pairs * 3; // ≥30% 的字符是 ASCII 级
}

String _decodeUtf16(List<int> bytes, {required bool littleEndian}) {
  final n = bytes.length ~/ 2;
  final units = Uint16List(n);
  for (var i = 0; i < n; i++) {
    final lo = bytes[i * 2];
    final hi = bytes[i * 2 + 1];
    units[i] = littleEndian ? ((hi << 8) | lo) : ((lo << 8) | hi);
  }
  return String.fromCharCodes(units);
}

const int _gbkLeads = 126; // 0x81..0xFE
const int _gbkTrails = 190; // 0x40..0xFE 去掉 0x7F
const int _gbkTableSize = _gbkLeads * _gbkTrails; // 23940

Uint16List? _gbkTableCache;

/// 解开内嵌的 GBK 映射表（懒加载，进程内只解一次）。
Uint16List _gbkTable() {
  final cached = _gbkTableCache;
  if (cached != null) return cached;
  final raw = zlib.decode(base64Decode(kGbkTableZlibBase64));
  final table = Uint16List(_gbkTableSize);
  var p = 0;
  for (var row = 0; row < _gbkLeads; row++) {
    var prev = 0;
    for (var col = 0; col < _gbkTrails; col++) {
      var shift = 0;
      var value = 0;
      while (true) {
        final b = raw[p++];
        value |= (b & 0x7F) << shift;
        if ((b & 0x80) == 0) break;
        shift += 7;
      }
      final delta = (value >> 1) ^ -(value & 1);
      prev += delta;
      table[row * _gbkTrails + col] = prev & 0xFFFF;
    }
  }
  return _gbkTableCache = table;
}

int _trailIndex(int trail) => trail < 0x7F ? trail - 0x40 : trail - 0x41;

/// GBK（CP936）解码。0x00-0x7F 原样，0x80 为欧元符号，其余按双字节查表；
/// 查不到（或截断）写 U+FFFD，绝不抛异常。
String decodeGbk(List<int> bytes) {
  final table = _gbkTable();
  final out = StringBuffer();
  var i = 0;
  while (i < bytes.length) {
    final b = bytes[i];
    if (b < 0x80) {
      out.writeCharCode(b);
      i++;
      continue;
    }
    if (b == 0x80) {
      out.writeCharCode(0x20AC); // CP936 单字节欧元
      i++;
      continue;
    }
    if (b >= 0x81 && b <= 0xFE && i + 1 < bytes.length) {
      final t = bytes[i + 1];
      if (t >= 0x40 && t <= 0xFE && t != 0x7F) {
        final v = table[(b - 0x81) * _gbkTrails + _trailIndex(t)];
        out.writeCharCode(v == 0 ? 0xFFFD : v);
        i += 2;
        continue;
      }
    }
    out.writeCharCode(0xFFFD);
    i++;
  }
  return out.toString();
}

Map<int, List<int>>? _gbkEncodeCache;

/// GBK 编码（反向查表，首次调用时构建），返回字节流。主要供自检与测试构造样本。
List<int> encodeGbkBytes(String text) {
  var cache = _gbkEncodeCache;
  if (cache == null) {
    final table = _gbkTable();
    cache = <int, List<int>>{};
    for (var row = 0; row < _gbkLeads; row++) {
      final lead = 0x81 + row;
      for (var col = 0; col < _gbkTrails; col++) {
        final v = table[row * _gbkTrails + col];
        if (v == 0) continue;
        final trail = col < 63 ? 0x40 + col : 0x80 + (col - 63);
        cache.putIfAbsent(v, () => [lead, trail]);
      }
    }
    _gbkEncodeCache = cache;
  }
  final out = <int>[];
  for (final cp in text.codeUnits) {
    if (cp < 0x80) {
      out.add(cp);
    } else if (cp == 0x20AC) {
      out.add(0x80);
    } else {
      final m = cache[cp];
      if (m != null) {
        out.addAll(m);
      } else {
        out.add(0x3F); // '?'
      }
    }
  }
  return out;
}
