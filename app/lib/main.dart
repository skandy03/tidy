import 'dart:async';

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
import 'services/prefs_store.dart';
import 'widgets/error_state_view.dart';
import 'pages/home_page.dart';
import 'pages/home/expired_items_page.dart';
import 'pages/notification/notification_page.dart';
import 'pages/profile/server_settings_page.dart';
import 'utils/app_info.dart';
import 'services/notification_service.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

/// 启动诊断：收集启动过程中的所有错误。
/// release 模式下默认只渲染一个灰盒子，看不到原因；把错误记录下来显示到屏幕上，
/// 真机出问题时用户截图即可定位。问题修复后可整体移除。
class StartupDiagnostics {
  static final ValueNotifier<List<String>> errors = ValueNotifier<List<String>>([]);

  /// 启动阶段（加载页期间）为 true：错误全屏显示帮助定位。
  /// 启动完成后置 false：错误只弹提示条，绝不再接管整个界面。
  static bool startupPhase = true;

  static void report(String message) {
    if (startupPhase) {
      errors.value = [...errors.value, message];
      return;
    }
    // 启动完成后：错误弹 SnackBar（红底），不打断正常使用
    final ctx = navigatorKey.currentState?.context;
    if (ctx != null) {
      ScaffoldMessenger.maybeOf(ctx)?.hideCurrentSnackBar();
      ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(
        SnackBar(
          content: Text(
            message.length > 160 ? '${message.substring(0, 160)}…' : message,
          ),
          backgroundColor: const Color(0xFFB3402A),
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  static bool get hasErrors => errors.value.isNotEmpty;
}

void main() {
  runZonedGuarded(() {
    WidgetsFlutterBinding.ensureInitialized();
    // 任何 widget 构建错误：不再渲染默认灰盒子，直接把错误文字显示出来
    ErrorWidget.builder = (FlutterErrorDetails details) {
      StartupDiagnostics.report(details.toString());
      return _StartupErrorPage(
        title: '界面渲染错误',
        message: details.toString(),
      );
    };
    FlutterError.onError = (FlutterErrorDetails details) {
      StartupDiagnostics.report(details.toString());
      FlutterError.presentError(details);
    };
    runApp(const _BootstrapApp());
  }, (Object error, StackTrace stack) {
    // 未被 Flutter 捕获的异步错误
    final message = error is FlutterErrorDetails
        ? error.exceptionAsString()
        : error.toString();
    StartupDiagnostics.report('$message\n$stack');
  });
}

/// 错误详情展示页（诊断用）
class _StartupErrorPage extends StatelessWidget {
  final String title;
  final String message;

  const _StartupErrorPage({required this.title, required this.message});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFFFF3E0),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      color: Colors.deepOrange, size: 28),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(title,
                        style: const TextStyle(
                            fontSize: 18, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text('请截图此页面反馈（这是临时诊断信息）',
                  style: TextStyle(fontSize: 12, color: Colors.black54)),
              const Divider(height: 24),
              Expanded(
                child: SingleChildScrollView(
                  child: SelectableText(
                    message.length > 4000
                        ? '${message.substring(0, 4000)}…'
                        : message,
                    style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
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
  Widget build(BuildContext context) {
    // 启动过程中出现过错误（含异步错误）时，直接显示错误详情页而非灰屏/卡加载
    return ValueListenableBuilder<List<String>>(
      valueListenable: StartupDiagnostics.errors,
      builder: (context, errs, child) {
        if (errs.isNotEmpty && StartupDiagnostics.startupPhase) {
          return _StartupErrorPage(
            title: '启动出错（共 ${errs.length} 条）',
            message: errs.join('\n\n──────────\n\n'),
          );
        }
        return child ?? const SizedBox.shrink();
      },
      child: const _BootFlow(),
    );
  }
}

/// 全局共用 MaterialApp 参数（加载页 / 配置页 / 主应用三阶段主题一致）
ThemeData _appTheme(Brightness brightness) => ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: Colors.blue,
        brightness: brightness,
      ),
      useMaterial3: true,
    );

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

  /// 启动失败收口：结束加载、清掉诊断错误、落到「连接失败」页。
  ///
  /// 顺序不能调换：必须在清空 [StartupDiagnostics.errors] **之前**取摘要，
  /// 否则失败页只剩一句笼统提示，用户无法自查（M8）。
  void _failBoot(String msg, {bool authError = false}) {
    if (!_loading) return; // 幂等：看门狗与外层 catch 可能先后触发
    _watchdog?.cancel();
    final errs = StartupDiagnostics.errors.value;
    final brief = errs.isEmpty
        ? null
        : (errs.first.length > 120
            ? '${errs.first.substring(0, 120)}…'
            : errs.first);
    // 先关掉全屏诊断接管（否则错误页会被诊断页覆盖，P4），再清空列表
    StartupDiagnostics.startupPhase = false;
    StartupDiagnostics.errors.value = <String>[];
    if (!mounted) return;
    setState(() {
      _loading = false;
      _app = null;
      _bootError = brief == null ? msg : '$msg\n\n$brief';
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
      StartupDiagnostics.report('读取配置失败: $e');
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
      _failBoot(
        e is TimeoutException ? '启动超时（20 秒未完成）' : '$e',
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
    final categoryProvider = CategoryProvider(api);
    final tagProvider = TagProvider(api);
    final settingsProvider = SettingsProvider();
    final notificationProvider = NotificationProvider(api);
    final aiProviderProvider = AiProviderProvider(prefsStore);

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
      ]);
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

    return NestBackApp(
      api: api,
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
    );
  }

  @override
  Widget build(BuildContext context) {
    // 启动阶段结束（加载页消失）后，错误只走 SnackBar，不再全屏接管
    if (!_loading && StartupDiagnostics.startupPhase) {
      StartupDiagnostics.startupPhase = false;
    }
    if (_loading) {
      // 阶段一：加载页（独立 MaterialApp，进入下一阶段时整个换掉）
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
        home: Scaffold(
          backgroundColor: Colors.white,
          body: Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // 启动页主视觉（万物至简，生活 Tidy）
                Flexible(
                  child: Image.asset(
                    'assets/splash_welcome.jpg',
                    fit: BoxFit.contain,
                  ),
                ),
                const SizedBox(height: 40),
                const SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
                if (_stage.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(_stage,
                      style: const TextStyle(
                          fontSize: 13, color: Colors.black54)),
                ],
                const SizedBox(height: 60),
              ],
            ),
          ),
        ),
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
      // key 保证配置完成后重建 provider 树
      return KeyedSubtree(
        key: ValueKey(DateTime.now().microsecondsSinceEpoch),
        child: _app!,
      );
    }
    // 阶段二：服务器配置页。
    // 关键：ServerSettingsPage 的 initState 会 context.read<ServerSettingsProvider>()，
    // 这里必须显式提供，否则首次启动（未配置服务器）必然 ProviderNotFoundException。
    // 登录成功后 onConfigured → _bootstrap 切到阶段三。
    final sp = _serverProvider;
    if (sp == null) {
      return const Material(
        color: Colors.white,
        child: Center(child: CircularProgressIndicator()),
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
        home: ServerSettingsPage(onConfigured: _bootstrap),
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
      ],
      child: _AuthGate(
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
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.blue,
              brightness: Brightness.light,
            ),
            useMaterial3: true,
          ),
          darkTheme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.blue,
              brightness: Brightness.dark,
            ),
            useMaterial3: true,
          ),
          themeMode: ThemeMode.system,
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

  const _AuthGate({required this.child});

  @override
  State<_AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<_AuthGate> {
  @override
  void initState() {
    super.initState();
    ApiClient.instance.onUnauthorized.addListener(_onUnauthorized);
  }

  @override
  void dispose() {
    ApiClient.instance.onUnauthorized.removeListener(_onUnauthorized);
    super.dispose();
  }

  void _onUnauthorized(int count) {
    navigatorKey.currentState?.pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (context) => ServerSettingsPage(
          onConfigured: () {
            // 重新登录成功后回首页（业务数据会在下次进入时由 provider 重新加载）
            navigatorKey.currentState?.popUntil((route) => route.isFirst);
          },
        ),
      ),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
