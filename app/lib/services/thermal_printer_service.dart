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

  /// 常见 ESC/POS 热敏机「可写特征」UUID 白名单（小写比较，按优先级排序）。
  static const List<String> writableFeatureUuids = [
    '0000ff02-0000-1000-8000-00805f9b34fb',
    '0000af00-c000-1000-8000-00805f9b34fb',
    '0000ff04-0000-1000-8000-00805f9b34fb',
    '0000ff01-0000-1000-8000-00805f9b34fb',
  ];

  /// 打印机 Service UUID：收集候选特征时优先探该 service。
  static const String printerServiceUuid = '000018f0-0000-1000-8000-00805f9b34fb';

  /// 特征选择（纯函数，便于单测）：上次记忆的 UUID 优先 → 白名单按序 → 兜底首个。
  /// [candidates] 为已发现的可写特征 UUID（小写）；无候选返回 null。
  static String? pickWritableUuid(List<String> candidates, String? preferredUuid) {
    final prefer = preferredUuid?.toLowerCase();
    if (prefer != null && prefer.isNotEmpty && candidates.contains(prefer)) {
      return prefer;
    }
    for (final uuid in writableFeatureUuids) {
      if (candidates.contains(uuid)) return uuid;
    }
    return candidates.isEmpty ? null : candidates.first;
  }

  /// 连接设备并按优先级选特征；返回选中特征 UUID（供上层记忆，下次直连复现）。
  Future<String?> connect(String mac, {String? preferredUuid}) async {
    if (isConnected && _device?.remoteId.str == mac) {
      return _writable?.uuid.str.toLowerCase();
    }
    await disconnect();
    final device = BluetoothDevice.fromId(mac);
    await device.connect(timeout: const Duration(seconds: 15));
    final services = await device.discoverServices(timeout: 15);
    // v1.13.0 F：不再盲取第一个可写特征——打印机 service 排前，保证白名单特征先被选中
    final ordered = [...services]
      ..sort((a, b) => _serviceRank(a).compareTo(_serviceRank(b)));
    final candidates = <String>[];
    for (final s in ordered) {
      for (final c in s.characteristics) {
        if (c.properties.write || c.properties.writeWithoutResponse) {
          candidates.add(c.uuid.str.toLowerCase());
        }
      }
    }
    final chosenUuid = pickWritableUuid(candidates, preferredUuid);
    if (chosenUuid == null) {
      await device.disconnect();
      throw StateError('未找到可写 BLE 特征，请确认打印机支持 ESC/POS');
    }
    BluetoothCharacteristic? chosen;
    for (final s in ordered) {
      for (final c in s.characteristics) {
        if (c.uuid.str.toLowerCase() == chosenUuid) {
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
    return chosenUuid;
  }

  /// 打印机 service 排前（0），其余排后（1）。
  static int _serviceRank(BluetoothService s) =>
      s.uuid.str.toLowerCase() == printerServiceUuid ? 0 : 1;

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
  /// v1.13.0 F：分包统一走 [splitEscPosPackets]，不再手写一份切片逻辑。
  Future<void> write(Uint8List bytes) async {
    final c = _writable;
    if (c == null || _device == null || !_device!.isConnected) {
      throw StateError('热敏打印机未连接');
    }
    final withoutResponse = !c.properties.write && c.properties.writeWithoutResponse;
    final packets = splitEscPosPackets(bytes);
    for (var i = 0; i < packets.length; i++) {
      await c.write(packets[i], withoutResponse: withoutResponse);
      if (i + 1 < packets.length) {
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
    try {
      final byteData = await rendered.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (byteData == null) throw StateError('热敏标签截图失败');
      final w = rendered.width;
      final h = rendered.height;
      // image 4.13.1 的 fromBytes 接 ByteBuffer 且无 offsetInBytes：
      // 当 ByteData 是更大 buffer 的视图时复制出 offset=0 的独立 buffer，避免读偏
      final rawBuffer = byteData.offsetInBytes == 0 &&
              byteData.lengthInBytes == byteData.buffer.lengthInBytes
          ? byteData.buffer
          : Uint8List.fromList(
              byteData.buffer.asUint8List(byteData.offsetInBytes, byteData.lengthInBytes),
            ).buffer;
      final rgba = img.Image.fromBytes(
        width: w,
        height: h,
        bytes: rawBuffer,
        numChannels: 4,
      );
      // v1.14.0 S14：透明底先混白再灰度（img.grayscale 忽略 Alpha 会把透明底打成纯黑）
      final grayBytes = Uint8List(w * h);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final p = rgba.getPixel(x, y);
          final a = (p.a.toDouble() / 255.0).clamp(0.0, 1.0);
          final r = p.r.toDouble() * a + 255.0 * (1.0 - a);
          final g = p.g.toDouble() * a + 255.0 * (1.0 - a);
          final b = p.b.toDouble() * a + 255.0 * (1.0 - a);
          grayBytes[y * w + x] = (0.299 * r + 0.587 * g + 0.114 * b)
              .round()
              .clamp(0, 255);
        }
      }
      return thresholdToBitmap(grayBytes, w, h, threshold: threshold);
    } finally {
      // v1.14.0 S14：ui.Image 属原生内存，必须释放
      rendered.dispose();
    }
  }
}

/// 热敏打印服务（单例）：权限、扫描、配对记忆、渲染与打印。
class ThermalPrinterService {
  ThermalPrinterService({
    BleThermalTransport? transport,
    PrefsStore? prefs,
    Future<bool> Function()? permissions,
  }) : transport = transport ?? BleThermalTransport(),
        _prefs = prefs ?? PrefsStore(),
        _permissions = permissions ?? ensurePermissions;

  static final ThermalPrinterService instance = ThermalPrinterService();

  final BleThermalTransport transport;
  final PrefsStore _prefs;

  /// 权限检查注入点：默认走 [ensurePermissions]，单测可注入固定结果。
  final Future<bool> Function() _permissions;

  String? _pairedMac;
  String? get pairedMac => _pairedMac;
  bool get isConnected => transport.isConnected;

  Future<void> init() async {
    _pairedMac = await _prefs.getThermalPrinterMac();
  }

  /// 解析 Android SDK：`Platform.operatingSystemVersion` 形如 `version 14 (SDK 34)`。
  /// 解析不到返回 null，由调用方按 12+ 处理（不申请定位）。
  static int? parseAndroidSdk(String osVersion) {
    final m = RegExp(r'SDK (\d+)').firstMatch(osVersion);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  /// 当前 Android SDK；非 Android 或解析失败一律按 12+ 处理。
  static int androidSdkVersion() {
    if (!Platform.isAndroid) return 12;
    return parseAndroidSdk(Platform.operatingSystemVersion) ?? 12;
  }

  /// ≤30（Android 11 及以下）扫描 BLE 需要定位权限；12+ 不再需要。
  static bool needsLocationPermission(int sdk) => sdk <= 30;

  /// 权限齐备判定（纯函数，便于单测）。
  ///
  /// Android ≤30 必须已授权定位；12+ 不申请定位。
  static bool bluetoothReady({
    required bool scanGranted,
    required bool connectGranted,
    required int sdk,
    bool locationGranted = false,
    bool isAndroid = true,
  }) {
    if (!scanGranted || !connectGranted) return false;
    if (isAndroid && needsLocationPermission(sdk) && !locationGranted) return false;
    return true;
  }

  /// v1.15.0 R18：权限未就绪的结构化异常（替代面板里对中文 `contains('权限')` 的猜测）。
  static const ThermalPermissionDenied permissionDenied = ThermalPermissionDenied(
    '需要蓝牙权限（Android 11 及以下还需定位权限）；若曾拒绝，请到系统设置中开启',
  );

  /// 权限未就绪提示：含「权限」关键词，配对面板据此显示「前往系统设置」入口。
  /// （permanentlyDenied 时 request() 不再弹框，只能引导去设置页手动开。）
  static String permissionHint() =>
      '需要蓝牙权限（Android 11 及以下还需定位权限）；若曾拒绝，请到系统设置中开启';

  /// 运行时蓝牙权限申请（v1.13.0 F：按 SDK 分流定位权限并校验结果）。
  static Future<bool> ensurePermissions() async {
    final scan = await Permission.bluetoothScan.request();
    final connect = await Permission.bluetoothConnect.request();
    var sdk = 12;
    var locationGranted = false;
    if (Platform.isAndroid) {
      sdk = androidSdkVersion();
      if (needsLocationPermission(sdk)) {
        final loc = await Permission.locationWhenInUse.request();
        locationGranted = loc.isGranted;
      }
    }
    return bluetoothReady(
      scanGranted: scan.isGranted,
      connectGranted: connect.isGranted,
      sdk: sdk,
      locationGranted: locationGranted,
      isAndroid: Platform.isAndroid,
    );
  }

  Future<List<ThermalDevice>> scanDevices() async {
    if (!await _permissions()) {
      throw permissionDenied;
    }
    return transport.scan();
  }

  /// 连接并记住上次选中的特征 UUID（同机复现，避免每次盲取第一个可写特征）。
  Future<void> _connectWithMemory(String mac) async {
    final uuid = await transport.connect(
      mac,
      preferredUuid: await _prefs.getThermalFeatureUuid(),
    );
    if (uuid != null) await _prefs.setThermalFeatureUuid(uuid);
  }

  /// 配对：连接设备 + 打印自检标签，**自检成功后才写入本机记忆**。
  /// 自检失败时断开并清空记忆，不留「已配对却连不上」的假象。
  Future<void> pair(ThermalDevice device) async {
    if (!await _permissions()) {
      throw permissionDenied;
    }
    await _connectWithMemory(device.mac);
    try {
      await printSelfTest();
    } catch (e) {
      await clearPairing();
      rethrow;
    }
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
      await _connectWithMemory(mac).timeout(const Duration(seconds: 3));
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

  /// 打印一组已二值化的标签点阵。
  ///
  /// 返回 `(printed, failed, cancelled)`：成功张数 / 失败张数 / 是否中途取消。
  /// 取消后不再发送后续标签（v1.7.25 D-4 A 取消即停口径）。
  /// v1.15.0 R19：`onProgress` 逐张回调「已处理张数（1 基）」，供 UI 显示「正在打印 i/N」。
  Future<(int, int, bool)> printBitmaps(
    List<Uint8List> bitmaps, {
    int widthDots = 384,
    bool Function()? isCancelled,
    void Function(int processed)? onProgress,
  }) async {
    var printed = 0;
    var failed = 0;
    var cancelled = false;
    for (final bm in bitmaps) {
      if (isCancelled?.call() == true) {
        cancelled = true;
        break;
      }
      final height = bm.length ~/ widthDots;
      try {
        await transport.write(EscPosRasterEncoder.encode(bm, widthDots, height));
        printed++;
      } catch (_) {
        failed++;
      }
      // v1.15.0 R19：逐张进度（成功与失败都算「已处理」）
      onProgress?.call(printed + failed);
    }
    return (printed, failed, cancelled);
  }
}

/// v1.15.0 R18：权限未就绪（结构化原因，配对面板据此给「前往系统设置」入口）。
class ThermalPermissionDenied implements Exception {
  const ThermalPermissionDenied(this.message);
  final String message;

  @override
  String toString() => message;
}
