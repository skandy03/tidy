import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'api/api_client.dart';
import 'providers/server_settings_provider.dart';
import 'providers/house_provider.dart';
import 'providers/item_provider.dart';
import 'providers/space_provider.dart';
import 'providers/category_provider.dart';
import 'providers/tag_provider.dart';
import 'providers/settings_provider.dart';
import 'providers/attribute_provider.dart';
import 'providers/notification_provider.dart';
import 'providers/ai_provider.dart';
import 'providers/family_ai_provider.dart';
import 'providers/family_barcode_provider.dart';
import 'providers/inventory_provider.dart';
import 'providers/loan_provider.dart';
import 'services/prefs_store.dart';
import 'services/update_service.dart';
import 'widgets/error_state_view.dart';
import 'pages/home_page.dart';
import 'pages/home/expired_items_page.dart';
import 'pages/inventory/inventory_list_page.dart';
import 'pages/loan/loan_list_page.dart';
import 'pages/notification/notification_page.dart';
import 'pages/profile/server_settings_page.dart';
import 'pages/profile/invite_scanner_page.dart' show parseInviteCode;
import 'utils/a11y.dart';
import 'utils/app_info.dart';
import 'services/notification_service.dart';
import 'theme/app_theme.dart';
import 'theme/app_spacing.dart';
import 'theme/app_text.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

void main() {
  // 临时启动诊断页已移除（问题修复后清理）；仅保留异步错误兜底日志，
  // 避免未捕获错误静默丢失。启动失败仍由 _failBoot → _ConnectionFailedPage 呈现。
  runZonedGuarded(() {
    WidgetsFlutterBinding.ensureInitialized();
    runApp(const _BootstrapApp());
  }, (Object error, StackTrace stack) {
    debugPrint('未捕获的异步错误: $error\n$stack');
  });
}

/// 启动壳：先读服务器配置，未配置时显示服务器配置页，配置完成后热切换到主应用。
///
/// ⚠️ 任意时刻全树只能有一个 MaterialApp。
/// 之前这里还包了一层外层 MaterialApp，导致 showDialog（默认
/// useRootNavigator: true）把弹窗挂到外层导航器上——那棵树里没有任何
/// Provider，弹窗里 context.read<HouseProvider>() 必然 ProviderNotFoundException
/// （「创建新家庭报错」的根因）。现在加载页/配置页各自短暂持有独立的
/// MaterialApp，进入主应用后只剩内层（带 Provider 的）那一个。
class _BootstrapApp extends StatelessWidget {
  const _BootstrapApp();

  @override
  Widget build(BuildContext context) => const _BootFlow();
}

/// 全局共用 MaterialApp 参数（加载页 / 连接失败页 / 配置页 / 主应用三阶段主题一致）
///
/// ⚠️ 全库唯一主题工厂入口：四处 MaterialApp 全部走这里，禁止再内联 ThemeData
/// （否则 ThemeExtension / warning token 只会在部分页面生效）。
/// 具体色板 pin、textTheme、ThemeExtension 注册全部收敛在 AppTheme.build。
ThemeData _appTheme(Brightness brightness) => AppTheme.build(brightness);

/// V6：系统字号放大时钳制文本缩放上限 1.3×，防止统计卡 / 物品卡布局溢出。
/// 四处 MaterialApp 都挂同一个 builder，保证全库行为一致。
/// v1.13.11 第 12 项（a11y）：实现移入 `utils/a11y.dart`（`a11yMediaQueryBuilder`），
/// 同时显式透传 `boldText` / `highContrast`，并让这两个开关可单测。
Widget _clampTextScale(BuildContext context, Widget? child) =>
    a11yMediaQueryBuilder(context, child);

/// 启动连接失败页：不依赖任何 Provider，只负责说清原因并给出下一步。
class _ConnectionFailedPage extends StatelessWidget {
  final String message;
  final String serverUrl;
  final bool authError;
  final VoidCallback onRetry;
  final VoidCallback onOpenSettings;

  const _ConnectionFailedPage({
    required this.message,
    required this.serverUrl,
    required this.authError,
    required this.onRetry,
    required this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context) {
    final detail = <String>[
      message,
      if (serverUrl.isNotEmpty) '当前服务器：$serverUrl',
    ].join('\n\n');

    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      body: SafeArea(
        child: ErrorStateView(
          icon: authError ? Icons.lock_clock_rounded : Icons.wifi_off_rounded,
          message: authError ? '登录已过期' : '无法连接服务器',
          detail: detail,
          retryLabel: '重试',
          onRetry: onRetry,
          secondaryLabel: authError ? '去重新登录' : '去服务器设置',
          onSecondary: onOpenSettings,
        ),
      ),
    );
  }
}

class _BootFlow extends StatefulWidget {
  const _BootFlow();

  @override
  State<_BootFlow> createState() => _BootFlowState();
}

class _BootFlowState extends State<_BootFlow> {
  NestBackApp? _app;
  bool _loading = true;
  String _stage = '';
  ServerSettingsProvider? _serverProvider;
  ApiClient? _api;
  Timer? _watchdog;

  /// 启动失败原因（非空时显示「连接失败」页，而不是无限转圈）。
  String? _bootError;

  /// 失败是否由登录过期（401）引起：决定失败页的标题与按钮文案。
  bool _bootAuthError = false;

  void _setStage(String s) {
    if (!mounted) return;
    setState(() => _stage = s);
  }

  /// v1.7.18 P7：401 → 根状态机切换，不再往导航栈压登录页。
  /// 卸载整棵旧主界面树（连同导航栈与旧 token 时代加载的数据），
  /// root 落到既有登录页分支；登录成功 → onConfigured(_bootstrap)
  /// 重建主界面并全量重载数据——闭环成立，不存在栈回不去的问题。
  void _handleUnauthorized() {
    if (!mounted) return;
    setState(() {
      _app = null;
      _loading = false;
      _bootError = null;
      _bootAuthError = false;
    });
  }

  @override
  void initState() {
    super.initState();
    // 关键：启动链必须等首帧绘制完成之后再执行（addPostFrameCallback）。
    // 之前直接在 initState 里同步启动，真机上（Redmi K80/HyperOS2）
    // 卡死在系统启动图——首帧永远出不来。先让加载页画出来，
    // 再逐步执行启动任务，同时把当前阶段显示在加载页上。
    // 看门狗在 _bootstrap 里创建（重试时会重建，见 _failBoot）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _bootstrap();
    });
  }

  /// 启动失败收口：结束加载，落到「连接失败」页。
  void _failBoot(String msg, {bool authError = false}) {
    if (!_loading) return; // 幂等：看门狗与外层 catch 可能先后触发
    _watchdog?.cancel();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _app = null;
      _bootError = msg;
      _bootAuthError = authError;
    });
  }

  @override
  void dispose() {
    _watchdog?.cancel();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    if (!mounted) return;
    // 看门狗统一在这里创建/重建：失败页点「重试」会再次进入本方法，
    // 若只在 initState 创建，重试后再卡住就永远没人收口（M7）。
    // 预算：init 10s + 预检 6s + _buildApp 20s = 36s < 40s。
    _watchdog?.cancel();
    _watchdog = Timer(const Duration(seconds: 40), () {
      if (mounted && _loading) {
        _failBoot('启动超时（40 秒），卡在阶段「$_stage」');
      }
    });

    setState(() {
      _loading = true;
      _app = null;
      _bootError = null;
      _bootAuthError = false;
    });

    _setStage('初始化组件…');
    final api = ApiClient.instance;
    final prefsStore = PrefsStore();
    final serverProvider = ServerSettingsProvider(api, prefsStore);
    _serverProvider = serverProvider;
    _api = api;

    _setStage('读取服务器配置…');
    try {
      await serverProvider.init().timeout(const Duration(seconds: 10));
    } catch (e) {
      // 本地存储读取异常，不是网络问题：落到服务器配置页让用户重填。
      // 这里必须显式取消看门狗，否则 40 秒后会对着配置页误报超时。
      debugPrint('读取配置失败: $e');
      if (!mounted) return;
      _watchdog?.cancel();
      setState(() {
        _loading = false;
      });
      return;
    }

    // 未配置服务器或无 token：显示服务器配置页（正常分支，不能走 _failBoot）
    if (!serverProvider.isConfigured) {
      if (!mounted) return;
      _watchdog?.cancel();
      setState(() {
        _loading = false;
      });
      return;
    }

    // 连通性预检：免鉴权 /api/health，6 秒内出结论。
    // 弱网/服务器停机时快速失败，而不是让后面的并发加载一起卡住。
    _setStage('检查服务器连接…');
    final health = await api.checkHealth();
    if (!mounted) return;
    if (!health.ok) {
      _failBoot('无法连接服务器：${health.message ?? '未知原因'}');
      return;
    }

    try {
      final app = await _buildApp(api, prefsStore, serverProvider)
          .timeout(const Duration(seconds: 20));
      if (!mounted) return;
      _watchdog?.cancel();
      setState(() {
        _app = app;
        _loading = false;
      });
    } catch (e) {
      // 401 与网络故障要区分：前者引导重新登录，后者引导检查服务器地址
      final isAuth = e is ApiException && e.statusCode == 401;
      // v1.8.2 G9：启动失败页不直出异常原文（debugPrint 留排查线索）
      debugPrint('启动失败: $e');
      _failBoot(
        e is TimeoutException
            ? '启动超时（启动中某一步骤超过 20 秒）'
            : '启动失败，请检查服务器连接后重试',
        authError: isAuth,
      );
    }
  }

  Future<NestBackApp> _buildApp(ApiClient api, PrefsStore prefsStore,
      ServerSettingsProvider serverProvider) async {
    _setStage('加载主数据…');
    final houseProvider = HouseProvider(api);
    final attributeProvider = AttributeProvider(api);
    final itemProvider = ItemProvider(api);
    final spaceProvider = SpaceProvider(api);
    // v1.9.2 B/L5：切换家庭后显式重载 item/space（此前各消费页刷新口径不一，
    // 跨家庭切换后首页列表/层级树/网格卡可能残留旧家庭数据）。
    // v1.9.5 K1：familyAiProvider 在 onHouseSwitched 之后创建，这里用 late 持有引用，
    // 回调触发时（用户切家庭，必然晚于创建）一定已赋值。
    late final FamilyAiProvider familyForSwitch;
    // v1.11.0 C1：协作模块 provider 同样在 onHouseSwitched 之后创建，
    // 用 late 持有引用（回调触发必然晚于创建）；与 familyAiProvider 同一模式。
    late final LoanProvider loanForSwitch;
    late final InventoryProvider inventoryForSwitch;
    late final FamilyBarcodeProvider familyBarcodeForSwitch;
    houseProvider.onHouseSwitched = (house) {
      unawaited(spaceProvider.loadSpaces(house.id).catchError((e) {
        debugPrint('切换家庭后重载空间失败: $e');
      }));
      unawaited(itemProvider.loadItems(house.id).catchError((e) {
        debugPrint('切换家庭后重载物品失败: $e');
      }));
      // v1.9.5 K1：切换家庭后刷新家庭 AI 概览（验收 9：角标随家庭变化）
      unawaited(familyForSwitch.load(house.id).catchError((e) {
        debugPrint('切换家庭后重载家庭 AI 概览失败: $e');
      }));
      // v1.11.0 C1：协作模块（借出 / 盘点）切家重载——借出/分派都是家庭维度，
      // 不重载会在新家庭里看到旧家庭的单。best-effort，失败静默。
      unawaited(loanForSwitch.loadForHouse(house.id).catchError((e) {
        debugPrint('切换家庭后重载借出失败: $e');
      }));
      unawaited(inventoryForSwitch.loadForHouse(house.id).catchError((e) {
        debugPrint('切换家庭后重载盘点失败: $e');
      }));
      // v1.12.0 C3：切换家庭后重载家庭公用扫码源概览（旧服务端 404 静默）
      unawaited(familyBarcodeForSwitch.load(house.id).catchError((e) {
        debugPrint('切换家庭后重载家庭扫码配置失败: $e');
      }));
    };
    final categoryProvider = CategoryProvider(api);
    final tagProvider = TagProvider(api);
    final settingsProvider = SettingsProvider();
    final notificationProvider = NotificationProvider(api);
    final aiProviderProvider = AiProviderProvider(prefsStore);
    // v1.9.5 K1：家庭公用 AI 只读概览，注入本机 provider 供有效判定使用
    final familyAiProvider = FamilyAiProvider(api);
    familyForSwitch = familyAiProvider;
    aiProviderProvider.attachFamily(familyAiProvider);
    // v1.11.0 C1：协作模块（借出 / 盘点）provider
    loanForSwitch = LoanProvider(api);
    inventoryForSwitch = InventoryProvider(api);
    final loanProvider = loanForSwitch;
    final inventoryProvider = inventoryForSwitch;
    final familyBarcodeProvider = FamilyBarcodeProvider(api);
    familyBarcodeForSwitch = familyBarcodeProvider;

    await Future.wait([
      houseProvider.init().timeout(const Duration(seconds: 15)),
      settingsProvider.init().timeout(const Duration(seconds: 5)),
      aiProviderProvider.init().timeout(const Duration(seconds: 5)),
      AppInfo.init().timeout(const Duration(seconds: 5)),
      NotificationService().init().timeout(const Duration(seconds: 5)),
      Future.delayed(const Duration(milliseconds: 500)),
    ]);

    if (houseProvider.currentHouse != null) {
      final houseId = houseProvider.currentHouse!.id;
      await Future.wait([
        attributeProvider.loadAttributes().timeout(const Duration(seconds: 15)),
        spaceProvider.loadSpaces(houseId).timeout(const Duration(seconds: 15)),
        itemProvider.loadItems(houseId).timeout(const Duration(seconds: 15)),
        categoryProvider.loadCategories().timeout(const Duration(seconds: 15)),
        tagProvider.loadTags().timeout(const Duration(seconds: 15)),
        notificationProvider.loadNotifications().timeout(const Duration(seconds: 15)),
        // v1.9.5 K1：家庭 AI 概览随主数据一起加载（失败静默，不阻塞进入主界面）
        familyAiProvider.load(houseId).timeout(const Duration(seconds: 15)),
        // v1.12.0 C3：家庭公用扫码源概览随主数据一起加载（失败静默）
        familyBarcodeProvider.load(houseId).timeout(const Duration(seconds: 15)),
      ]);
      // v1.11.0 C1：协作模块初始加载——借出/分派角标随启动刷新，
      // best-effort（失败静默），不阻塞进入主界面。
      unawaited(loanProvider.loadForHouse(houseId).then((_) {
        // v1.13.11 第 11 项（F3）：借出提醒自愈——换设备/重装/改设置后本地排程全丢，
        // 启动时按服务端 active 借单全量重排（best-effort，失败静默）。
        final active = loanProvider.loans.where((l) => l.isActive).toList();
        return NotificationService().refreshLoanReminders(active, settingsProvider);
      }).catchError((e) {
        debugPrint('启动加载借出失败: $e');
      }));
      unawaited(inventoryProvider.loadForHouse(houseId).catchError((e) {
        debugPrint('启动加载盘点失败: $e');
      }));
    }

    _setStage('检查提醒与更新…');
    try {
      NotificationService().onNotificationSent = (title, body, type, itemId) {
        notificationProvider.addNotification(
          title: title,
          body: body,
          type: type,
          itemId: itemId,
        );
      };
      // 通知检查是串行的 N+1 请求，弱网下可达数分钟：整体 8 秒封顶，
      // 超时就放弃本次检查（下次启动会再查），绝不阻塞进入主界面。
      // 必须顺序执行：schedule 内含 cancelAllNotifications()，
      // 与 immediate 并行会互相取消、通知 id 冲突。
      await Future(() async {
        await NotificationService()
            .checkAndSendImmediateReminders(api, settingsProvider);
        await NotificationService()
            .checkAndScheduleExpireReminders(api, settingsProvider);
      }).timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('Notification initialization error: $e');
    }

    // C 项：每日巡检汇总——刷新调度（开关/时间/计数快照）。
    // 计数涉及逐物品属性请求：独立后台跑 + 12s 封顶，不阻塞进入主界面。
    unawaited(NotificationService()
        .refreshDailySummarySchedule(api, settingsProvider)
        .timeout(const Duration(seconds: 12), onTimeout: () {})
        .catchError((e) {
      debugPrint('Daily summary schedule error: $e');
    }));

    // v1.9.5 L4：恢复更新自动检查（仓库已 Public，匿名 releases API 200）。
    // fire-and-forget、24h 缓存内不打网络；发现新版写一条应用内通知（type=update），
    // 与过期提醒同一通道；网络失败由 UpdateService 静默吞掉，绝不阻塞进入主界面。
    unawaited(() async {
      try {
        final r = await UpdateService.checkAuto();
        if (r.ok && r.hasUpdate) {
          await notificationProvider.addNotification(
            title: '发现新版本 ${r.latestVersion}',
            body: '当前版本 ${AppInfo.version}，可前往「我的 → 关于 → 检查更新」获取',
            type: 'update',
          );
        }
      } catch (_) {
        // 静默：更新检查失败不影响主流程
      }
    }());

    return NestBackApp(
      api: api,
      onUnauthorized: _handleUnauthorized,
      serverProvider: serverProvider,
      houseProvider: houseProvider,
      attributeProvider: attributeProvider,
      itemProvider: itemProvider,
      spaceProvider: spaceProvider,
      categoryProvider: categoryProvider,
      tagProvider: tagProvider,
      settingsProvider: settingsProvider,
      notificationProvider: notificationProvider,
      aiProviderProvider: aiProviderProvider,
      familyAiProvider: familyAiProvider,
      familyBarcodeProvider: familyBarcodeProvider,
      inventoryProvider: inventoryProvider,
      loanProvider: loanProvider,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      // 阶段一：加载页（独立 MaterialApp，进入下一阶段时整个换掉）
      // 注意：内容必须抽成独立 widget 放进 MaterialApp 树内——若用外层
      // context 取 Theme.of(context)，拿到的是 MaterialApp 之上的兜底浅色
      // 主题，深色模式下会出现"深底配浅色图形+深色文字"看不见的问题。
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [
          Locale('zh', 'CN'),
          Locale('en', 'US'),
        ],
        locale: const Locale('zh', 'CN'),
        theme: _appTheme(Brightness.light),
        darkTheme: _appTheme(Brightness.dark),
        themeMode: ThemeMode.system,
        builder: _clampTextScale,
        home: _LoadingPage(stage: _stage),
      );
    }
    if (_bootError != null) {
      // 阶段二'：连接失败（网络不通 / 登录过期）。停在这里，给重试与设置入口，
      // 不再无限转圈，也不进入一个各页都是空数据的主界面。
      // MaterialApp 参数与加载页保持一致，避免中文日期控件与暗色模式错乱。
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [
          Locale('zh', 'CN'),
          Locale('en', 'US'),
        ],
        locale: const Locale('zh', 'CN'),
        theme: _appTheme(Brightness.light),
        darkTheme: _appTheme(Brightness.dark),
        themeMode: ThemeMode.system,
        builder: _clampTextScale,
        home: _ConnectionFailedPage(
          message: _bootError!,
          serverUrl: _serverProvider?.serverUrl ?? '',
          authError: _bootAuthError,
          onRetry: _bootstrap,
          onOpenSettings: () => setState(() {
            _bootError = null;
            _bootAuthError = false;
          }),
        ),
      );
    }
    if (_app != null) {
      // 阶段三：主应用（NestBackApp 内部有唯一的 MaterialApp，
      // Provider 全部挂在这棵 MaterialApp 之上，弹窗也在树内）
      // v1.13.4：稳定 ObjectKey(_app)，仅在 _app 实例变化时重建 provider 树，
      // 避免无关 build 卸载整棵 NestBackApp 丢导航栈与页面状态
      return KeyedSubtree(
        key: ObjectKey(_app),
        child: _app!,
      );
    }
    // 阶段二：服务器配置页。
    // 关键：ServerSettingsPage 的 initState 会 context.read<ServerSettingsProvider>()，
    // 这里必须显式提供，否则首次启动（未配置服务器）必然 ProviderNotFoundException。
    // 登录成功后 onConfigured → _bootstrap 切到阶段三。
    final sp = _serverProvider;
    if (sp == null) {
      // 过渡帧没有 MaterialApp/Theme，按系统深浅色给底色，避免深色手机白闪
      final dark =
          MediaQuery.platformBrightnessOf(context) == Brightness.dark;
      return Material(
        color: AppTheme.pageBackground(dark ? Brightness.dark : Brightness.light),
        child: const Center(child: CircularProgressIndicator()),
      );
    }
    return MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: _api!),
        ChangeNotifierProvider<ServerSettingsProvider>.value(value: sp),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [
          Locale('zh', 'CN'),
          Locale('en', 'US'),
        ],
        locale: const Locale('zh', 'CN'),
        theme: _appTheme(Brightness.light),
        darkTheme: _appTheme(Brightness.dark),
        themeMode: ThemeMode.system,
        builder: _clampTextScale,
        home: ServerSettingsPage(onConfigured: _bootstrap),
      ),
    );
  }
}

/// 加载页内容。独立 widget，建在 MaterialApp 树内，Theme/MediaQuery 取值
/// 才能跟随系统深浅模式（修复深色启动页"黑乎乎看不见"）。
class _LoadingPage extends StatelessWidget {
  final String stage;
  const _LoadingPage({required this.stage});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // 启动页主视觉（万物至简，生活 Tidy）
            // H2 图形按深浅模式切换资源；深色用浅绿版，保证首帧对比度 ≥ AA
            Flexible(
              child: Image.asset(
                Theme.of(context).brightness == Brightness.dark
                    ? 'assets/splash_welcome_dark.png'
                    : 'assets/splash_welcome.png',
                fit: BoxFit.contain,
                width: 150,
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            Text('简物 tidy', style: AppText.titleLarge(context)),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '万物至简，生活 Tidy',
              style: AppText.bodySmall(context).copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.xxl),
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            if (stage.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.lg),
              Text(
                stage,
                style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ],
            const SizedBox(height: AppSpacing.xxl + AppSpacing.xl),
          ],
        ),
      ),
    );
  }
}

class NestBackApp extends StatelessWidget {
  final ApiClient api;
  final ServerSettingsProvider serverProvider;
  final HouseProvider houseProvider;
  final AttributeProvider attributeProvider;
  final ItemProvider itemProvider;
  final SpaceProvider spaceProvider;
  final CategoryProvider categoryProvider;
  final TagProvider tagProvider;
  final SettingsProvider settingsProvider;
  final NotificationProvider notificationProvider;
  final AiProviderProvider aiProviderProvider;
  final FamilyAiProvider familyAiProvider;
  final FamilyBarcodeProvider familyBarcodeProvider;
  final InventoryProvider inventoryProvider;
  final LoanProvider loanProvider;
  final VoidCallback onUnauthorized;

  const NestBackApp({
    super.key,
    required this.api,
    required this.serverProvider,
    required this.houseProvider,
    required this.attributeProvider,
    required this.itemProvider,
    required this.spaceProvider,
    required this.categoryProvider,
    required this.tagProvider,
    required this.settingsProvider,
    required this.notificationProvider,
    required this.aiProviderProvider,
    required this.familyAiProvider,
    required this.familyBarcodeProvider,
    required this.inventoryProvider,
    required this.loanProvider,
    required this.onUnauthorized,
  });

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: api),
        ChangeNotifierProvider.value(value: serverProvider),
        ChangeNotifierProvider.value(value: houseProvider),
        ChangeNotifierProvider.value(value: itemProvider),
        ChangeNotifierProvider.value(value: spaceProvider),
        ChangeNotifierProvider.value(value: settingsProvider),
        ChangeNotifierProvider.value(value: attributeProvider),
        ChangeNotifierProvider.value(value: categoryProvider),
        ChangeNotifierProvider.value(value: tagProvider),
        ChangeNotifierProvider.value(value: notificationProvider),
        ChangeNotifierProvider.value(value: aiProviderProvider),
        // v1.9.5 K1：家庭 AI 概览（FamilyAiCard 保存后由 K6 触发 reload）
        ChangeNotifierProvider.value(value: familyAiProvider),
        ChangeNotifierProvider.value(value: familyBarcodeProvider),
        // v1.11.0 C1：协作模块（借出 / 盘点）provider，页面经 context.read 取用
        ChangeNotifierProvider.value(value: inventoryProvider),
        ChangeNotifierProvider.value(value: loanProvider),
      ],
      child: _AuthGate(
        // v1.7.18 P7：401 处理回调由根状态机（_BootFlowState）传入。
        onUnauthorized: onUnauthorized,
        // v1.13.11 第 10 项（F7）：登出也走同一条回退路径（卸载主界面树 → 登录页）
        serverProvider: serverProvider,
        child: MaterialApp(
          navigatorKey: navigatorKey,
          title: '简物-收纳提醒',
          debugShowCheckedModeBanner: false,
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [
            Locale('zh', 'CN'),
            Locale('en', 'US'),
          ],
          locale: const Locale('zh', 'CN'),
          // 主应用与加载/配置页共用同一主题工厂（此前这里内联重写过一份，
          // 导致全局主题改动只在启动阶段生效）
          theme: _appTheme(Brightness.light),
          darkTheme: _appTheme(Brightness.dark),
          themeMode: ThemeMode.system,
          builder: _clampTextScale,
          initialRoute: '/',
          onGenerateRoute: (settings) {
            if (settings.name == '/expired') {
              final isExpiring = settings.arguments as bool? ?? true;
              return MaterialPageRoute(
                builder: (context) => ExpiredItemsPage(isExpiring: isExpiring),
              );
            }
            if (settings.name == '/notifications') {
              return MaterialPageRoute(
                builder: (context) => const NotificationPage(),
              );
            }
            if (settings.name == '/inventory') {
              return MaterialPageRoute(
                builder: (context) => const InventoryListPage(),
              );
            }
            if (settings.name == '/loans') {
              return MaterialPageRoute(
                builder: (context) => const LoanListPage(),
              );
            }
            return null;
          },
          routes: {
            '/': (context) => const HomePage(),
          },
        ),
      ),
    );
  }
}

/// 401 全局拦截：跳转服务器配置页要求重新登录。
class _AuthGate extends StatefulWidget {
  final Widget child;
  final VoidCallback onUnauthorized;

  /// v1.13.11 第 10 项（F7）：监听登出信号，与 401 同一条回退路径
  final ServerSettingsProvider serverProvider;

  const _AuthGate({
    required this.child,
    required this.onUnauthorized,
    required this.serverProvider,
  });

  @override
  State<_AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<_AuthGate> {
  StreamSubscription<Uri>? _linkSub;
  String? _lastHandledLink;

  @override
  void initState() {
    super.initState();
    ApiClient.instance.onUnauthorized.addListener(_onUnauthorized);
    // v1.13.11 第 10 项（F7）：登出后必须回到登录页，复用 401 的根回退路径
    widget.serverProvider.onLoggedOut.addListener(_onLoggedOut);
    _initJoinLinks();
  }

  @override
  void dispose() {
    ApiClient.instance.onUnauthorized.removeListener(_onUnauthorized);
    widget.serverProvider.onLoggedOut.removeListener(_onLoggedOut);
    _linkSub?.cancel();
    super.dispose();
  }

  /// v1.11.9 改动 5：外部 `tidy://join?c=XXXX` 唤起 App 时进入加入流程。
  /// 复用扫码解析 parseInviteCode；未登录时落到 ServerSettingsPage 的 join 模式
  /// （该页本身就是登录/注册/加入的引导页，天然满足「未登录先引导」）。
  Future<void> _initJoinLinks() async {
    final links = AppLinks();
    // 冷启动：App 被链接直接拉起
    try {
      final initial = await links.getInitialLink();
      if (initial != null) _handleJoinUri(initial);
    } catch (_) {
      // 部分平台无 initial link，忽略
    }
    // 热启动：App 在后台被链接唤醒
    _linkSub = links.uriLinkStream.listen((uri) => _handleJoinUri(uri));
  }

  void _handleJoinUri(Uri uri) {
    if (uri.scheme != 'tidy' || uri.host != 'join') return;
    final raw = uri.toString();
    if (raw == _lastHandledLink) return; // 去重：后台恢复可能重复投递
    _lastHandledLink = raw;
    final code = parseInviteCode(raw);
    if (code == null) return;
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    nav.push(MaterialPageRoute(
      builder: (_) => ServerSettingsPage(initialInviteCode: code),
    ));
  }

  void _onUnauthorized(int count) {
    // v1.7.18 P7：401 处理上移到根状态机（onUnauthorized 回调）。
    // 旧实现 pushAndRemoveUntil 压登录页清空全栈，而登录成功的回调只做
    // popUntil(isFirst)——清栈后登录页自己已是第一页，popUntil 无处可退，
    // 真机卡死在登录页；且旧主界面树未卸载、数据是旧凭证加载的。
    widget.onUnauthorized();
  }

  /// v1.13.11 第 10 项（F7）：登出后与 401 一样卸载主界面树、落回登录页
  void _onLoggedOut() {
    widget.onUnauthorized();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
