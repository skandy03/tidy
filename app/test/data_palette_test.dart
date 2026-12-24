// ignore_for_file: deprecated_member_use
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/theme/data_palette.dart';

void main() {
  group('AppDataPalette alpha 分桶（v1.13.2 批次 3）', () {
    test('三档 alpha token 与设计口径逐位一致', () {
      expect(AppDataPalette.tintSubtle, 0.10);
      expect(AppDataPalette.functionIconTint, 0.12);
      expect(AppDataPalette.tintSoft, 0.15);
    });

    test('全库 withValues(alpha:) 裸数字仅剩 §9 豁免与设计值 15 处', () {
      var root = Directory.current;
      while (!File('${root.path}${Platform.pathSeparator}lib${Platform.pathSeparator}theme${Platform.pathSeparator}data_palette.dart')
          .existsSync()) {
        final parent = root.parent;
        if (parent.path == root.path) {
          fail('未找到 app/lib/theme/data_palette.dart');
        }
        root = parent;
      }
      final allowed = <String, List<String>>{
        'pages/add/ai_chat_page.dart': ['0.3'],
        'pages/add/barcode_scanner_page.dart': ['0.72', '0.5', '0.3', '0.15'],
        'pages/inventory/inventory_check_page.dart': ['0.92'],
        'pages/profile/ai_provider_detail_page.dart': ['0.3', '0.3'],
        'pages/profile/barcode_settings_page.dart': ['0.3', '0.3'],
        'pages/profile/family_ai_card.dart': ['0.4'],
        'pages/profile/invite_scanner_page.dart': ['0.92'],
        'pages/profile/server_connection_page.dart': ['0.5'],
        'pages/profile/server_settings_page.dart': ['0.5'],
        'pages/space/space_sections/space_cards.dart': ['0.2'],
      };
      final found = <String, List<String>>{};
      final violations = <String>[];
      for (final file in Directory('${root.path}${Platform.pathSeparator}lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))) {
        final rel = file.path
            .replaceAll('\\', '/')
            .split('lib/')
            .last;
        final re = RegExp(r'withValues\(alpha:\s*([0-9.]+)\)');
        for (final line in file.readAsStringSync().split('\n')) {
          if (line.trimLeft().startsWith('//')) continue;
          for (final m in re.allMatches(line)) {
            final value = m.group(1)!;
            found.putIfAbsent(rel, () => []).add(value);
            if (!allowed.containsKey(rel) || !allowed[rel]!.contains(value)) {
              violations.add('$rel: $value');
            }
          }
        }
      }
      expect(violations, isEmpty,
          reason: '未登记的裸 alpha 残留: $violations');
      final total = found.values.fold<int>(0, (sum, list) => sum + list.length);
      expect(total, 15, reason: '豁免/设计值总数应为 15，实际 $total: $found');
    });
  });
}
