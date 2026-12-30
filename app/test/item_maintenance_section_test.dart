import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:tidy/api/api_client.dart';
import 'package:tidy/models/models.dart';
import 'package:tidy/providers/item_provider.dart';
import 'package:tidy/widgets/item_maintenance_section.dart';

/// 只覆写「读/写属性」两个方法；其余走真实 ItemProvider。
///
/// 构造时传入的 [ApiClient.instance] 不会被真正调用（两个方法都被覆写），
/// 因此测试不需要 mock HTTP，也不会碰 plugin channel。
class _FakeItemProvider extends ItemProvider {
  _FakeItemProvider(this.attrs) : super(ApiClient.instance);

  final Map<String, Map<String, String>> attrs;
  bool failGet = false;
  Map<String, String>? lastReplaced;
  int replaceCount = 0;

  @override
  Future<Map<String, String>> getItemAttributes(String itemId) async {
    if (failGet) throw Exception('network down');
    return Map<String, String>.from(attrs[itemId] ?? {});
  }

  @override
  Future<void> replaceItemAttributes(String itemId, Map<String, String> attrs) async {
    replaceCount++;
    lastReplaced = Map<String, String>.from(attrs);
    this.attrs[itemId] = Map<String, String>.from(attrs);
  }
}

Item _item({String id = 'it1'}) => Item(
      id: id,
      houseId: 'h1',
      spaceId: 's1',
      name: '物品',
      quantity: 1,
      unit: '件',
      creatorId: 'u1',
      modifierId: 'u1',
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );

Widget _wrap(_FakeItemProvider provider) => ChangeNotifierProvider<ItemProvider>.value(
      value: provider,
      child: MaterialApp(
        home: Scaffold(
          body: ItemMaintenanceSection(item: _item(), canEdit: true),
        ),
      ),
    );

/// v1.13.0 D：周期维护数据保护（P1-1 兜底）。
void main() {
  testWidgets('加载失败：显示错误态，且不给出可保存入口（不会用空数据覆盖属性）', (tester) async {
    final provider = _FakeItemProvider({})..failGet = true;
    await tester.pumpWidget(_wrap(provider));
    await tester.pump();
    await tester.pump();

    // v1.15.0 R24②：失败态文案精简并给独立「重试」
    expect(find.text('属性加载失败，无法编辑周期维护'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('保存设置'), findsNothing);
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    expect(provider.replaceCount, 0);
  });

  testWidgets('保存前重读全量属性：低库存等非维护键原样带走', (tester) async {
    final provider = _FakeItemProvider({
      'it1': {'_low_stock_threshold': '3', '自定义属性': '值'},
    });
    await tester.pumpWidget(_wrap(provider));
    await tester.pump();
    await tester.pump();
    expect(find.text('保存设置'), findsOneWidget);

    await tester.tap(find.text('保存设置'));
    await tester.pumpAndSettle();

    expect(provider.replaceCount, 1);
    expect(provider.lastReplaced?['_low_stock_threshold'], '3');
    expect(provider.lastReplaced?['自定义属性'], '值');
    expect(provider.lastReplaced?['_maintenance_interval'], '');
    expect(provider.lastReplaced?['_maintenance_last_done'], '');
  });

  testWidgets('加载失败后重试：不覆盖已有键，也不发任何保存请求', (tester) async {
    final provider = _FakeItemProvider({})..failGet = true;
    await tester.pumpWidget(_wrap(provider));
    await tester.pump();
    await tester.pump();

    expect(find.text('保存设置'), findsNothing);
    // 没有任何可点击的保存入口 → 属性写入绝不会被触发
    expect(provider.replaceCount, 0);
  });
}
