import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:image/image.dart' as img;
import 'package:permission_handler/permission_handler.dart';

import 'prefs_store.dart';

/// v1.12.2 热敏标签机直印：BLE 传输 + 自实现 ESC/POS raster（GS v 0）。
/// 纯客户端，配对 MAC 只存本机 PrefsStore，不进服务端。
class ThermalDevice {
  final String name;
  final String mac;

  const ThermalDevice({required this.name, required this.mac});

  @override
  String toString() => '$name (${mac.length >= 4 ? mac.substring(mac.length - 4) : mac})';
}

/// 热敏标签内容（由打印中心 _LabelSpec 转换而来，不复制业务拼装逻辑）。
class ThermalLabelSpec {
  final String name;
  final String payload;
  final String subtitle;
  final String footer;
  final String shortCode;

  const ThermalLabelSpec({
    required this.name,
    required this.payload,
    required this.subtitle,
    required this.footer,
    required this.shortCode,
  });
}

/// BLE 传输层：扫描 / 连接 / 分包写入（≤180B，逐包 await + 20ms 间隔）。
class BleThermalTransport {
  BluetoothDevice? _device;
  BluetoothCharacteristic? _writable;

  bool get isConnected =>
      _device != null && _device!.isConnected && _writable != null;

  Future<List<ThermalDevice>> scan({Duration timeout = const Duration(seconds: 8)}) async {
    await FlutterBluePlus.startScan(
      timeout: timeout,
      androidUsesFineLocation: false,
      androidCheckLocationServices: false,
    );
    final seen = <String, ThermalDevice>{};
    await for (final results in FlutterBluePlus.scanResults) {
      for (final r in results) {
        final mac = r.device.remoteId.str;
        if (mac.isEmpty) continue;
        final name = r.device.platformName.isNotEmpty
            ? r.device.platformName
            : (r.advertisementData.advName.isNotEmpty
                ? r.advertisementData.advName
                : '未知热敏打印机');
        seen[mac] = ThermalDevice(name: name, mac: mac);
      }
    }
    await FlutterBluePlus.stopScan();
    return seen.values.toList();
  }

  Future<void> connect(String mac) async {
    if (isConnected && _device?.remoteId.str == mac) return;
    await disconnect();
    final device = BluetoothDevice.fromId(mac);
    await device.connect(timeout: const Duration(seconds: 15));
    final services = await device.discoverServices(timeout: 15);
    BluetoothCharacteristic? chosen;
    for (final s in services) {
      for (final c in s.characteristics) {
        if (c.properties.write || c.properties.writeWithoutResponse) {
          chosen = c;
          break;
        }
      }
      if (chosen != null) break;
    }
    if (chosen == null) {
      await device.disconnect();
      throw StateError('未找到可写 BLE 特征，请确认打印机支持 ESC/POS');
    }
    _device = device;
    _writable = chosen;
  }

  Future<void> disconnect() async {
    final d = _device;
    _device = null;
    _writable = null;
    if (d != null && d.isConnected) {
      try {
        await d.disconnect();
      } catch (_) {}
    }
  }

  /// 分包写入：每包 ≤180B，逐包 await 并留 20ms 间隔防止丢包。
  Future<void> write(Uint8List bytes) async {
    final c = _writable;
    if (c == null || _device == null || !_device!.isConnected) {
      throw StateError('热敏打印机未连接');
    }
    const chunkSize = 180;
    final withoutResponse = !c.properties.write && c.properties.writeWithoutResponse;
    for (var offset = 0; offset < bytes.length; offset += chunkSize) {
      final end = (offset + chunkSize < bytes.length) ? offset + chunkSize : bytes.length;
      await c.write(bytes.sublist(offset, end), withoutResponse: withoutResponse);
      if (end < bytes.length) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }
  }
}

/// ESC/POS raster 编码器（GS v 0）：纯字节拼装，无第三方依赖。
/// 输入 [monoPixels] 为按行展开的单色点阵（0=黑，255=白），长度 = widthDots * heightDots。
class EscPosRasterEncoder {
  static const int init = 0x1B;
  static const int at = 0x40;
  static const int gs = 0x1D;
  static const int v = 0x76;
  static const int zero = 0x30;
  static const int feedCmd = 0x1B;
  static const int feedD = 0x64;

  /// 生成一条完整打印指令：初始化 + GS v 0 位图 + 走纸 4 行。
  static Uint8List encode(Uint8List monoPixels, int widthDots, int heightDots) {
    if (widthDots <= 0 || heightDots <= 0) {
      throw ArgumentError('widthDots/heightDots 必须为正数');
    }
    if (monoPixels.length != widthDots * heightDots) {
      throw ArgumentError('点阵长度与宽高不匹配');
    }
    final widthBytes = (widthDots + 7) >> 3;
    final dots = _packBits(monoPixels, widthDots, heightDots, widthBytes);
    final out = BytesBuilder()
      ..add([init, at]) // ESC @ 初始化
      ..add(_gsV0Header(widthBytes, heightDots))
      ..add(dots)
      ..add([feedCmd, feedD, 0x04]); // ESC d 4 走纸
    return out.toBytes();
  }

  /// 仅 GS v 0 指令头（便于单测断言）：1D 76 30 00 xL xH yL yH。
  static List<int> gsV0Header(int widthBytes, int heightDots) =>
      _gsV0Header(widthBytes, heightDots);

  static List<int> _gsV0Header(int widthBytes, int heightDots) => [
        gs,
        v,
        zero,
        0x00,
        widthBytes & 0xFF,
        (widthBytes >> 8) & 0xFF,
        heightDots & 0xFF,
        (heightDots >> 8) & 0xFF,
      ];

  /// 按行打包成 ESC/POS 位图字节：bit7 为行内最左点，1=黑点。
  static Uint8List packBits(Uint8List monoPixels, int widthDots, int heightDots) =>
      _packBits(monoPixels, widthDots, heightDots, (widthDots + 7) >> 3);

  static Uint8List _packBits(
    Uint8List monoPixels,
    int widthDots,
    int heightDots,
    int widthBytes,
  ) {
    final result = Uint8List(widthBytes * heightDots);
    for (var y = 0; y < heightDots; y++) {
      for (var x = 0; x < widthDots; x++) {
        if (monoPixels[y * widthDots + x] == 0) {
          result[y * widthBytes + (x >> 3)] |= 0x80 >> (x & 7);
        }
      }
    }
    return result;
  }
}

/// 灰度图 → 1-bit 黑白点阵（0=黑，255=白），纯函数便于单测。
Uint8List thresholdToBitmap(
  Uint8List gray,
  int width,
  int height, {
  int threshold = 160,
}) {
  if (gray.length != width * height) {
    throw ArgumentError('灰度长度与宽高不匹配');
  }
  final out = Uint8List(width * height);
  for (var i = 0; i < gray.length; i++) {
    out[i] = gray[i] < threshold ? 0 : 255;
  }
  return out;
}

/// 按 180B 上限分包（供单测验证边界）。
List<Uint8List> splitEscPosPackets(Uint8List bytes, {int maxChunk = 180}) {
  if (maxChunk <= 0) throw ArgumentError('maxChunk 必须为正数');
  final out = <Uint8List>[];
  for (var i = 0; i < bytes.length; i += maxChunk) {
    final end = (i + maxChunk < bytes.length) ? i + maxChunk : bytes.length;
    out.add(bytes.sublist(i, end));
  }
  return out;
}

/// 渲染层：把已布局的 ThermalLabelCard 截图 → 灰度 → 1-bit 点阵。
class ThermalLabelRenderer {
  static Future<Uint8List> renderBitmap(
    GlobalKey boundaryKey, {
    int threshold = 160,
  }) async {
    final ctx = boundaryKey.currentContext;
    if (ctx == null) throw StateError('热敏标签尚未渲染');
    final boundary = ctx.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) throw StateError('热敏标签未挂到渲染树');
    final ui.Image rendered = await boundary.toImage(pixelRatio: 1.0);
    final byteData = await rendered.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (byteData == null) throw StateError('热敏标签截图失败');
    final w = rendered.width;
    final h = rendered.height;
    final rgba = img.Image.fromBytes(
      width: w,
      height: h,
      bytes: byteData.buffer,
      numChannels: 4,
    );
    final gray = img.grayscale(rgba);
    final grayBytes = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        grayBytes[y * w + x] = gray.getPixel(x, y).r.toInt().clamp(0, 255);
      }
    }
    return thresholdToBitmap(grayBytes, w, h, threshold: threshold);
  }
}

/// 热敏打印服务（单例）：权限、扫描、配对记忆、渲染与打印。
class ThermalPrinterService {
  ThermalPrinterService({BleThermalTransport? transport, PrefsStore? prefs})
      : transport = transport ?? BleThermalTransport(),
        _prefs = prefs ?? PrefsStore();

  static final ThermalPrinterService instance = ThermalPrinterService();

  final BleThermalTransport transport;
  final PrefsStore _prefs;

  String? _pairedMac;
  String? get pairedMac => _pairedMac;
  bool get isConnected => transport.isConnected;

  Future<void> init() async {
    _pairedMac = await _prefs.getThermalPrinterMac();
  }

  /// 运行时蓝牙权限申请（Android 12+ neverForLocation；Android 11- 补定位）。
  static Future<bool> ensurePermissions() async {
    final scan = await Permission.bluetoothScan.request();
    final connect = await Permission.bluetoothConnect.request();
    if (Platform.isAndroid && (!scan.isGranted || !connect.isGranted)) {
      await Permission.locationWhenInUse.request();
    }
    return scan.isGranted && connect.isGranted;
  }

  Future<List<ThermalDevice>> scanDevices() async {
    if (!await ensurePermissions()) {
      throw StateError('需要蓝牙权限才能搜索热敏打印机，请在系统设置中开启');
    }
    return transport.scan();
  }

  /// 配对并写入本机 MAC；连接失败不写记忆。
  Future<void> pair(ThermalDevice device) async {
    if (!await ensurePermissions()) {
      throw StateError('需要蓝牙权限才能连接热敏打印机');
    }
    await transport.connect(device.mac);
    _pairedMac = device.mac;
    await _prefs.setThermalPrinterMac(device.mac);
  }

  /// 静默重连已记忆设备（超时 3s，失败不弹窗、不影响系统打印）。
  Future<bool> ensureConnected() async {
    if (transport.isConnected) return true;
    _pairedMac ??= await _prefs.getThermalPrinterMac();
    final mac = _pairedMac;
    if (mac == null || mac.isEmpty) return false;
    try {
      await transport.connect(mac).timeout(const Duration(seconds: 3));
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> disconnect() => transport.disconnect();

  Future<void> clearPairing() async {
    await disconnect();
    _pairedMac = null;
    await _prefs.setThermalPrinterMac('');
  }

  /// 打印一张自检标签（配对成功反馈）。
  Future<void> printSelfTest() async {
    const width = 384;
    const height = 64;
    final pixels = Uint8List.fromList(List<int>.filled(width * height, 255));
    // 画一条 4px 黑线（0=黑）用于确认走纸与加热正常
    for (var y = 8; y < 12; y++) {
      for (var x = 20; x < width - 20; x++) {
        pixels[y * width + x] = 0;
      }
    }
    await transport.write(EscPosRasterEncoder.encode(pixels, width, height));
  }

  /// 打印一组已二值化的标签点阵；逐张检查取消，返回成功张数。
  Future<int> printBitmaps(
    List<Uint8List> bitmaps, {
    int widthDots = 384,
    bool Function()? isCancelled,
  }) async {
    var printed = 0;
    for (final bm in bitmaps) {
      if (isCancelled?.call() == true) break;
      final height = bm.length ~/ widthDots;
      await transport.write(EscPosRasterEncoder.encode(bm, widthDots, height));
      printed++;
    }
    return printed;
  }
}
