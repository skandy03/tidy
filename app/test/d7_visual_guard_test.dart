// ignore_for_file: deprecated_member_use
// v1.14.3 D7 视觉二次收敛：静态与轻量 Widget 断言，防止字阶/命中区/规范回退。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/theme/app_icon_size.dart';
import 'package:tidy/theme/app_theme.dart';
import 'package:tidy/widgets/danger_confirm_dialog.dart';
import 'package:tidy/widgets/filter_chip.dart';

Directory _appRoot() {
  var root = Directory.current;
  while (!File('${root.path}${Platform.pathSeparator}lib'
      '${Platform.pathSeparator}theme${Platform.pathSeparator}app_theme.dart')
      .existsSync()) {
    final parent = root.parent;
    if (parent.path == root.path) fail('未找到 app/lib');
    root = parent;
  }
  return Directory('${root.path}${Platform.pathSeparator}lib');
}

String _src(String rel) => File('${_appRoot().path}${Platform.pathSeparator}$rel')
    .readAsStringSync()
    .replaceAll('\r\n', '\n');

void main() {
  test('① 组件主题字阶走 pin textTheme，AppBar 页面标题 22sp titleLarge', () {
    final light = AppTheme.build(Brightness.light);
    expect(light.appBarTheme.titleTextStyle?.fontSize, 22);
    expect(light.appBarTheme.titleTextStyle?.fontWeight, FontWeight.w600);
    expect(light.snackBarTheme.contentTextStyle?.fontSize, 14);
    expect(light.dialogTheme.titleTextStyle?.fontSize, 22);
    expect(light.dialogTheme.contentTextStyle?.fontSize, 16);
    expect(light.chipTheme.labelStyle?.fontSize, 12);
    final themeSrc = _src('theme/app_theme.dart');
    // 仅允许 :128 的 base.textTheme.merge(textTheme) 一处
    expect('base.textTheme.'.allMatches(themeSrc).length, 1);
  });

  testWidgets('② AppFilterChip 命中区 ≥48dp 且 Semantics.selected 正确', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: AppFilterChip(
            label: '测试标签',
            selected: true,
            onTap: () => taps++,
          ),
        ),
      ),
    ));
    final node = tester.getSemantics(find.byType(AppFilterChip));
    expect(node.toString(), contains('isSelected'));
    expect(node.toString(), contains('isButton'));
    expect(node.toString(), contains('测试标签'));
    final chipSrc = _src('widgets/filter_chip.dart');
    expect(chipSrc, contains('button: true'));
    expect(chipSrc, contains('selected: selected'));
    expect(chipSrc, contains('label: label'));
    final box = tester.getRect(find.byType(AppFilterChip));
    expect(box.height, greaterThanOrEqualTo(48));
    await tester.tap(find.byType(AppFilterChip));
    expect(taps, 1);
  });

  testWidgets('③ 危险确认框 danger=true 渲染 24dp error 图标，danger=false 无前置图标',
      (tester) async {
    Future<bool?> open({required bool danger}) {
      return showActionConfirmDialog(
        // ignore: use_build_context_synchronously
        context: tester.element(find.byType(Scaffold)),
        title: '删除测试',
        message: '确认删除？',
        confirmLabel: '删除',
        danger: danger,
      );
    }

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
    final future = open(danger: true);
    await tester.pumpAndSettle();
    final errorIcon = tester.widget<Icon>(find.byIcon(Icons.error_outlined));
    expect(errorIcon.size, AppIconSize.lg);
    expect(errorIcon.color, Theme.of(tester.element(find.byType(AlertDialog))).colorScheme.error);
    final cancel = tester.widget<TextButton>(find.widgetWithText(TextButton, '取消'));
    expect(cancel.autofocus, isTrue);
    Navigator.of(tester.element(find.byType(AlertDialog))).pop(false);
    await tester.pumpAndSettle();
    await future;

    final future2 = open(danger: false);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.error_outlined), findsNothing);
    Navigator.of(tester.element(find.byType(AlertDialog))).pop(false);
    await tester.pumpAndSettle();
    await future2;
  });

  test('④ AppIconSize 全档与 §3.3 一致', () {
    expect(AppIconSize.micro, 12);
    expect(AppIconSize.badge, 14);
    expect(AppIconSize.xs, 16);
    expect(AppIconSize.lg, 24);
    expect(AppIconSize.action, 28);
    expect(AppIconSize.section, 32);
    expect(AppIconSize.feature, 36);
    expect(AppIconSize.notice, 40);
    expect(AppIconSize.empty, 48);
    expect(AppIconSize.placeholder, 56);
    expect(AppIconSize.display, 64);
    expect(AppIconSize.qr, 80);
  });

  test('⑤ 两份本地分类表已删、角标下限 ≥AppIconSize.xs', () {
    final mgr = _src('pages/profile/category_manager_page.dart');
    final edit = _src('pages/space/space_edit_page.dart');
    expect(mgr, isNot(contains("'食品': Icons.local_dining_outlined")));
    expect(edit, isNot(contains("'食品': Icons.local_dining_outlined")));
    expect(mgr, contains('categoryIconData(categoryName)'));
    final icon = _src('widgets/category_icon.dart');
    expect(icon, contains('size: AppIconSize.xs'));
    expect(icon, contains('< 20 ? 20.0'));
  });

  test('⑥ 维护/附件卡头复用 SectionCardHeader', () {
    expect(File('${_appRoot().path}${Platform.pathSeparator}widgets'
        '${Platform.pathSeparator}section_card_header.dart').existsSync(), isTrue);
    expect(_src('widgets/item_maintenance_section.dart'), contains('SectionCardHeader('));
    expect(_src('widgets/item_documents_section.dart'), contains('SectionCardHeader('));
  });

  test('⑦ 物品 (N) 标题四分支垂直节奏一致', () {
    final bb = _src('pages/space/space_sections/breadcrumb_browser.dart');
    expect(bb, contains('EdgeInsets.symmetric(vertical: AppSpacing.sm)'));
    expect(bb, contains('EdgeInsets.fromLTRB('));
    final listIdx = bb.indexOf('ListView.builder(');
    expect(listIdx, greaterThan(0));
    expect(bb.substring(listIdx, listIdx + 220),
        isNot(contains('EdgeInsets.all(AppSpacing.lg)')));
  });

  test('⑧ 全库无裸 Choice/Filter/ActionChip 与裸 Icon(size:)', () {
    final bareChip = RegExp(r'(?<!App)(?<!\.)\b(ChoiceChip|FilterChip|ActionChip)\(');
    final iconRe = RegExp(r'\bIcon\([^;]*?\)', dotAll: true);
    final sizeRe = RegExp(r'(?<![\w.])size:\s*\d');
    final hits = <String>[];
    for (final f in _appRoot().listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final code = f.readAsStringSync()
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      if (bareChip.hasMatch(code) ||
          iconRe.allMatches(code).any((m) => sizeRe.hasMatch(m.group(0)!))) {
        hits.add(f.path);
      }
    }
    expect(hits, isEmpty, reason: '仍有裸 Chip 或裸 Icon(size:): $hits');
  });

  test('⑨ R23③：除 AppText 自身外，全库无 Theme.of(...).textTheme 门面绕过', () {
    final bypass = RegExp(r'Theme\.of\([^)]*\)\s*\.textTheme');
    final hits = <String>[];
    for (final f in _appRoot().listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      if (f.path.replaceAll('\\', '/').endsWith('theme/app_text.dart')) continue;
      final code = f.readAsStringSync();
      final stripped = code
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      if (bypass.hasMatch(stripped)) hits.add(f.path);
    }
    expect(hits, isEmpty, reason: '仍有 textTheme 门面绕过（统一走 AppText.*）: $hits');
  });
}
