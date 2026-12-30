// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/widgets/highlight_text.dart';

Future<void> _pump(WidgetTester tester, String text, String query) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: HighlightText(text, query: query)),
    ),
  );
}

List<TextSpan> _spans(WidgetTester tester) {
  final rich = tester.widget<Text>(find.byType(Text));
  final span = rich.textSpan! as TextSpan;
  return (span.children ?? const <InlineSpan>[]).cast<TextSpan>();
}

void main() {
  testWidgets('v1.15.0 V4：命中词局部高亮，其余文字原样拼接', (tester) async {
    await _pump(tester, '充电器 快充版', '快充');
    final spans = _spans(tester);
    expect(spans.map((s) => s.text).join(), '充电器 快充版');
    expect(
      spans
          .where((s) => s.style?.fontWeight == FontWeight.w600)
          .map((s) => s.text)
          .toList(),
      ['快充'],
    );
  });

  testWidgets('空查询退回纯文本', (tester) async {
    await _pump(tester, '充电器', '   ');
    final text = tester.widget<Text>(find.byType(Text));
    expect(text.textSpan, isNull);
    expect(text.data, '充电器');
  });

  testWidgets('无命中退回纯文本', (tester) async {
    await _pump(tester, '充电器', '不存在');
    final text = tester.widget<Text>(find.byType(Text));
    expect(text.textSpan, isNull);
  });

  testWidgets('多次命中全部高亮且大小写不敏感', (tester) async {
    await _pump(tester, 'USB USB 线', 'usb');
    final spans = _spans(tester);
    expect(
      spans.where((s) => s.style?.fontWeight == FontWeight.w600).length,
      2,
    );
    expect(spans.map((s) => s.text).join(), 'USB USB 线');
  });

  testWidgets('空文本不渲染高亮', (tester) async {
    await _pump(tester, '', 'usb');
    final text = tester.widget<Text>(find.byType(Text));
    expect(text.textSpan, isNull);
  });
}
