// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tidy/pages/item/detail_sections/usage_increment_button.dart';

Widget _wrap({required bool canEdit, required VoidCallback onPressed}) {
  return MaterialApp(
    home: Scaffold(
      body: UsageIncrementButton(canEdit: canEdit, onPressed: onPressed),
    ),
  );
}

/// v1.13.12 第 6 项（§四-C.8）：只读角色「使用 +1」门控。
void main() {
  testWidgets('viewer（canEdit=false）：不渲染「使用+1」，也不可触发', (tester) async {
    var taps = 0;
    await tester.pumpWidget(_wrap(canEdit: false, onPressed: () => taps++));

    expect(find.text('使用+1'), findsNothing);
    expect(find.byType(TextButton), findsNothing);
    expect(tester.takeException(), isNull);
    expect(taps, 0);
  });

  testWidgets('editor（canEdit=true）：渲染「使用+1」且点击触发回调', (tester) async {
    var taps = 0;
    await tester.pumpWidget(_wrap(canEdit: true, onPressed: () => taps++));

    expect(find.text('使用+1'), findsOneWidget);
    await tester.tap(find.text('使用+1'));
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets('角色变化（false → true）：按钮随重建出现', (tester) async {
    var taps = 0;
    await tester.pumpWidget(_wrap(canEdit: false, onPressed: () => taps++));
    expect(find.text('使用+1'), findsNothing);

    await tester.pumpWidget(_wrap(canEdit: true, onPressed: () => taps++));
    expect(find.text('使用+1'), findsOneWidget);
  });
}
