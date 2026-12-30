// ignore_for_file: deprecated_member_use
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/theme/app_theme.dart';
import 'package:tidy/theme/data_palette.dart';
import 'package:tidy/utils/a11y.dart';

/// v1.13.11 第 12 项（a11y 全做）。
///
/// 四条验收：
/// 1. 全库 IconButton 必有 tooltip（93 处）、FAB 必有 tooltip 或 label；
/// 2. 小尺寸可点元素触达面积 ≥48（28×28 请求头按钮 / 24dp 封面角标 /
///    14dp 删图角标 / 40dp 识图角标），靠 OverflowBox 或 SizedBox(48) 扩命中区；
/// 3. 分类色板对浅页底 ≥3:1；
/// 4. MediaQuery 透传 boldText / highContrast 且字体缩放钳到 1.3。

/// WCAG 相对亮度。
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

Directory _libRoot() {
  var root = Directory.current;
  while (!File('${root.path}${Platform.pathSeparator}lib'
      '${Platform.pathSeparator}theme${Platform.pathSeparator}data_palette.dart')
      .existsSync()) {
    final parent = root.parent;
    if (parent.path == root.path) fail('未找到 app/lib');
    root = parent;
  }
  return Directory('${root.path}${Platform.pathSeparator}lib');
}

/// 取 `(` 起的配对构造体文本。
String _body(String text, int openParen) {
  var depth = 0;
  for (var i = openParen; i < text.length; i++) {
    final ch = text[i];
    if (ch == '(') {
      depth++;
    } else if (ch == ')') {
      depth--;
      if (depth == 0) return text.substring(openParen, i + 1);
    }
  }
  return text.substring(openParen);
}

void main() {
  final lib = _libRoot();

  group('1. IconButton / FAB 必有 tooltip', () {
    test('全库 IconButton 必带 tooltip（含本轮新补的 33 处）', () {
      final missing = <String>[];
      var count = 0;
      final re = RegExp(r'IconButton(?:\.\w+)?\(');
      for (final f in lib.listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('.dart')) continue;
        final text = f.readAsStringSync();
        for (final m in re.allMatches(text)) {
          count++;
          final body = _body(text, m.end - 1);
          if (!body.contains('tooltip:')) {
            final line = text.substring(0, m.start).split('\n').length;
            missing.add('${f.path}:$line');
          }
        }
      }
      expect(count, greaterThanOrEqualTo(93));
      expect(missing, isEmpty, reason: '以下 IconButton 缺 tooltip：\n${missing.join('\n')}');
    });

    test('全库 FloatingActionButton 必带 tooltip 或 label', () {
      final missing = <String>[];
      final re = RegExp(r'FloatingActionButton(\.extended)?\(');
      for (final f in lib.listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('.dart')) continue;
        final text = f.readAsStringSync();
        for (final m in re.allMatches(text)) {
          final body = _body(text, m.end - 1);
          if (!body.contains('tooltip:') && !body.contains('label:')) {
            final line = text.substring(0, m.start).split('\n').length;
            missing.add('${f.path}:$line');
          }
        }
      }
      expect(missing, isEmpty, reason: '以下 FAB 缺 tooltip：\n${missing.join('\n')}');
    });
  });

  group('2. 小尺寸可点元素触达面积 ≥48', () {
    test('IconButton 的最小尺寸约束要么 ≥48，要么外层已用 OverflowBox 扩到 48', () {
      final violations = <String>[];
      final re = RegExp(r'IconButton(?:\.\w+)?\(');
      final numRe = RegExp(r'min(?:Width|Height):\s*([0-9]+(?:\.[0-9]+)?)');
      for (final f in lib.listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('.dart')) continue;
        final text = f.readAsStringSync();
        for (final m in re.allMatches(text)) {
          final body = _body(text, m.end - 1);
          if (!body.contains('constraints:')) continue;
          final nums = numRe
              .allMatches(body)
              .map((e) => double.parse(e.group(1)!))
              .toList();
          if (nums.isEmpty || nums.every((n) => n >= 48)) continue;
          // 允许：外层 OverflowBox 把命中区扩到 48（前 15 行内出现 48）
          final before = text.substring(
              math.max(0, m.start - 600), m.start);
          if (before.contains('maxWidth: 48') && before.contains('maxHeight: 48')) {
            continue;
          }
          final line = text.substring(0, m.start).split('\n').length;
          violations.add('${f.path}:$line 约束=$nums');
        }
      }
      expect(violations, isEmpty, reason: '触达面积不足 48：\n${violations.join('\n')}');
    });

    test('图片角标 / 删图角标的命中区显式 48×48', () {
      // 三处小角标：详情页封面角标、表单封面角标、AI 聊天删图角标、识图页编辑角标
      final files = <String>[
        'pages/item/detail_sections/cover.dart',
        'pages/add/form_sections/cover_book.dart',
        'pages/add/ai_chat_page.dart',
        'pages/add/ai_vision_scan_page.dart',
      ];
      for (final rel in files) {
        final text = File('${lib.path}${Platform.pathSeparator}$rel').readAsStringSync();
        expect(
          text.contains('width: 48') && text.contains('height: 48'),
          isTrue,
          reason: '$rel 的角标命中区未扩到 48×48',
        );
      }
    });
  });

  group('3. 分类色板对浅页底 ≥3:1', () {
    test('11 个分类色 + 兜底色：对浅页底与纯白都 ≥3:1', () {
      const bg = AppTheme.lightPageBackground;
      final bad = <String>[];
      AppDataPalette.category.forEach((name, color) {
        final onPage = _contrast(color, bg);
        final onWhite = _contrast(color, const Color(0xFFFFFFFF));
        if (onPage < 3.0 || onWhite < 3.0) {
          bad.add('$name 页底 ${onPage.toStringAsFixed(2)} 纯白 ${onWhite.toStringAsFixed(2)}');
        }
      });
      final fallbackPage = _contrast(AppDataPalette.categoryFallback, bg);
      if (fallbackPage < 3.0) {
        bad.add('兜底 页底 ${fallbackPage.toStringAsFixed(2)}');
      }
      expect(bad, isEmpty, reason: '对比度不足：\n${bad.join('\n')}');
    });

    test('深色底上同样 ≥3:1（改浅色 token 不得让深色主题变糊）', () {
      const darkBg = Color(0xFF1E221E);
      final bad = <String>[];
      AppDataPalette.category.forEach((name, color) {
        if (_contrast(color, darkBg) < 3.0) bad.add(name);
      });
      expect(bad, isEmpty, reason: '深底对比度不足：$bad');
    });
  });

  group('3b. 图表系列色 chartSeries 双底 ≥3:1（v1.15.0 A1）', () {
    test('10 色：浅页底 #FAFAF7 与深底 #1E221E 都 ≥3:1', () {
      const bg = AppTheme.lightPageBackground;
      const darkBg = Color(0xFF1E221E);
      final bad = <String>[];
      for (final c in AppDataPalette.chartSeries) {
        final onPage = _contrast(c, bg);
        final onDark = _contrast(c, darkBg);
        if (onPage < 3.0 || onDark < 3.0) {
          bad.add('$c 浅 ${onPage.toStringAsFixed(2)} 深 ${onDark.toStringAsFixed(2)}');
        }
      }
      expect(bad, isEmpty, reason: 'chartSeries 对比度不足：\n${bad.join('\n')}');
    });

    test('分类维度取身份色：与 AppDataPalette.category 逐位同色，未分类回退序列色', () {
      final src = File('lib/pages/stats/stats_tab.dart').readAsStringSync();
      expect(src.contains('useCategoryIdentity'), isTrue);
      expect(src.contains('AppDataPalette.category[keys[i]]'), isTrue);
      // 回退走 chartSeries 循环，不得用灰色兜底
      expect(src.contains('series[i % series.length]'), isTrue);
    });
  });

  group('4. MediaQuery 透传 boldText / highContrast', () {
    test('钳到 1.3 倍，且 boldText / highContrast 原样透传', () {
      const data = MediaQueryData(
        textScaler: TextScaler.linear(2.5),
        boldText: true,
        highContrast: true,
      );
      final out = clampTextScaling(data);
      expect(out.boldText, isTrue);
      expect(out.highContrast, isTrue);
      expect(out.textScaler.scale(10), 13.0, reason: '10sp 字号应被钳到 13sp');
      expect(maxTextScaleFactor, 1.3);
    });

    test('系统未开无障碍开关时也不得被强行打开', () {
      const data = MediaQueryData(
        textScaler: TextScaler.linear(1.0),
        boldText: false,
        highContrast: false,
      );
      final out = clampTextScaling(data);
      expect(out.boldText, isFalse);
      expect(out.highContrast, isFalse);
      expect(out.textScaler.scale(10), 10.0);
    });
  });
}
