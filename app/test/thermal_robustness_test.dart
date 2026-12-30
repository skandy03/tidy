import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/services/prefs_store.dart';
import 'package:tidy/services/thermal_printer_service.dart';

/// 可注入的假 BLE 传输层：记录写入次数 / 连接的 MAC，支持按第 N 次失败。
class _FakeTransport extends BleThermalTransport {
  int writes = 0;
  int connectCalls = 0;
  int failAfter = -1; // -1 永不失败；>=0 表示第 (failAfter+1) 次 write 起抛错
  final List<String> connectedMacs = [];

  @override
  bool get isConnected => false;

  @override
  Future<String?> connect(String mac, {String? preferredUuid}) async {
    connectCalls++;
    connectedMacs.add(mac);
    return '0000ff02-0000-1000-8000-00805f9b34fb';
  }

  @override
  Future<void> disconnect() async {}

  @override
  Future<void> write(Uint8List bytes) async {
    writes++;
    if (failAfter >= 0 && writes > failAfter) {
      throw StateError('ble write failed');
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('P3-3 SDK 与权限判定（纯函数）', () {
    test('parseAndroidSdk：解析 `version 14 (SDK 34)` 形态', () {
      expect(ThermalPrinterService.parseAndroidSdk('version 14 (SDK 34)'), 34);
      expect(ThermalPrinterService.parseAndroidSdk('version 12 (SDK 31)'), 31);
      expect(ThermalPrinterService.parseAndroidSdk('version 11 (SDK 30)'), 30);
      expect(ThermalPrinterService.parseAndroidSdk('Windows 10 22H2 (Build 22621)'), isNull);
    });

    test('needsLocationPermission：≤30 需要定位，12+ 不需要', () {
      expect(ThermalPrinterService.needsLocationPermission(29), isTrue);
      expect(ThermalPrinterService.needsLocationPermission(30), isTrue);
      expect(ThermalPrinterService.needsLocationPermission(31), isFalse);
      expect(ThermalPrinterService.needsLocationPermission(34), isFalse);
    });

    test('bluetoothReady：≤30 拒绝定位返回 false', () {
      expect(
        ThermalPrinterService.bluetoothReady(
          scanGranted: true,
          connectGranted: true,
          sdk: 30,
          locationGranted: false,
        ),
        isFalse,
      );
    });

    test('bluetoothReady：12+ 不申请定位（未授定位也通过）', () {
      expect(
        ThermalPrinterService.bluetoothReady(
          scanGranted: true,
          connectGranted: true,
          sdk: 34,
          locationGranted: false,
        ),
        isTrue,
      );
    });

    test('bluetoothReady：扫描/连接未授 false；iOS 无需定位', () {
      expect(
        ThermalPrinterService.bluetoothReady(
          scanGranted: false,
          connectGranted: true,
          sdk: 30,
          locationGranted: true,
        ),
        isFalse,
      );
      expect(
        ThermalPrinterService.bluetoothReady(
          scanGranted: true,
          connectGranted: false,
          sdk: 30,
          locationGranted: true,
        ),
        isFalse,
      );
      // iOS：即使定位未授也通过（只有 Android ≤30 才要求定位）
      expect(
        ThermalPrinterService.bluetoothReady(
          scanGranted: true,
          connectGranted: true,
          sdk: 30,
          locationGranted: false,
          isAndroid: false,
        ),
        isTrue,
      );
    });
  });

  group('P3-4 特征白名单选择', () {
    test('pickWritableUuid：记忆 UUID 优先（大小写不敏感）', () {
      const candidates = ['deadbeef', '0000ff02-0000-1000-8000-00805f9b34fb'];
      expect(BleThermalTransport.pickWritableUuid(candidates, 'DEADBEEF'), 'deadbeef');
    });

    test('pickWritableUuid：白名单按序优先于兜底首个', () {
      const candidates = ['deadbeef', '0000ff02-0000-1000-8000-00805f9b34fb'];
      expect(
        BleThermalTransport.pickWritableUuid(candidates, null),
        '0000ff02-0000-1000-8000-00805f9b34fb',
      );
    });

    test('pickWritableUuid：未知候选兜底首个；空返回 null', () {
      expect(BleThermalTransport.pickWritableUuid(['deadbeef', 'cafebabe'], null), 'deadbeef');
      expect(BleThermalTransport.pickWritableUuid([], null), isNull);
    });
  });

  group('P3-4 printBitmaps 三元组与取消', () {
    List<Uint8List> bitmaps(int n) =>
        List<Uint8List>.generate(n, (_) => Uint8List(384 * 4));

    test('中途取消：返回 (1,0,true)，且只发送 1 张', () async {
      final transport = _FakeTransport();
      final svc = ThermalPrinterService(transport: transport, permissions: () async => true);
      var n = 0;
      final result = await svc.printBitmaps(
        bitmaps(3),
        isCancelled: () => ++n > 1, // 第 2 张前取消
      );
      expect(result.$1, 1);
      expect(result.$2, 0);
      expect(result.$3, isTrue);
      expect(transport.writes, 1);
    });

    test('写入失败计入 failed，不取消', () async {
      final transport = _FakeTransport()..failAfter = 1; // 第 2 张起失败
      final svc = ThermalPrinterService(transport: transport, permissions: () async => true);
      final result = await svc.printBitmaps(bitmaps(3));
      expect(result.$1, 1);
      expect(result.$2, 2);
      expect(result.$3, isFalse);
    });

    test('全部成功：返回 (n,0,false)', () async {
      final transport = _FakeTransport();
      final svc = ThermalPrinterService(transport: transport, permissions: () async => true);
      final result = await svc.printBitmaps(bitmaps(3));
      expect(result, (3, 0, false));
      expect(transport.writes, 3);
    });
  });

  group('P3-4 配对记忆与回滚', () {
    const device = ThermalDevice(name: '测试机', mac: 'AA:BB:CC:DD:EE:FF');

    test('配对成功：自检通过后写记忆并记录特征 UUID', () async {
      SharedPreferences.setMockInitialValues({});
      final transport = _FakeTransport();
      final svc = ThermalPrinterService(
        transport: transport,
        permissions: () async => true,
        prefs: PrefsStore(),
      );
      await svc.pair(device);
      expect(svc.pairedMac, 'AA:BB:CC:DD:EE:FF');
      expect(await PrefsStore().getThermalPrinterMac(), 'AA:BB:CC:DD:EE:FF');
      expect(
        await PrefsStore().getThermalFeatureUuid(),
        '0000ff02-0000-1000-8000-00805f9b34fb',
      );
    });

    test('配对失败（自检 write 抛错）：记忆不落盘、已配对清空', () async {
      SharedPreferences.setMockInitialValues({});
      final transport = _FakeTransport()..failAfter = 0; // 自检第一次 write 就失败
      final svc = ThermalPrinterService(
        transport: transport,
        permissions: () async => true,
        prefs: PrefsStore(),
      );
      await expectLater(svc.pair(device), throwsA(isA<StateError>()));
      expect(svc.pairedMac, isNull);
      expect(await PrefsStore().getThermalPrinterMac(), '');
    });

    test('权限未授：直接抛错且不连接', () async {
      SharedPreferences.setMockInitialValues({});
      final transport = _FakeTransport();
      final svc = ThermalPrinterService(
        transport: transport,
        permissions: () async => false,
        prefs: PrefsStore(),
      );
      // v1.15.0 R18：权限未授改抛结构化 ThermalPermissionDenied
      await expectLater(
          svc.pair(device), throwsA(isA<ThermalPermissionDenied>()));
      expect(transport.connectCalls, 0);
      expect(await PrefsStore().getThermalPrinterMac(), '');
    });
  });
}
