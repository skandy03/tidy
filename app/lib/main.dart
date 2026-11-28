import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
import 'pages/home_page.dart';
import 'pages/home/expired_items_page.dart';
import 'pages/notification/notification_page.dart';
import 'pages/profile/server_settings_page.dart';
import 'utils/app_info.dart';
import 'utils/version_checker.dart';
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
    StartupDiagnostics.report('$error\n$stack');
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _bootstrap();
    });
    // 看门狗：启动 20 秒仍未完成，把卡点显示到屏幕上（而不是永远转圈）
    _watchdog = Timer(const Duration(seconds: 20), () {
      if (mounted && _loading) {
        StartupDiagnostics.report(
            '启动看门狗：20 秒仍未完成，卡在阶段「$_stage」');
      }
    });
  }

  @override
  void dispose() {
    _watchdog?.cancel();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _app = null;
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
      StartupDiagnostics.report('读取配置失败: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
      });
      return;
    }

    // 未配置服务器或无 token：显示服务器配置页
    if (!serverProvider.isConfigured) {
      if (!mounted) return;
      setState(() {
        _loading = false;
      });
      return;
    }

    final app = await _buildApp(api, prefsStore, serverProvider);
    if (!mounted) return;
    setState(() {
      _app = app;
      _loading = false;
    });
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
      houseProvider.init().timeout(const Duration(seconds: 30)),
      settingsProvider.init().timeout(const Duration(seconds: 5)),
      aiProviderProvider.init().timeout(const Duration(seconds: 5)),
      AppInfo.init().timeout(const Duration(seconds: 5)),
      NotificationService().init().timeout(const Duration(seconds: 5)),
      Future.delayed(const Duration(milliseconds: 500)),
    ]);

    if (houseProvider.currentHouse != null) {
      final houseId = houseProvider.currentHouse!.id;
      await Future.wait([
        attributeProvider.loadAttributes().timeout(const Duration(seconds: 30)),
        spaceProvider.loadSpaces(houseId).timeout(const Duration(seconds: 30)),
        itemProvider.loadItems(houseId).timeout(const Duration(seconds: 30)),
        categoryProvider.loadCategories().timeout(const Duration(seconds: 30)),
        tagProvider.loadTags().timeout(const Duration(seconds: 30)),
        notificationProvider.loadNotifications().timeout(const Duration(seconds: 30)),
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
      await NotificationService()
          .checkAndSendImmediateReminders(api, settingsProvider);
      await NotificationService()
          .checkAndScheduleExpireReminders(api, settingsProvider);
      await _checkWeeklyUpdate(notificationProvider);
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
          backgroundColor: const Color(0xFFF7F8FA),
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

Future<void> _checkWeeklyUpdate(NotificationProvider notificationProvider) async {
  try {
    final now = DateTime.now();
    if (now.weekday != DateTime.monday && now.weekday != DateTime.friday) return;

    final todayStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final prefs = await SharedPreferences.getInstance();
    final lastCheck = prefs.getString('last_update_check_date');
    if (lastCheck == todayStr) return;

    final result = await VersionChecker.checkForUpdate(AppInfo.version).timeout(const Duration(seconds: 5));
    if (result.hasUpdate) {
      await notificationProvider.addNotification(
        title: '发现新版本 ${result.latestVersion}',
        body: '当前版本 ${result.currentVersion}，可前往“我的 → 关于”查看更新',
        type: 'update',
      );
    }

    await prefs.setString('last_update_check_date', todayStr);
  } catch (e) {
    debugPrint('Weekly update check error: $e');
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
