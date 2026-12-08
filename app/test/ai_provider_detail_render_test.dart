import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/pages/profile/ai_provider_detail_page.dart';
import 'package:tidy/providers/ai_provider.dart';
import 'package:tidy/services/prefs_store.dart';

/// 回归测试：AI 提供商详情页"模型列表"区域在真机上渲染成整块灰色
/// （v1.7.0 用户反馈）。本测试用完整真实组件树渲染该页，
/// 若构建期抛异常，takeException 会捕获并使测试失败，
/// CI 日志中可看到具体异常与堆栈。
void main() {
  testWidgets('AI 提供商详情页模型列表完整渲染（灰色块回归）', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final ai = AiProviderProvider(PrefsStore());
    await ai.init();

    final candidates =
        ai.providers.where((p) => ai.getModelsForProvider(p.id).isNotEmpty).toList();
    expect(candidates, isNotEmpty, reason: '内置种子应包含带模型的提供商');
    final provider = candidates.first;

    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AiProviderProvider>.value(value: ai),
        ],
        child: MaterialApp(home: AiProviderDetailPage(providerId: provider.id)),
      ),
    );
    // 分帧 pump，避免 pumpAndSettle 因持续动画挂起
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final exception = tester.takeException();
    expect(exception, isNull, reason: '页面构建期出现异常: $exception');

    // 模型列表应真实渲染：提供商开关 + 每个模型的启用开关
    final modelCount = ai.getModelsForProvider(provider.id).length;
    expect(find.byType(Switch), findsNWidgets(modelCount + 1));
    expect(find.text('添加模型'), findsOneWidget);
  });
}
