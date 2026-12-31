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
}
