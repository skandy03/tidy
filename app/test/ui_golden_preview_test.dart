// v1.15.0 R12①/G19：Golden 换真实页 + 场景矩阵。
//
// 旧版（v1.14.0 批次 6）用 `_screen()` 手写合成 mock 渲染 5 屏 × 浅/深 = 10 张；
// 本版改为：本地假后端（真实 HTTP）+ 真实 Provider 装配 + 真实 HomePage 外壳
// （含底部 NavigationBar），5 个一级入口 × 浅/深 = 10 张（沿用 `docs/images/`
// 原文件名）；另加 G19 场景矩阵 4 场景 × 浅/深 = 8 张（`scene_*.png`）。
//
// G19 覆盖项：今日待办四态（非零 = home_*；全 0 折叠 = scene_home_zero_*；
// 无借出三格 = scene_home_noloan_*；价格模式 = scene_home_price_*）、空态
// （scene_home_empty_*）、借出角标与长名称（默认首页即含）、无图边界（默认首页
// 全部无图走分类图标回退）。
//
// 出图：flutter test --no-pub --tags ui_golden --update-goldens
// 常规门禁用 --exclude-tags ui_golden 隔离，不依赖出图环境字体路径。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tidy/pages/home_page.dart';
import 'package:tidy/providers/ai_provider.dart';
import 'package:tidy/providers/attribute_provider.dart';
import 'package:tidy/providers/category_provider.dart';
import 'package:tidy/providers/family_ai_provider.dart';
import 'package:tidy/providers/family_barcode_provider.dart';
import 'package:tidy/providers/house_provider.dart';
import 'package:tidy/providers/inventory_provider.dart';
import 'package:tidy/providers/item_provider.dart';
import 'package:tidy/providers/loan_provider.dart';
import 'package:tidy/providers/notification_provider.dart';
import 'package:tidy/providers/server_settings_provider.dart';
import 'package:tidy/providers/settings_provider.dart';
import 'package:tidy/providers/space_provider.dart';
import 'package:tidy/providers/tag_provider.dart';
import 'package:tidy/theme/app_theme.dart';

import 'golden_fixture.dart';

/// Golden 基线跨平台字体光栅化不同（Windows/Linux Skia hinting/AA 差异），
/// 基准按运行平台分目录；Windows 基准留在 docs/images/ 原位不动，
/// Linux（CI runner）基准放 docs/images/golden/linux/，文件名两平台一致。
final String _goldenBase =
    Platform.isLinux ? '../../docs/images/golden/linux/' : '../../docs/images/';

Future<void> _loadPreviewFonts() async {
  final cn = FontLoader('Noto Sans SC')
    ..addFont(rootBundle.load('assets/fonts/NotoSansSC-Regular.ttf'));
  await cn.load();

  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot == null || flutterRoot.isEmpty) {
    throw StateError('FLUTTER_ROOT is required for ui_golden MaterialIcons');
  }
  final iconFile = File(
    '$flutterRoot/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
  );
  if (!iconFile.existsSync()) {
    throw StateError('MaterialIcons font missing: ${iconFile.path}');
  }
  final bytes = await iconFile.readAsBytes();
  final icons = FontLoader('MaterialIcons')
    ..addFont(Future.value(ByteData.sublistView(Uint8List.fromList(bytes))));
  await icons.load();
}

/// v1.16 V1-1c：按钮三类与导航栏标签的 textStyle 在 AppTheme.build 时就
/// 写进样式对象，不随 textTheme 走；这里补预览中文字体，避免出 ▯▯ 方块。
TextStyle? _zhFont(TextStyle? style) =>
    style?.apply(fontFamily: 'Noto Sans SC');

ButtonStyle? _zhButtonStyle(ButtonStyle? style) {
  final textStyle = style?.textStyle;
  if (style == null || textStyle == null) return style;
  return style.copyWith(
    textStyle: WidgetStateProperty.resolveWith<TextStyle?>(
      (states) => _zhFont(textStyle.resolve(states)),
    ),
  );
}

WidgetStateProperty<TextStyle?>? _zhLabelStyle(
  WidgetStateProperty<TextStyle?>? labelStyle,
) {
  if (labelStyle == null) return null;
  return WidgetStateProperty.resolveWith<TextStyle?>(
    (states) => _zhFont(labelStyle.resolve(states)),
  );
}

ThemeData _previewTheme(Brightness brightness) {
  final base = AppTheme.build(brightness);
  final zh = base.textTheme.apply(fontFamily: 'Noto Sans SC');
  // v1.14.2 R12②：AppBar/SnackBar/Dialog 另行取用主题字阶，
  // 只 apply textTheme 会让标题栏中文渲染成 ▯▯ 方块。
  // v1.16 V1-1c：按钮三类 / navigationBar 标签同理，逐槽位补中文字体。
  return base.copyWith(
    textTheme: zh,
    appBarTheme: base.appBarTheme.copyWith(titleTextStyle: zh.titleLarge),
    snackBarTheme: base.snackBarTheme.copyWith(contentTextStyle: zh.bodyMedium),
    dialogTheme: base.dialogTheme.copyWith(
      titleTextStyle: zh.titleLarge,
      contentTextStyle: zh.bodyMedium,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: _zhButtonStyle(base.filledButtonTheme.style),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: _zhButtonStyle(base.outlinedButtonTheme.style),
    ),
    textButtonTheme: TextButtonThemeData(
      style: _zhButtonStyle(base.textButtonTheme.style),
    ),
    navigationBarTheme: base.navigationBarTheme.copyWith(
      labelTextStyle: _zhLabelStyle(base.navigationBarTheme.labelTextStyle),
    ),
  );
}

Widget _realShell(
  GoldenFixture f,
  Brightness brightness, {
  double textScale = 1.0,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<ServerSettingsProvider>.value(value: f.server),
      ChangeNotifierProvider<HouseProvider>.value(value: f.house),
      ChangeNotifierProvider<SpaceProvider>.value(value: f.space),
      ChangeNotifierProvider<ItemProvider>.value(value: f.items),
      ChangeNotifierProvider<CategoryProvider>.value(value: f.categories),
      ChangeNotifierProvider<TagProvider>.value(value: f.tags),
      ChangeNotifierProvider<AttributeProvider>.value(value: f.attributes),
      ChangeNotifierProvider<SettingsProvider>.value(value: f.settings),
      ChangeNotifierProvider<LoanProvider>.value(value: f.loans),
      ChangeNotifierProvider<InventoryProvider>.value(value: f.inventory),
      ChangeNotifierProvider<AiProviderProvider>.value(value: f.aiProviders),
      ChangeNotifierProvider<FamilyAiProvider>.value(value: f.familyAi),
      ChangeNotifierProvider<FamilyBarcodeProvider>.value(value: f.familyBarcode),
      ChangeNotifierProvider<NotificationProvider>.value(value: f.notifications),
    ],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: _previewTheme(brightness),
      // v1.15.3 C4：1.3× 字号 Golden 走与生产一致的 builder 注入口；
      // 1.0× 时不包 builder，保证既有 18 张基线逐像素不变。
      builder: textScale == 1.0
          ? null
          : (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(textScale)),
                child: child!,
              ),
      home: const HomePage(),
    ),
  );
}

/// 真实页面的首帧后还有异步加载（Provider 刷新 / 待购数 FutureBuilder /
/// 250ms 搜索防抖），用 runAsync + pump 交替推进，直到 UI 稳定。
Future<void> _settle(WidgetTester tester, {int rounds = 16}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 40));
    });
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// 冲掉 HttpClient 空闲连接挂在 fake 时钟上的 15s 定时器并关掉假后端。
Future<void> _closeFixture(WidgetTester tester, GoldenFixture f) async {
  await tester.pump(const Duration(seconds: 20));
  await tester.runAsync(() async {
    await f.http.close(force: true);
  });
}

Future<void> _shoot(
  WidgetTester tester,
  GoldenFixture f,
  Brightness brightness, {
  String? tabLabel,
  required String goldenPath,
  double textScale = 1.0,
}) async {
  // 逻辑视口 390×844 @2.0x → 780×1688 PNG
  tester.view.physicalSize = const Size(780, 1688);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(_realShell(f, brightness, textScale: textScale));
  await _settle(tester);
  if (tabLabel != null) {
    // NavigationBar 文案与页面标题可能同名，限定在底栏里找。
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(tabLabel),
      ),
    );
    await _settle(tester);
  }
  await expectLater(find.byType(MaterialApp), matchesGoldenFile(goldenPath));
  await _closeFixture(tester, f);
}

Future<GoldenFixture> _build({
  bool empty = false,
  bool calm = false,
  bool loansEnabled = true,
  String displayMode = 'default',
}) {
  return buildGoldenFixture(
    empty: empty,
    calm: calm,
    loansEnabled: loansEnabled,
    displayMode: displayMode,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // 本地假服务器走真实网络：关闭测试绑定的 400 拦截
  HttpOverrides.global = null;

  setUpAll(() async {
    await _loadPreviewFonts();
  });

  // ---- 5 个一级入口 × 浅/深 = 10 张（docs/images/ 原文件名不变）----
  const tabs = <String, String>{
    'home': '首页',
    'space': '空间',
    'entry': '录入',
    'stats': '统计',
    'profile': '我的',
  };
  for (final entry in tabs.entries) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'Golden 真实页 ${entry.key} / ${brightness.name}',
        (tester) async {
          final f = await tester.runAsync(_build);
          await _shoot(
            tester,
            f!,
            brightness,
            tabLabel: entry.key == 'home' ? null : entry.value,
            goldenPath: '$_goldenBase${entry.key}_${brightness.name}.png',
          );
        },
        tags: 'ui_golden',
      );
    }
  }

  // ---- G19 场景矩阵（今日待办四态 + 空态）× 浅/深 = 8 张 ----
  const scenes = <String, Map<String, Object>>{
    // 全 0 折叠为单行「今天没有需要处理的物品」
    'home_zero': {'calm': true},
    // 关闭借出模块 → 三格（无「借出未还」）
    'home_noloan': {'loansEnabled': false},
    // 价格模式 → 四格下方出现今日价格卡
    'home_price': {'displayMode': 'price'},
    // 空态：无物品
    'home_empty': {'empty': true},
  };
  for (final entry in scenes.entries) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'Golden 场景 ${entry.key} / ${brightness.name}',
        (tester) async {
          final f = await tester.runAsync(
            () => _build(
              empty: entry.value['empty'] == true,
              calm: entry.value['calm'] == true,
              loansEnabled: entry.value['loansEnabled'] != false,
              displayMode: entry.value['displayMode'] as String? ?? 'default',
            ),
          );
          await _shoot(
            tester,
            f!,
            brightness,
            goldenPath: '${_goldenBase}scene_${entry.key}_${brightness.name}.png',
          );
        },
        tags: 'ui_golden',
      );
    }
  }

  // ---- v1.15.3 C4：1.3× 无障碍字号 7 场景 × 浅/深 = 14 张 ----
  const a11yScenes = <String, Map<String, Object>>{
    'home': {},
    'space': {'tab': '空间'},
    'entry': {'tab': '录入'},
    'stats': {'tab': '统计'},
    'profile': {'tab': '我的'},
    'home_zero': {'calm': true},
    'home_empty': {'empty': true},
  };
  for (final entry in a11yScenes.entries) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'Golden 1.3× ${entry.key} / ${brightness.name}',
        (tester) async {
          final f = await tester.runAsync(
            () => _build(
              empty: entry.value['empty'] == true,
              calm: entry.value['calm'] == true,
            ),
          );
          await _shoot(
            tester,
            f!,
            brightness,
            tabLabel: entry.value['tab'] as String?,
            textScale: 1.3,
            goldenPath: '${_goldenBase}a11y/scale13_${entry.key}_${brightness.name}.png',
          );
        },
        tags: 'ui_golden',
      );
    }
  }
}
