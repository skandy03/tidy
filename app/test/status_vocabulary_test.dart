import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/theme/status_vocabulary.dart';

void main() {
  test('v1.15.0 V7：五态齐全，颜色/文案/图标三要素非空', () {
    expect(StatusVocabulary.all.length, 5);
    final labels = StatusVocabulary.all.map((e) => e.label).toList();
    expect(labels, ['已过期', '临期', '借出中', '待购', '盘点中']);
    for (final s in StatusVocabulary.all) {
      expect(s.label.trim(), isNotEmpty);
      expect(s.semantics.trim(), isNotEmpty);
      expect(s.icon, isNotNull);
    }
  });

  test('色调映射固定：危险 / 警示 / 信息 / 中性', () {
    expect(StatusVocabulary.expired.tone, StatusTone.danger);
    expect(StatusVocabulary.expiring.tone, StatusTone.warning);
    expect(StatusVocabulary.toBuy.tone, StatusTone.warning);
    expect(StatusVocabulary.loaned.tone, StatusTone.info);
    expect(StatusVocabulary.counting.tone, StatusTone.info);
  });

  test('源码守卫：四处接线都走词表，物品卡不再写死「借出中」', () {
    final card = File('lib/widgets/item_card.dart').readAsStringSync();
    expect(card.contains('StatusVocabulary.loaned'), isTrue);
    expect(card.contains("'借出中'"), isFalse);
    expect(card.contains('spec.label'), isTrue);
    expect(card.contains('spec.icon'), isTrue);
    expect(card.contains('label: spec.semantics'), isTrue);

    final today =
        File('lib/pages/home/home_sections/today_summary.dart').readAsStringSync();
    expect(today.contains('StatusVocabulary.toBuy.label'), isTrue);

    final inv =
        File('lib/pages/inventory/inventory_list_page.dart').readAsStringSync();
    expect(inv.contains('StatusVocabulary.counting.label'), isTrue);
    expect(inv.contains("'进行中'"), isFalse);

    final invSession =
        File('lib/pages/inventory/inventory_session_page.dart').readAsStringSync();
    expect(invSession.contains('StatusVocabulary.counting.label'), isTrue);
    expect(invSession.contains("'进行中"), isFalse);
  });

  test('v1.15.0 V8 文档守卫：组件边界 / 抽象四条件 / token 五问 / 读屏条款', () {
    final doc = File('../docs/redesign-vision.md').readAsStringSync();
    expect(doc.contains('11.1 九类共享组件边界清单'), isTrue);
    expect(doc.contains('11.2 抽象四条件'), isTrue);
    expect(doc.contains('11.3 token 新增五问'), isTrue);
    expect(doc.contains('11.4 TalkBack 焦点顺序'), isTrue);
    expect(doc.contains('StatusVocabulary'), isTrue);
  });
}
