import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/providers/family_barcode_provider.dart';
import 'package:tidy/providers/house_provider.dart';
import 'package:tidy/providers/settings_provider.dart';
import 'package:tidy/widgets/family_barcode_card.dart';

/// v1.13.0 F（P3-5）：慢网络 provider——fetchConfig 挂起直到测试放行。
/// 验证「load 完成 → 卡片回填服务端值而非默认值」。
class _SlowProvider extends FamilyBarcodeProvider {
  _SlowProvider(ApiClient api) : super(api);

  final Completer<void> gate = Completer<void>();

  @override
  Future<Map<String, dynamic>> fetchConfig(String houseId) async {
    await gate.future; // 模拟慢网络：等待放行
    return <String, dynamic>{
      'configured': true,
      'is_owner': true,
      'primary': 'rollapi',
      'backup': 'apibyte',
      'intl_enabled': false,
      'upc_enabled': true,
      'has_key': <String, dynamic>{},
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> pumpCard(WidgetTester tester, FamilyBarcodeProvider provider) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: SettingsProvider()),
          ChangeNotifierProvider<HouseProvider>.value(value: HouseProvider(ApiClient.instance)),
          ChangeNotifierProvider<FamilyBarcodeProvider>.value(value: provider),
        ],
        child: const MaterialApp(home: Scaffold(body: FamilyBarcodeCard())),
      ),
    );
    await tester.pump();
  }

  List<String?> dropdownValues(WidgetTester tester) => tester
      .widgetList<DropdownButton<String>>(find.byType(DropdownButton<String>))
      .map((b) => b.value)
      .toList();

  test('provider：load 完成 configVersion 递增并填充服务端值', () async {
    await ApiClient.instance.setToken('t');
    final provider = _SlowProvider(ApiClient.instance);
    expect(provider.configVersion, 0);
    expect(provider.primary, 'apizero'); // 初始默认

    final fut = provider.load('house1');
    expect(provider.primary, 'apizero'); // 未放行：仍是默认

    provider.gate.complete();
    await fut;
    expect(provider.configVersion, 1);
    expect(provider.primary, 'rollapi');
    expect(provider.backup, 'apibyte');
    expect(provider.upcEnabled, isTrue);
    expect(provider.intlEnabled, isFalse);
  });

  testWidgets('慢网络：加载完成后卡片显示服务端值而非默认值', (tester) async {
    // 卡片含 4 个 Key 输入框 + 下拉，默认 600px 视口会溢出；放大视口
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await ApiClient.instance.setToken('t');
    final provider = _SlowProvider(ApiClient.instance);
    await pumpCard(tester, provider);

    // 启动慢加载（未放行前 UI 为默认主源/备源）
    final fut = provider.load('house1');
    await tester.pump();
    expect(dropdownValues(tester), contains('apizero'));
    expect(dropdownValues(tester), contains('apizero-pro'));

    // 放行慢网络，等加载完成并重建
    provider.gate.complete();
    await fut;
    await tester.pumpAndSettle();

    // 服务端值回填：rollapi / apibyte 替换默认
    final vals = dropdownValues(tester);
    expect(vals, contains('rollapi'));
    expect(vals, contains('apibyte'));
    expect(vals, isNot(contains('apizero')));
    expect(vals, isNot(contains('apizero-pro')));
  });
}
