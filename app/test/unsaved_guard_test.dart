// v1.15.0 A2（G11）：UnsavedGuard 共享离开保护 Widget 测试。
//
// 覆盖：脏态返回弹确认（取消留在页内 / 确认后 pop）、干净态直接返回、
// 区块参与者（UnsavedGuardContributor）的脏状态也会被宿主页面拦下。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/widgets/unsaved_guard.dart';

class _GuardHost extends StatefulWidget {
  const _GuardHost({this.dirty = false});
  final bool dirty;

  @override
  State<_GuardHost> createState() => _GuardHostState();
}

class _GuardHostState extends State<_GuardHost> with UnsavedGuard<_GuardHost> {
  String _value = 'a';

  @override
  String unsavedSignature() => _value;

  @override
  void initState() {
    super.initState();
    captureUnsavedBaseline();
    if (widget.dirty) _value = 'changed';
  }

  @override
  Widget build(BuildContext context) {
    return guardPop(
      child: Scaffold(
        appBar: AppBar(title: const Text('guard-host')),
        body: Center(child: Text('value=$_value')),
      ),
    );
  }
}

class _DirtyContributor extends StatefulWidget {
  const _DirtyContributor({this.dirty = false});
  final bool dirty;

  @override
  State<_DirtyContributor> createState() => _DirtyContributorState();
}

class _DirtyContributorState extends State<_DirtyContributor>
    with UnsavedGuardContributor<_DirtyContributor> {
  String _v = 'x';

  @override
  String unsavedSignature() => _v;

  @override
  void initState() {
    super.initState();
    captureContributorBaseline();
    if (widget.dirty) _v = 'edited';
  }

  @override
  Widget build(BuildContext context) => Text('contributor=$_v');
}

class _PageWithContributor extends StatefulWidget {
  const _PageWithContributor({this.contributorDirty = false});
  final bool contributorDirty;

  @override
  State<_PageWithContributor> createState() => _PageWithContributorState();
}

class _PageWithContributorState extends State<_PageWithContributor>
    with UnsavedGuard<_PageWithContributor> {
  @override
  String unsavedSignature() => 'page-const';

  @override
  void initState() {
    super.initState();
    captureUnsavedBaseline();
  }

  @override
  Widget build(BuildContext context) {
    return guardPop(
      child: Scaffold(
        appBar: AppBar(title: const Text('page-with-contributor')),
        body: _DirtyContributor(dirty: widget.contributorDirty),
      ),
    );
  }
}

Future<void> _openPage(WidgetTester tester, Widget page) async {
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => page),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('脏态返回：弹统一确认框，取消留在页内', (tester) async {
    await _openPage(tester, const _GuardHost(dirty: true));
    expect(find.text('guard-host'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('有未保存的修改，确定离开吗？'), findsOneWidget);

    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.text('guard-host'), findsOneWidget);
    expect(find.text('有未保存的修改，确定离开吗？'), findsNothing);
  });

  testWidgets('脏态返回：确认放弃后 pop 回上一页', (tester) async {
    await _openPage(tester, const _GuardHost(dirty: true));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃修改'));
    await tester.pumpAndSettle();
    expect(find.text('guard-host'), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('干净态返回：不弹确认直接 pop', (tester) async {
    await _openPage(tester, const _GuardHost(dirty: false));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('有未保存的修改，确定离开吗？'), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('区块参与者脏了：宿主页面同样拦截', (tester) async {
    await _openPage(tester, const _PageWithContributor(contributorDirty: true));
    expect(find.text('contributor=edited'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('有未保存的修改，确定离开吗？'), findsOneWidget);
  });

  testWidgets('区块参与者干净：宿主页面直接返回', (tester) async {
    await _openPage(tester, const _PageWithContributor(contributorDirty: false));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('有未保存的修改，确定离开吗？'), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  test('统一文案与落点守卫', () {
    // 三处宿主都接入了共享 mixin / 文案一致
    for (final rel in [
      'lib/pages/item/item_detail_page.dart',
      'lib/pages/space/space_edit_page.dart',
      'lib/pages/profile/barcode_settings_page.dart',
    ]) {
      expect(File(rel).readAsStringSync().contains('guardPop('), isTrue,
          reason: rel);
    }
    final guard =
        File('lib/widgets/unsaved_guard.dart').readAsStringSync();
    expect(guard.contains('有未保存的修改，确定离开吗？'), isTrue);
    expect(
      File('lib/widgets/item_maintenance_section.dart')
          .readAsStringSync()
          .contains('UnsavedGuardContributor'),
      isTrue,
    );
    expect(
      File('lib/widgets/family_barcode_card.dart')
          .readAsStringSync()
          .contains('UnsavedGuardContributor'),
      isTrue,
    );
  });
}
