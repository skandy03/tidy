import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/models/models.dart';
import 'package:tidy/pages/loan/loan_detail_page.dart';

/// v1.13.11 第 8 项（T441）：借单详情事件流水补操作者署名。
/// - 成员在册 → 显示家庭内显示名
/// - 已移除 / 已退出 / 成员列表拉取失败 → 「已离组成员」
/// - actor_user_id 为空（历史数据）→ 「系统」
void main() {
  LoanEvent makeEvent({String actor = 'u1', String type = 'created', int qty = 2}) {
    return LoanEvent(
      id: 'e1',
      loanId: 'l1',
      eventType: type,
      actorUserId: actor,
      quantity: qty,
      createdAt: DateTime.utc(2026, 12, 25, 10, 30),
    );
  }

  test('loanActorName：在册 / 离组 / 空 actor 三态', () {
    const names = {'u1': '小明'};
    expect(loanActorName('u1', names), '小明');
    expect(loanActorName('u9', names), '已离组成员');
    expect(loanActorName('', names), '系统');
    expect(loanActorName('u1', const {}), '已离组成员');
  });

  testWidgets('LoanEventTile 渲染操作者昵称', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LoanEventTile(
            event: makeEvent(),
            memberNames: const {'u1': '小明'},
          ),
        ),
      ),
    );
    expect(find.text('创建借出'), findsOneWidget);
    final subtitle = tester
        .widget<Text>(find.byWidgetPredicate(
            (w) => w is Text && w.data != null && w.data!.contains('件')))
        .data!;
    expect(subtitle.contains('小明'), isTrue, reason: subtitle);
    expect(subtitle.contains('2 件'), isTrue, reason: subtitle);
  });

  testWidgets('LoanEventTile 对已离组成员回退文案', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LoanEventTile(
            event: makeEvent(actor: 'gone-user', type: 'returned', qty: 1),
            memberNames: const {'u1': '小明'},
          ),
        ),
      ),
    );
    expect(find.text('归还'), findsOneWidget);
    final subtitle = tester
        .widget<Text>(find.byWidgetPredicate(
            (w) => w is Text && w.data != null && w.data!.contains('件')))
        .data!;
    expect(subtitle.contains('已离组成员'), isTrue, reason: subtitle);
  });

  testWidgets('LoanEventTile 空 actor 显示「系统」', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LoanEventTile(
            event: makeEvent(actor: '', type: 'extended'),
            memberNames: const {'u1': '小明'},
          ),
        ),
      ),
    );
    final subtitle = tester
        .widget<Text>(find.byWidgetPredicate(
            (w) => w is Text && w.data != null && w.data!.contains('件')))
        .data!;
    expect(subtitle.contains('系统'), isTrue, reason: subtitle);
  });
}
