// v1.14.0 Golden UI 预览批：5 个一级入口 × 浅/深 = 10 张静态预览图。
// 出图：flutter test --no-pub --tags ui_golden --update-goldens
// 常规门禁用 --exclude-tags ui_golden 隔离，不依赖出图环境字体路径。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/theme/app_colors.dart';
import 'package:tidy/theme/app_spacing.dart';
import 'package:tidy/theme/app_theme.dart';
import 'package:tidy/widgets/filter_chip.dart';
import 'package:tidy/widgets/space_avatar.dart';

Future<void> _loadPreviewFonts() async {
  final cn = FontLoader('Noto Sans SC')
    ..addFont(rootBundle.load('assets/fonts/NotoSansSC-Regular.ttf'));
  await cn.load();

  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null && flutterRoot.isNotEmpty) {
    final iconFile = File(
      '$flutterRoot/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
    );
    if (iconFile.existsSync()) {
      final bytes = await iconFile.readAsBytes();
      final icons = FontLoader('MaterialIcons')
        ..addFont(Future.value(ByteData.sublistView(Uint8List.fromList(bytes))));
      await icons.load();
    }
  }
}

ThemeData _previewTheme(Brightness brightness) {
  final base = AppTheme.build(brightness);
  final zh = base.textTheme.apply(fontFamily: 'Noto Sans SC');
  // v1.14.2 R12②：AppBar/SnackBar/Dialog 另行取用主题字阶，
  // 只 apply textTheme 会让标题栏中文渲染成 ▯▯ 方块。
  return base.copyWith(
    textTheme: zh,
    appBarTheme: base.appBarTheme.copyWith(titleTextStyle: zh.titleLarge),
    snackBarTheme: base.snackBarTheme.copyWith(contentTextStyle: zh.bodyMedium),
    dialogTheme: base.dialogTheme.copyWith(
      titleTextStyle: zh.titleLarge,
      contentTextStyle: zh.bodyMedium,
    ),
  );
}

Widget _previewShell({
  required Brightness brightness,
  required String title,
  required int selectedTab,
  required Widget body,
}) {
  return Directionality(
    textDirection: TextDirection.ltr,
    child: MediaQuery(
      data: const MediaQueryData(size: Size(390, 844), devicePixelRatio: 2.0),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: _previewTheme(brightness),
        home: Scaffold(
          appBar: AppBar(
            title: Text(title),
            actions: [
              IconButton(
                onPressed: () {},
                icon: const Icon(Icons.notifications_none_outlined),
              ),
            ],
          ),
          body: SafeArea(child: body),
          bottomNavigationBar: NavigationBar(
            selectedIndex: selectedTab,
            destinations: const [
              NavigationDestination(icon: Icon(Icons.home_outlined), label: '首页'),
              NavigationDestination(icon: Icon(Icons.folder_outlined), label: '空间'),
              NavigationDestination(icon: Icon(Icons.add_circle_outline), label: '录入'),
              NavigationDestination(icon: Icon(Icons.bar_chart_outlined), label: '统计'),
              NavigationDestination(icon: Icon(Icons.person_outline), label: '我的'),
            ],
          ),
        ),
      ),
    ),
  );
}

Widget _summaryCard(BuildContext context, String label, String value, IconData icon) {
  final cs = Theme.of(context).colorScheme;
  return Card(
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Row(
        children: [
          Icon(icon, color: cs.primary, size: 22),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: AppSpacing.xs),
                Text(value, style: Theme.of(context).textTheme.titleLarge),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

Widget _itemRow(BuildContext context, String name, String meta, String price, Color accent) {
  return Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.md,
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: accent.withValues(alpha: 0.15),
            child: Icon(Icons.inventory_2_outlined, color: accent, size: 20),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: AppSpacing.xs),
                Text(meta, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          Text(price, style: Theme.of(context).textTheme.titleMedium),
        ],
      ),
    ),
  );
}

Widget _screen(String key) {
  switch (key) {
    case 'home':
      return Builder(
        builder: (context) {
          final cs = Theme.of(context).colorScheme;
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.gutter),
            children: [
              Text('我家 · 收纳概览', style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: AppSpacing.lg),
              Row(
                children: [
                  Expanded(child: _summaryCard(context, '物品总数', '128', Icons.inventory_2_outlined)),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(child: _summaryCard(context, '总资产', '¥12,860', Icons.account_balance_wallet_outlined)),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    AppFilterChip(label: '全部', selected: true, onTap: () {}),
                    AppFilterChip(label: '临期 3', selected: false, onTap: () {}),
                    AppFilterChip(label: '低库存 2', selected: false, onTap: () {}),
                    AppFilterChip(label: '待购 5', selected: false, onTap: () {}),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              _itemRow(context, '咖啡豆 · 意式拼配', '厨房 / 储物柜 · 保质期 12 天', '¥89.00', AppColors.of(context).warning),
              _itemRow(context, '无线降噪耳机', '客厅 / 电视柜 · 保修至 2027-06', '¥1,299.00', cs.primary),
              _itemRow(context, '不锈钢保温杯', '玄关 / 鞋柜上层 · 数量 2', '¥159.00', cs.tertiary),
            ],
          );
        },
      );
    case 'space':
      return Builder(
        builder: (context) {
          final cs = Theme.of(context).colorScheme;
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.gutter),
            children: [
              Text('全部空间', style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: AppSpacing.sm),
              Text('我家 › 一层', style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: AppSpacing.lg),
              for (final row in [
                [
                  ('客厅', '房间', 'meeting_room_outlined', '24 件'),
                  ('厨房', '房间', 'restaurant_outlined', '36 件'),
                ],
                [
                  ('主卧', '房间', 'bed_outlined', '18 件'),
                  ('书房', '房间', 'book_outlined', '31 件'),
                ],
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.md),
                  child: Row(
                    children: [
                      for (final entry in row) ...[
                        Expanded(
                          child: SizedBox(
                            height: 116,
                            child: Card(
                              child: Padding(
                                padding: const EdgeInsets.all(AppSpacing.md),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    SpaceAvatar(imagePath: null, icon: entry.$3, type: entry.$2, size: 36),
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(entry.$1, style: Theme.of(context).textTheme.titleMedium),
                                        Text(entry.$4, style: Theme.of(context).textTheme.bodySmall),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (entry != row.last) const SizedBox(width: AppSpacing.md),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: AppSpacing.lg),
              Text('最近变动', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: AppSpacing.sm),
              _itemRow(context, '手冲滤纸', '厨房 / 咖啡角 · 已使用 1 次', '¥28.00', cs.primary),
            ],
          );
        },
      );
    case 'entry':
      return Builder(
        builder: (context) {
          final cs = Theme.of(context).colorScheme;
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.gutter),
            children: [
              Text('添加物品', style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: AppSpacing.sm),
              Text('选择一种方式快速录入，所有物品都保存在你的 NAS 上。',
                  style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: AppSpacing.lg),
              for (final entry in [
                ('AI 识图录入', '拍照或从相册选图，AI 自动识别物品信息', Icons.camera_alt_outlined, cs.tertiary),
                ('AI 聊天录入', '用自然语言描述，AI 帮你整理物品信息', Icons.message_outlined, cs.tertiary),
                ('扫码录入', '扫商品条码自动填充，扫标签直达物品或空间', Icons.qr_code_scanner_outlined, cs.primary),
                ('订单导入', '订单截图或导出文件，批量提取物品草稿', Icons.receipt_long_outlined, cs.tertiary),
                ('手动录入', '逐项填写名称、分类、位置与数量', Icons.edit_note_outlined, cs.onSurfaceVariant),
              ])
                Card(
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: entry.$4.withValues(alpha: 0.12),
                      child: Icon(entry.$3, color: entry.$4),
                    ),
                    title: Text(entry.$1),
                    subtitle: Text(entry.$2),
                    trailing: const Icon(Icons.chevron_right),
                  ),
                ),
            ],
          );
        },
      );
    case 'stats':
      return Builder(
        builder: (context) {
          final cs = Theme.of(context).colorScheme;
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.gutter),
            children: [
              Text('统计', style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: AppSpacing.lg),
              _summaryCard(context, '物品总价值', '¥12,860.00', Icons.payments_outlined),
              const SizedBox(height: AppSpacing.md),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    AppFilterChip(label: '按分类', selected: true, onTap: () {}),
                    AppFilterChip(label: '按空间', selected: false, onTap: () {}),
                    AppFilterChip(label: '按标签', selected: false, onTap: () {}),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('分类分布', style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: AppSpacing.lg),
                      for (final bar in [
                        ('数码电器', 0.42, cs.primary),
                        ('家居日用', 0.28, cs.tertiary),
                        ('图书影音', 0.18, AppColors.of(context).warning),
                        ('服饰配件', 0.12, cs.outline),
                      ]) ...[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(bar.$1, style: Theme.of(context).textTheme.bodySmall),
                            Text('${(bar.$2 * 100).round()}%', style: Theme.of(context).textTheme.bodySmall),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                          child: LinearProgressIndicator(
                            value: bar.$2,
                            minHeight: 8,
                            backgroundColor: cs.surfaceContainerHighest,
                            valueColor: AlwaysStoppedAnimation<Color>(bar.$3),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                      ],
                    ],
                  ),
                ),
              ),
              Row(
                children: [
                  Expanded(child: _summaryCard(context, '待估值', '6 件', Icons.help_outline)),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(child: _summaryCard(context, '低库存', '2 件', Icons.warning_amber_outlined)),
                ],
              ),
            ],
          );
        },
      );
    case 'profile':
      return Builder(
        builder: (context) {
          final cs = Theme.of(context).colorScheme;
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.gutter),
            children: [
              Text('我的', style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: AppSpacing.lg),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 28,
                        backgroundColor: cs.primaryContainer,
                        child: Text('简', style: Theme.of(context).textTheme.titleLarge),
                      ),
                      const SizedBox(width: AppSpacing.lg),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('家庭管理员', style: Theme.of(context).textTheme.titleMedium),
                            Text('我家 · 4 位成员 · 屋主', style: Theme.of(context).textTheme.bodySmall),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              for (final item in [
                ('家庭与成员', Icons.family_restroom_outlined),
                ('备份与迁移', Icons.backup_outlined),
                ('扫码与打印设置', Icons.qr_code_2_outlined),
                ('AI 与识别设置', Icons.auto_awesome_outlined),
                ('提醒设置', Icons.notifications_active_outlined),
                ('关于简物', Icons.info_outline),
              ])
                Card(
                  child: ListTile(
                    leading: Icon(item.$2, color: cs.primary),
                    title: Text(item.$1),
                    trailing: const Icon(Icons.chevron_right),
                  ),
                ),
            ],
          );
        },
      );
    default:
      throw ArgumentError('未知预览屏: $key');
  }
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await _loadPreviewFonts();
  });

  for (final screen in ['home', 'space', 'entry', 'stats', 'profile']) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'Golden 预览 $screen / ${brightness.name}',
        (tester) async {
          // 逻辑视口 390×844 @2.0x → 780×1688 PNG
          tester.view.physicalSize = const Size(780, 1688);
          tester.view.devicePixelRatio = 2.0;
          addTearDown(tester.view.reset);

          final index = ['home', 'space', 'entry', 'stats', 'profile'].indexOf(screen);
          await tester.pumpWidget(
            _previewShell(
              brightness: brightness,
              title: const ['简物', '空间', '录入', '统计', '我的'][index],
              selectedTab: index,
              body: _screen(screen),
            ),
          );
          await tester.pump(const Duration(milliseconds: 300));
          expect(
            find.byType(Scaffold),
            matchesGoldenFile('../../docs/images/${screen}_${brightness.name}.png'),
          );
        },
        tags: 'ui_golden',
      );
    }
  }
}
