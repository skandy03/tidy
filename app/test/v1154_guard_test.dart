// v1.15.4 批次 3（A2~A9）静态落点守卫。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('v1.15.4 批次 3 静态守卫（A2~A9）', () {
    test('A2 绑码生成中禁打印/分享/热敏', () {
      final s = File('lib/pages/qr/qr_label_page.dart').readAsStringSync();
      expect(s, contains("Text('标签生成中，请稍候再打印或分享')"));
      expect(s, contains("'标签生成中，生成后可打印或分享'"));
      expect(s, contains('(_isPrinting || _binding) ? null : _printLabel'));
      expect(s, contains('(_isSharing || _binding) ? null : _shareLabel'));
      expect(s, contains('(_isPrinting || _binding) ? null : _printThermal'));
    });

    test('A3 逐件数量只读恒 1', () {
      final q = File('lib/pages/add/form_sections/quantity_fields.dart')
          .readAsStringSync();
      expect(q, contains("readOnly: _trackingMode == 'serial',"));
      expect(q,
          contains("hintText: _trackingMode == 'serial' ? '数量（逐件固定 1）' : '数量',"));
      final sf = File('lib/pages/add/form_sections/submit_flow.dart')
          .readAsStringSync()
          .replaceAll('\r\n', '\n');
      expect(sf, contains("_trackingMode == 'serial'\n        ? 1"));
    });

    test('A4 角标胶囊形不拉椭圆', () {
      final s = File('lib/pages/home/home_sections/house_top_bar.dart')
          .readAsStringSync()
          .replaceAll('\r\n', '\n');
      // 未读角标（A4 注释块）必须是矩形 + pill 圆角；顶部两个图标容器仍是圆形，不动
      final idx = s.indexOf('// v1.15.4 A4：胶囊形');
      expect(idx, greaterThan(0));
      final badge = s.substring(idx, idx + 400);
      expect(badge, contains('shape: BoxShape.rectangle,'));
      expect(badge, contains('borderRadius: BorderRadius.circular(AppRadius.pill),'));
      expect(badge, isNot(contains('shape: BoxShape.circle,')));
    });

    test('A5 跨服邀请文案如实', () {
      final s = File('lib/pages/profile/invite_scanner_page.dart')
          .readAsStringSync();
      expect(s, contains('需先切换到该服务器并重新登录后再加入'));
      expect(s, isNot(contains('加入后你会进入该服务器上的家庭')));
    });

    test('A6 分类删除文案与服务端对齐', () {
      final s = File('lib/pages/profile/category_manager_page.dart')
          .readAsStringSync();
      expect(s, isNot(contains('含物品的分类不可删除')));
      expect(s, isNot(contains('无法删除')));
      expect(s, contains('删除后物品保留，'));
      expect(s, contains('仅清空它们对该分类的引用'));
    });

    test('A8 .dockerignore 排除 .env 与 *.pem', () {
      final s = File('../.dockerignore').readAsStringSync();
      expect(s, contains('server/**/.env'));
      expect(s, contains('server/**/*.pem'));
    });

    test('A9 设置备份白名单含 card_density', () {
      final s = File('lib/services/settings_backup_service.dart')
          .readAsStringSync();
      expect(s, contains("'card_density',"));
    });
  });

  group('v1.15.4 批次 4 静态守卫（W1~W6）', () {
    test('W1 色板收口：attributeType 达标五色 + 死表删除 + tintSoft 0.12', () {
      final s = File('lib/theme/data_palette.dart').readAsStringSync();
      expect(s, contains("'text': Color(0xFF0D89ED)"));
      expect(s, contains("'number': Color(0xFF429846)"));
      expect(s, contains("'date': Color(0xFFC37400)"));
      expect(s, contains("'select': Color(0xFFAF2CC5)"));
      expect(s, contains("'duration': Color(0xFFAB8000)"));
      expect(s, contains('attributeTypeFallback = Color(0xFF868686)'));
      expect(s, contains('sectionIconGreen = Color(0xFF429846)'));
      expect(s, contains('static const double tintSoft = 0.12;'));
      // 死表（零消费）已删：modelType 从未被引用；entryMode 色表亦无消费者
      expect(s, isNot(contains('Map<String, Color> modelType')));
      expect(s, isNot(contains('Map<String, Color> entryMode')));
    });

    test('W2 启动屏配置带深色套且与手工资产同源', () {
      final s = File('pubspec.yaml').readAsStringSync();
      expect(s, contains('color_dark: "#121512"'));
      expect(s, contains('image_dark: "assets/splash_glyph_dark.png"'));
      expect(s, contains('image_dark: "assets/splash_glyph_a12_dark.png"'));
      expect(s, contains('ios: false'));
      expect(File('assets/splash_glyph.png').existsSync(), isTrue);
      expect(File('assets/splash_glyph_dark.png').existsSync(), isTrue);
      expect(File('assets/splash_glyph_a12.png').existsSync(), isTrue);
      expect(File('assets/splash_glyph_a12_dark.png').existsSync(), isTrue);
    });

    test('W3 服务器卡 dns 图标收口为 storage/lan，档案列表 leading 保留', () {
      final s = File('lib/pages/profile/server_connection_page.dart')
          .readAsStringSync();
      expect(s, contains('icon: Icons.storage_outlined,'));
      expect(s, contains("_infoRow(Icons.lan_outlined, '服务器地址'"));
      expect('Icons.dns_outlined'.allMatches(s).length, 1);
    });

    test('W4 筛选 chip 水波纹 + 三处扫码触觉', () {
      final chip = File('lib/widgets/filter_chip.dart').readAsStringSync();
      expect(chip, contains('InkWell('));
      expect(chip, contains('customBorder: const StadiumBorder(),'));
      for (final f in [
        'lib/pages/add/barcode_scanner_page.dart',
        'lib/pages/inventory/inventory_check_page.dart',
        'lib/pages/profile/invite_scanner_page.dart',
      ]) {
        final s = File(f).readAsStringSync();
        expect(s, contains('HapticFeedback.selectionClick();'), reason: f);
        expect(s, contains("import 'package:flutter/services.dart';"), reason: f);
      }
    });

    test('W5 FAB 底部留白 token 落到 8 页', () {
      final sp = File('lib/theme/app_spacing.dart').readAsStringSync();
      expect(sp, contains('static const double fabClearance = 88;'));
      for (final f in [
        'lib/pages/inventory/inventory_list_page.dart',
        'lib/pages/loan/loan_list_page.dart',
        'lib/pages/profile/attribute_manager_page.dart',
        'lib/pages/profile/category_manager_page.dart',
        'lib/pages/profile/house_manager_page.dart',
        'lib/pages/profile/house_members_page.dart',
        'lib/pages/profile/tag_manager_page.dart',
        'lib/pages/space/space_tab.dart',
      ]) {
        final s = File(f).readAsStringSync();
        expect(s, contains('AppSpacing.fabClearance'), reason: f);
      }
    });

    test('W6 金额展示不再手写 ¥ + toStringAsFixed', () {
      final violations = <String>[];
      for (final file in Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))) {
        final rel = file.path.replaceAll('\\', '/');
        for (final line in file.readAsStringSync().split('\n')) {
          if (line.trimLeft().startsWith('//')) continue;
          if (line.contains('toStringAsFixed') && line.contains('¥')) {
            violations.add('$rel: ${line.trim()}');
          }
        }
      }
      expect(violations, isEmpty, reason: '金额展示残留: $violations');
      final pdf = File('lib/services/asset_report_service.dart').readAsStringSync();
      expect(pdf, contains("'未估价'"));
    });
  });
}
