// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/pages/home/home_tab.dart';
import 'package:tidy/theme/app_colors.dart';
import 'package:tidy/theme/app_theme.dart';
import 'package:tidy/widgets/filter_chip.dart';

void main() {
  for (final brightness in [Brightness.light, Brightness.dark]) {
    group('L1 卡面底纹 ($brightness)', () {
      testWidgets('cardSurface 与 L0 页面底不同且更亮，并与 cardTheme.color 一致', (tester) async {
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.build(brightness),
          home: Builder(builder: (context) {
            final surface = AppColors.cardSurface(context);
            final theme = Theme.of(context);
            expect(surface, isNot(theme.scaffoldBackgroundColor));
            expect(surface.computeLuminance(),
                greaterThan(theme.scaffoldBackgroundColor.computeLuminance()));
            expect(surface, theme.cardTheme.color);
            return const SizedBox.shrink();
          }),
        ));
      });

      testWidgets('AppFilterChip 未选态底色走 L1 卡面', (tester) async {
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.build(brightness),
          home: AppFilterChip(label: '全部', selected: false, onTap: () {}),
        ));
        // v1.15.4 W4：chip 改 Material + InkWell（水波纹），底色落在 Material.color
        final chipMaterial = tester.widget<Material>(
          find
              .descendant(of: find.byType(AppFilterChip), matching: find.byType(Material))
              .first,
        );
        final expected = AppColors.cardSurface(
          tester.element(find.byType(AppFilterChip)),
        );
        expect(chipMaterial.color, expected);
        expect(chipMaterial.color, isNot(Theme.of(tester.element(find.byType(AppFilterChip))).scaffoldBackgroundColor));
      });
    });
  }

  Widget cellBuilder(BuildContext context, TodaySummaryCell cell) => Text('${cell.label} ${cell.count}');

  TodaySummaryCell cell(String label, int count) => TodaySummaryCell(
        label: label,
        count: count,
        color: Colors.black,
        onTap: null,
      );

  testWidgets('四项全 0 只渲染折叠单行，不渲染四格', (tester) async {
    final cells = [cell('已过期', 0), cell('临期', 0), cell('待购', 0), cell('借出未还', 0)];
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.build(Brightness.light),
      home: Builder(
        builder: (context) => buildTodaySummaryView(context, cells, cellBuilder),
      ),
    ));
    expect(find.text('今天没有需要处理的物品'), findsOneWidget);
    expect(find.text('已过期 0'), findsNothing);
    expect(find.text('借出未还 0'), findsNothing);
    final containerFinder = find.ancestor(
      of: find.text('今天没有需要处理的物品'),
      matching: find.byType(Container),
    ).first;
    final decoration = tester.widget<Container>(containerFinder).decoration as ShapeDecoration;
    expect(decoration.color, AppColors.cardSurface(tester.element(containerFinder)));
  });

  testWidgets('非零项渲染胶囊，零项不渲染', (tester) async {
    final cells = [cell('已过期', 2), cell('临期', 1), cell('待购', 0), cell('借出未还', 3)];
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.build(Brightness.light),
      home: Builder(
        builder: (context) => buildTodaySummaryView(context, cells, cellBuilder),
      ),
    ));
    expect(find.text('今天没有需要处理的物品'), findsNothing);
    expect(find.text('已过期 2'), findsOneWidget);
    expect(find.text('临期 1'), findsOneWidget);
    expect(find.text('待购 0'), findsNothing);
    expect(find.text('借出未还 3'), findsOneWidget);
  });

  testWidgets('关闭借出时非零项渲染胶囊', (tester) async {
    final cells = [cell('已过期', 0), cell('临期', 0), cell('待购', 4)];
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.build(Brightness.dark),
      home: Builder(
        builder: (context) => buildTodaySummaryView(context, cells, cellBuilder),
      ),
    ));
    expect(find.text('今天没有需要处理的物品'), findsNothing);
    expect(find.text('待购 4'), findsOneWidget);
    expect(find.text('已过期 0'), findsNothing);
  });

  testWidgets('单项非零只渲染一个胶囊', (tester) async {
    final cells = [
      cell('已过期', 0), cell('临期', 2), cell('待购', 0), cell('借出未还', 0),
    ];
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.build(Brightness.light),
      home: Builder(
        builder: (context) =>
            buildTodaySummaryView(context, cells, cellBuilder),
      ),
    ));
    expect(find.text('今天没有需要处理的物品'), findsNothing);
    expect(find.text('临期 2'), findsOneWidget);
    expect(find.text('已过期 0'), findsNothing);
    expect(find.text('待购 0'), findsNothing);
    expect(find.text('借出未还 0'), findsNothing);
  });
}
