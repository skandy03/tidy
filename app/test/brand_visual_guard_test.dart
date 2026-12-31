// v1.15.0 批次 8 · U-E 品牌视觉守卫（A1/A2 色板 + A3 图标资源 + A4 深色启动屏）。
// ignore_for_file: deprecated_member_use
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/theme/app_theme.dart';
import 'package:tidy/theme/data_palette.dart';

const String _res = 'android/app/src/main/res';

double _luminance(Color c) {
  double lin(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
}

double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  group('A1/A2 色板（v1.15.0）', () {
    test('chartSeries 10 色：浅页底 / 深底均 ≥3:1', () {
      const light = Color(0xFFFAFAF7);
      const dark = Color(0xFF1E221E);
      expect(AppDataPalette.chartSeries.length, 10);
      final bad = <String>[];
      for (final c in AppDataPalette.chartSeries) {
        final onLight = _contrast(c, light);
        final onDark = _contrast(c, dark);
        if (onLight < 3.0 || onDark < 3.0) {
          bad.add('${c.value.toRadixString(16)} 浅 ${onLight.toStringAsFixed(2)} '
              '深 ${onDark.toStringAsFixed(2)}');
        }
      }
      expect(bad, isEmpty, reason: 'chartSeries 对比度不足：\n${bad.join('\n')}');
    });

    test('category 11 色 + 兜底：浅页底 / 深底均 ≥3:1', () {
      const light = Color(0xFFFAFAF7);
      const dark = Color(0xFF1E221E);
      expect(AppDataPalette.category.length, 11);
      final bad = <String>[];
      AppDataPalette.category.forEach((name, c) {
        if (_contrast(c, light) < 3.0 || _contrast(c, dark) < 3.0) bad.add(name);
      });
      if (_contrast(AppDataPalette.categoryFallback, light) < 3.0) bad.add('兜底');
      expect(bad, isEmpty, reason: 'category 对比度不足：$bad');
    });

    test('A1 新板 7 色已换值（不残留原 Material 旧值）', () {
      const old = <int>[
        0xFF2196F3, // blue
        0xFF4CAF50, // green
        0xFFFF9800, // orange
        0xFF9C27B0, // purple
        0xFF3F51B5, // indigo
        0xFFFFC107, // amber
        0xFF00BCD4, // cyan
      ];
      final cur = AppDataPalette.chartSeries.map((c) => c.value).toSet();
      for (final o in old) {
        expect(cur.contains(o), isFalse, reason: 'chartSeries 仍残留旧值 ${o.toRadixString(16)}');
      }
      // 不动的 3 色保留
      expect(cur.contains(0xFFF44336), isTrue);
      expect(cur.contains(0xFF009688), isTrue);
      expect(cur.contains(0xFFE91E63), isTrue);
    });

    test('A2 分类身份色与 chartSeries 同源（5 色已对齐）', () {
      const expectPairs = <String, int>{
        '食品': 0xFFAB8000,
        '药品': 0xFF429846,
        '日用品': 0xFF0D89ED,
        '玩具文具': 0xFFC37400,
        '户外出行': 0xFF0094A7,
      };
      expectPairs.forEach((name, hex) {
        expect(AppDataPalette.category[name]!.value, hex, reason: name);
      });
    });
  });

  group('A3 自适应图标与通知小图标（v1.15.0）', () {
    final adaptive = File('$_res/mipmap-anydpi-v26/launcher_icon.xml');
    final colors = File('$_res/values/colors.xml');
    final manifest = File('android/app/src/main/AndroidManifest.xml');

    test('adaptive-icon XML + 底色 + 前景层齐全，manifest 指向 @mipmap/launcher_icon', () {
      expect(adaptive.existsSync(), isTrue);
      final xml = adaptive.readAsStringSync();
      expect(xml.contains('<adaptive-icon'), isTrue);
      expect(xml.contains('@color/ic_launcher_background'), isTrue);
      expect(xml.contains('@mipmap/launcher_icon_foreground'), isTrue);
      expect(colors.existsSync(), isTrue);
      expect(colors.readAsStringSync().contains('name="ic_launcher_background"'), isTrue);
      expect(manifest.readAsStringSync().contains('android:icon="@mipmap/launcher_icon"'),
          isTrue);
    });

    test('前景层 PNG 五密度齐全，通知小图标 ic_stat_tidy 五密度齐全', () {
      for (final d in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
        expect(File('$_res/mipmap-$d/launcher_icon_foreground.png').existsSync(), isTrue,
            reason: '缺 launcher_icon_foreground.png @ $d');
        expect(File('$_res/drawable-$d/ic_stat_tidy.png').existsSync(), isTrue,
            reason: '缺 ic_stat_tidy.png @ $d');
      }
    });

    test('通知服务接入 ic_stat_tidy，不再拿 launcher_icon 当小图标', () {
      final src = File('lib/services/notification_service.dart').readAsStringSync();
      expect("AndroidInitializationSettings('ic_stat_tidy')".allMatches(src).length, 1);
      expect("icon: 'ic_stat_tidy',".allMatches(src).length, 4);
      expect(src.contains("icon: '@mipmap/launcher_icon'"), isFalse);
      // 大图标仍用品牌 logo（彩色）
      expect(src.contains("largeIcon: DrawableResourceAndroidBitmap('@mipmap/launcher_icon')"),
          isTrue);
    });
  });

  group('A4 启动屏深色态（实盘已闭环，仅核对）', () {
    test('values-night 用 Theme.Black，drawable-night 底色为深色，不白闪', () {
      final nightStyles = File('$_res/values-night/styles.xml').readAsStringSync();
      expect(nightStyles.contains('Theme.Black.NoTitleBar'), isTrue);
      final launchBg = File('$_res/drawable/launch_background.xml').readAsStringSync();
      expect(launchBg.contains('@drawable/background'), isTrue);
      expect(launchBg.contains('@drawable/splash'), isTrue);
      // drawable-night 覆盖同名资源 → 深色态不读浅色 background
      expect(File('$_res/drawable-night/background.png').existsSync(), isTrue);
      expect(File('$_res/drawable-night/splash.png').existsSync(), isTrue);
      expect(AppTheme.lightPageBackground, isNotNull);
    });
  });
  group('v1.15.1 真机 UI 修复守卫（UI-1~8）', () {
    test('AppBar/Dialog 标题与正文显式钉 onSurface，深浅双态对比度 ≥7:1', () {
      for (final b in Brightness.values) {
        final theme = AppTheme.build(b);
        final cs = theme.colorScheme;
        expect(theme.appBarTheme.titleTextStyle?.color, cs.onSurface,
            reason: 'AppBar title @ $b');
        expect(theme.dialogTheme.titleTextStyle?.color, cs.onSurface,
            reason: 'Dialog title @ $b');
        expect(theme.dialogTheme.contentTextStyle?.color, cs.onSurface,
            reason: 'Dialog content @ $b');
        final bg = b == Brightness.light ? cs.surface : cs.surfaceContainerLow;
        expect(_contrast(cs.onSurface, bg), greaterThanOrEqualTo(7.0),
            reason: '对比度不足 @ $b');
      }
    });

    test('UI-2/UI-4/UI-5/UI-6/UI-7/UI-8 静态落点守卫', () {
      final profile = File('lib/pages/profile/profile_tab.dart').readAsStringSync();
      expect(profile.indexOf('_buildSettingsSearchBar(context)'), greaterThan(0));
      expect(profile.indexOf('_buildDataManagementSection(context)'),
          greaterThan(profile.indexOf('_buildSettingsSearchBar(context)')));
      expect(profile.substring(profile.indexOf('Widget _buildDataManagementSection'))
          .contains('TextField('), isFalse);

      final add = File('lib/pages/add/add_tab.dart').readAsStringSync();
      expect(add.contains("shapeKind: _EntryIconShape.outlined"), isFalse);

      final reminder =
          File('lib/pages/profile/reminder_settings_page.dart').readAsStringSync();
      expect(reminder.contains('for (final preset in const [7, 14, 30])'), isFalse);
      expect(reminder.contains(r"return '提前 $offset 天';"), isTrue);

      final server =
          File('lib/pages/profile/server_connection_page.dart').readAsStringSync();
      expect(server.contains('// v1.15.1 UI-6：三按钮一行三等宽'), isTrue);

      final activity =
          File('lib/pages/profile/family_activity_page.dart').readAsStringSync();
      expect(activity.indexOf('_overviewCard(filtered, scheme),'),
          lessThan(activity.indexOf('        _filterBar(),')));

      final shopping =
          File('lib/pages/home/shopping_list_page.dart').readAsStringSync();
      expect(shopping.contains("label: Text(_restockMode ? '勾选入库' : '仅标记'),"), isTrue);
      expect(shopping.contains('点击切换为'), isTrue);
    });

    test('v1.15.3 A5/B2/C3/F1 静态落点守卫', () {
      final motif = File('lib/widgets/brand_motif.dart').readAsStringSync();
      expect(motif.contains('enum BrandMotifVariant { none, jar, jarCheck }'), isTrue);
      expect(motif.contains('Rect.fromLTWH(29 * s, 17 * s, 42 * s, 18 * s)'), isTrue);
      // v1.15.4 F4-①：罐身顶缘改动态公式 jarTop = 35 + 3.42 + strokeWidth（中心描边不再吃掉间隙）
      expect(motif.contains('final jarTop = 35 + 3.42 + strokeWidth;'), isTrue);
      expect(motif.contains('Rect.fromLTWH(21 * s, jarTop * s, 57 * s, 47 * s)'), isTrue);
      expect(motif.contains('Semantics('), isTrue);

      final empty = File('lib/widgets/empty_state_view.dart').readAsStringSync();
      expect(empty.contains('this.motif = BrandMotifVariant.none,'), isTrue);
      for (final f in [
        'lib/pages/home/home_sections/empty_states.dart',
        'lib/pages/space/space_sections/breadcrumb_browser.dart',
        'lib/pages/home/shopping_list_page.dart',
        'lib/pages/loan/loan_list_page.dart',
        'lib/pages/notification/notification_page.dart',
      ]) {
        expect(File(f).readAsStringSync().contains('BrandMotifVariant.jarCheck'), isTrue,
            reason: '$f 缺少品牌母题空态');
      }

      final qrCard = File('lib/widgets/qr_label_card.dart').readAsStringSync();
      expect(qrCard.contains('size: 20,'), isTrue);
      expect(qrCard.contains('BrandMotifVariant.jarCheck'), isTrue);
      final thermal = File('lib/widgets/thermal_label_card.dart').readAsStringSync();
      expect(thermal.contains('static const int heightDots = 340;'), isTrue);
      expect(thermal.contains('fontSize: 11'), isTrue);
      expect(thermal.contains('BrandMotif'), isFalse);
      final scale = File('lib/widgets/calibration_scale.dart').readAsStringSync();
      expect(scale.contains('20mm'), isTrue);
      expect(File('lib/pages/qr/qr_print_center_page.dart').readAsStringSync()
          .contains('20 * PdfPageFormat.mm'), isTrue);

      final login = File('lib/pages/profile/server_settings_page.dart').readAsStringSync();
      expect(login.contains('assets/splash_welcome_dark.png'), isTrue);
      expect(login.contains("Text('简物 Tidy'"), isTrue);
      expect(login.contains('helperText:'), isTrue);
      expect(File('lib/main.dart').readAsStringSync().contains("Text('简物 Tidy'"), isTrue);
      expect(File('lib/main.dart').readAsStringSync().contains("Text('简物 tidy'"), isFalse);
      final plist = File('ios/Runner/Info.plist').readAsStringSync();
      expect(plist.contains('<string>简物 Tidy</string>'), isTrue);
      expect(plist.contains('归巢'), isFalse);
    });

    test('v1.15.3 B4/C2 密度双档与深色再校静态守卫', () {
      final spec = File('lib/theme/card_density.dart').readAsStringSync();
      expect(spec.contains('thumbnailSize: 40'), isTrue);
      expect(spec.contains('thumbnailSize: 32'), isTrue);
      expect(spec.contains('gridColumns: 2'), isTrue);
      expect(spec.contains('gridColumns: 3'), isTrue);
      expect(spec.contains('listMinHeight: 72'), isTrue);
      expect(spec.contains('listMinHeight: 56'), isTrue);

      final sp = File('lib/providers/settings_provider.dart').readAsStringSync();
      expect(sp.contains("_keyCardDensity = 'card_density'"), isTrue);
      expect(sp.contains("String _cardDensity = 'comfortable'"), isTrue);
      expect(sp.contains('setCardDensity('), isTrue);

      final img = File('lib/widgets/remote_image.dart').readAsStringSync();
      expect(img.contains('placeholderSurface'), isTrue);
      expect(img.contains('cs.surfaceContainerHighest'), isTrue);
      expect(img.contains('color: _surface(context)'), isTrue);

      final pal = File('lib/theme/data_palette.dart').readAsStringSync();
      expect(pal.contains('categoryDark'), isTrue);
      expect(pal.contains('categoryFallbackDark'), isTrue);
      expect(pal.contains('static Color categoryFor('), isTrue);
      final icon = File('lib/widgets/category_icon.dart').readAsStringSync();
      expect(icon.contains('AppDataPalette.categoryFor(context, category)'), isTrue);

      final doc = File('../docs/redesign-vision.md').readAsStringSync();
      expect(doc.contains('v1.15.3 B4 双档表'), isTrue);
      expect(doc.contains('surfaceContainerHighest'), isTrue);
      expect(doc.contains('37 处派生值'), isTrue);
    });

    test('v1.15.3 B5/C4 转场与无障碍落点守卫', () {
      final route = File('lib/utils/form_transition.dart').readAsStringSync();
      expect(route, contains('formSharedAxisRoute<T>'));
      expect(route, contains('const Offset(0.06, 0)'));
      expect(route, contains('MediaQuery.disableAnimationsOf(context)'));
      final add = File('lib/pages/add/add_tab.dart').readAsStringSync();
      expect(add, contains('formSharedAxisRoute(const OrderImportPage())'));
      expect(add, contains('formSharedAxisRoute(const AiVisionScanPage())'));
      expect(add, contains('formSharedAxisRoute(const AiChatPage())'));
      final detail =
          File('lib/pages/item/item_detail_page.dart').readAsStringSync();
      expect(detail, contains('final String? heroTag;'));
      final cover =
          File('lib/pages/item/detail_sections/cover.dart').readAsStringSync();
      expect(cover, contains('Widget _heroCover({'));
      final card = File('lib/widgets/item_card.dart').readAsStringSync();
      expect(card,
          contains('heroTag: hasImage && !isSelectionMode ? heroTag : null'));
      final a11y = File('lib/utils/a11y.dart').readAsStringSync();
      expect(a11y, contains('outlineVariant: theme.colorScheme.outline'));
      expect(a11y, contains('if (clamped.highContrast)'));
      final loc = File('lib/pages/item/detail_sections/location_fields.dart')
          .readAsStringSync();
      expect(loc, contains('colorScheme.outline'));
      final err = File('lib/widgets/error_state_view.dart').readAsStringSync();
      expect(err, contains('BorderSide(color: colorScheme.outline)'));
    });

    test('v1.15.3 D3 空间层级弱化落点守卫', () {
      final sp = File('lib/pages/space/space_tab.dart').readAsStringSync();
      expect(sp, contains('_buildContainerChipBar(context, spaceProvider, currentHouse.id)'));
      expect(sp, contains('AppFilterChip('));
      // v1.15.4 F4-②：chip 取消，仅留 AppBar 入口
      expect(sp, isNot(contains("label: '浏览全部层级'")));
      expect(sp, contains('_showSpaceHierarchy(context, spaceProvider, currentHouse.id)'));
      // v1.15.4 F4-③：chip 栏左对齐（Container alignment）
      expect(sp, contains('alignment: Alignment.centerLeft,'));
      final sum = File('lib/pages/item/detail_sections/summary_sections.dart').readAsStringSync();
      expect(sum, contains('maxLines: maxLines'));
      expect(sum, contains('maxLines: 2,'));
      expect(sum, contains('Tooltip('));
      final doc = File('../docs/redesign-vision.md').readAsStringSync();
      expect(doc, contains('v1.15.3 D3 空间层级深度弱化决策记录'));
    });

    test('v1.15.4 F4 真机反馈落点守卫', () {
      // F4-1 母题间隙：动态公式（盖底 35 + 官方 3.42 + 描边宽）
      final motif = File('lib/widgets/brand_motif.dart').readAsStringSync();
      expect(motif, contains('final jarTop = 35 + 3.42 + strokeWidth;'));

      // F4-4 空间卡：网格比例 0.78 + 三处 meta 省略号
      final crumb = File('lib/pages/space/space_sections/breadcrumb_browser.dart')
          .readAsStringSync();
      expect(crumb, contains('childAspectRatio: 0.78,'));
      final cards =
          File('lib/pages/space/space_sections/space_cards.dart').readAsStringSync();
      expect('overflow: TextOverflow.ellipsis,'.allMatches(cards).length,
          greaterThanOrEqualTo(5));

      // F4-5 设置搜索框位于屋主卡下方、家庭管理之前
      final profile = File('lib/pages/profile/profile_tab.dart').readAsStringSync();
      final iUser = profile.indexOf('_buildUserCard(context)');
      final iSearch = profile.indexOf('_buildSettingsSearchBar(context)');
      final iHouse = profile.indexOf('_buildHouseManagement(context)');
      expect(iUser, greaterThan(0));
      expect(iSearch, greaterThan(iUser));
      expect(iHouse, greaterThan(iSearch));

      // F4-6 家庭动态筛选区包进容器卡
      final act = File('lib/pages/profile/family_activity_page.dart').readAsStringSync();
      final fbStart = act.indexOf('Widget _filterBar()');
      expect(fbStart, greaterThan(0));
      expect(act.substring(fbStart).contains('return Card('), isTrue);
      expect(act.indexOf('_overviewCard(filtered, scheme),'),
          lessThan(act.indexOf('_filterBar(),')));

      // F4-7 三按钮顺序：测试连接 → 管理地址 → 退出登录
      final srv =
          File('lib/pages/profile/server_connection_page.dart').readAsStringSync();
      final iTest = srv.indexOf("label: const Text('测试连接')");
      final iMgr = srv.indexOf("label: const Text('管理地址')");
      final iOut = srv.indexOf("label: const Text('退出登录')");
      expect(iTest, greaterThan(0));
      expect(iMgr, greaterThan(iTest));
      expect(iOut, greaterThan(iMgr));

      // F4-8 修改密码弹窗新密码框位数提示
      expect(srv, contains("helperText: '至少 6 位，不超过 72 字节（中文按 3 字节计）',"));
    });
  });
}