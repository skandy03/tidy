// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:tidy/api/api_client.dart';
import 'package:tidy/pages/fallback_page.dart';
import 'package:tidy/pages/profile/server_settings_page.dart';
import 'package:tidy/providers/server_settings_provider.dart';
import 'package:tidy/services/join_link_controller.dart';
import 'package:tidy/services/prefs_store.dart';
import 'package:tidy/utils/tap_throttle.dart';

/// v1.13.12 第 9 项（M-17 切片）：深链监听上提 + 防连点。
void main() {
  group('深链状态机（JoinLinkController）', () {
    test('未登录收到链接先暂存，登录成功后消费到同一邀请码', () {
      final c = JoinLinkController();
      final uri = Uri.parse('tidy://join?c=8CJW2M');

      expect(c.handleUri(uri, ready: false), JoinLinkAction.pending);
      expect(c.pendingCode, '8CJW2M');
      expect(c.hasPending, isTrue);

      // 登录成功 → 消费
      expect(c.consumePending(), '8CJW2M');
      expect(c.hasPending, isFalse);
      expect(c.consumePending(), isNull, reason: '暂存码只能消费一次');
    });

    test('重复投递同一链接不叠页，加入页退出后复位可再次进入', () {
      final c = JoinLinkController();
      final uri = Uri.parse('tidy://join?c=8CJW2M');

      expect(c.handleUri(uri, ready: true), JoinLinkAction.navigate);
      expect(c.lastCode, '8CJW2M');
      expect(c.handleUri(uri, ready: true), JoinLinkAction.ignore,
          reason: '重复投递不叠页');
      expect(c.handleUri(Uri.parse('tidy://join?c=ZZZZZZ'), ready: true),
          JoinLinkAction.ignore,
          reason: '加入页已在栈上，换码也不叠页');
      c.navigationFinished();
      expect(c.handleUri(uri, ready: true), JoinLinkAction.navigate,
          reason: '页面退出后去重状态复位');
    });

    test('无效邀请码返回 invalid，非邀请链接被忽略', () {
      final c = JoinLinkController();
      expect(c.handleUri(Uri.parse('tidy://join?c=!!'), ready: true),
          JoinLinkAction.invalid);
      expect(
          c.handleUri(Uri.parse('https://example.com/join?c=8CJW2M'), ready: true),
          JoinLinkAction.ignore);
      expect(c.handleUri(Uri.parse('tidy://open/item'), ready: true),
          JoinLinkAction.ignore);
    });
  });

  group('未登录冷启动 → 登录后自动进入加入页', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    testWidgets('暂存的邀请码在登录后自动压入加入页并预填', (tester) async {
      final controller = JoinLinkController();
      final navKey = GlobalKey<NavigatorState>();
      final provider = ServerSettingsProvider(ApiClient.instance, PrefsStore());
      await provider.init();

      // 冷启动未登录：链接先暂存
      expect(
        controller.handleUri(Uri.parse('tidy://join?c=8CJW2M'), ready: false),
        JoinLinkAction.pending,
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiClient>.value(value: ApiClient.instance),
            ChangeNotifierProvider<ServerSettingsProvider>.value(value: provider),
          ],
          child: MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('主界面')),
          ),
        ),
      );

      // 登录成功：消费暂存码 → 压栈加入页（与 main.dart 的 _pushJoinRoute 同构）
      final code = controller.consumePending();
      expect(code, '8CJW2M');
      navKey.currentState!
          .push(MaterialPageRoute(
            builder: (_) => ServerSettingsPage(initialInviteCode: code),
          ))
          .whenComplete(controller.navigationFinished);
      await tester.pumpAndSettle();

      expect(find.byType(ServerSettingsPage), findsOneWidget);
      expect(find.text('扫码加入家庭'), findsOneWidget);
      expect(find.text('8CJW2M'), findsOneWidget, reason: '邀请码已预填');

      // 重复投递同一链接：不叠页
      expect(
        controller.handleUri(Uri.parse('tidy://join?c=8CJW2M'), ready: true),
        JoinLinkAction.ignore,
      );
      await tester.pumpAndSettle();
      expect(find.byType(ServerSettingsPage), findsOneWidget);

      // 退出加入页 → 复位 → 同链接可再次进入
      navKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.byType(ServerSettingsPage), findsNothing);
      expect(
        controller.handleUri(Uri.parse('tidy://join?c=8CJW2M'), ready: true),
        JoinLinkAction.navigate,
      );
    });
  });

  group('无效链接与未知路由兜底', () {
    testWidgets('无效邀请链接落到兜底页并给出提示', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: FallbackPage.invalidLink(message: '邀请链接无效或已过期，请让屋主重新生成二维码后再扫'),
      ));

      expect(find.text('邀请链接无效'), findsOneWidget);
      expect(find.text('邀请链接无效或已过期，请让屋主重新生成二维码后再扫'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('未知路由落到统一兜底页（onUnknownRoute）', (tester) async {
      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
        navigatorKey: navKey,
        home: const Scaffold(body: Text('主界面')),
        onUnknownRoute: (settings) => MaterialPageRoute(
          settings: settings,
          builder: (_) => FallbackPage.unknownRoute(settings.name),
        ),
      ));

      navKey.currentState!.pushNamed('/no-such-page');
      await tester.pumpAndSettle();

      expect(find.byType(FallbackPage), findsOneWidget);
      expect(find.text('页面不存在'), findsOneWidget);
      expect(find.text('/no-such-page'), findsOneWidget);
    });
  });

  group('防连点（TapThrottle）', () {
    test('500ms 内重复点击被忽略，窗口过后放行', () {
      var t = DateTime(2026, 12, 20, 10, 0, 0);
      final throttle = TapThrottle(now: () => t);

      expect(throttle.allow(), isTrue);
      t = t.add(const Duration(milliseconds: 300));
      expect(throttle.allow(), isFalse, reason: '500ms 内连点必须被吞');
      t = t.add(const Duration(milliseconds: 250));
      expect(throttle.allow(), isTrue, reason: '窗口过后重新放行');
      t = t.add(const Duration(milliseconds: 100));
      expect(throttle.allow(), isFalse);

      throttle.reset();
      expect(throttle.allow(), isTrue);
    });

    test('默认窗口为 500ms', () {
      final throttle = TapThrottle();
      expect(throttle.window, const Duration(milliseconds: 500));
    });
  });
}
