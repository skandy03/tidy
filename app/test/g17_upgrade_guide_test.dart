import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/widgets/upgrade_guide_card.dart';

String _read(String p) => File(p).readAsStringSync();

void main() {
  test('v1.15.0 G17：首启未看过才显示，关闭后落盘（不再提示）', () {
    final page = _read('lib/pages/profile/server_settings_page.dart');
    expect(page.contains('bool _showUpgradeGuide = false;'), isTrue);
    expect(page.contains('_maybeShowUpgradeGuide();'), isTrue);
    expect(page.contains('PrefsStore().getUpgradeGuideSeen()'), isTrue);
    expect(page.contains('PrefsStore().setUpgradeGuideSeen(true)'), isTrue);
    expect(
        page.contains('UpgradeGuideCard(onDismiss: _dismissUpgradeGuide)'), isTrue);

    final prefs = _read('lib/services/prefs_store.dart');
    expect(prefs.contains("keyUpgradeGuideSeen = 'upgrade_guide_seen'"), isTrue);
    expect(prefs.contains('Future<bool> getUpgradeGuideSeen()'), isTrue);
    expect(prefs.contains('Future<void> setUpgradeGuideSeen(bool seen)'), isTrue);

    final card = _read('lib/widgets/upgrade_guide_card.dart');
    expect(card.contains('从旧版本升级过来？'), isTrue);
    expect(card.contains('无法覆盖安装'), isTrue);
    expect(card.contains('知道了，不再提示'), isTrue);
  });

  testWidgets('v1.15.0 G17 引导卡：四步迁移清单可见，点「知道了」触发 onDismiss',
      (tester) async {
    var dismissed = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: UpgradeGuideCard(onDismiss: () => dismissed++),
        ),
      ),
    ));
    expect(UpgradeGuideCard.steps.length, 4);
    expect(find.text('从旧版本升级过来？'), findsOneWidget);
    for (final s in UpgradeGuideCard.steps) {
      expect(find.text(s), findsOneWidget);
    }
    await tester.tap(find.text('知道了，不再提示'));
    expect(dismissed, 1);
  });
}
