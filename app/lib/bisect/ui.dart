import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

/// 阶段A：完全复刻简物 main() 的诊断安装 + MaterialApp 配置
/// （中文本地化 + zh_CN + M3 主题），仅 home 换成计数器。
/// 卡启动图 → 问题在本地化/主题/MaterialApp 层；显示计数页 → 此层无辜。

class StartupDiagnostics {
  static final ValueNotifier<List<String>> errors = ValueNotifier<List<String>>([]);
  static void report(String message) {
    errors.value = [...errors.value, message];
  }
}

void main() {
  runZonedGuarded(() {
    WidgetsFlutterBinding.ensureInitialized();
    ErrorWidget.builder = (FlutterErrorDetails details) {
      StartupDiagnostics.report(details.toString());
      return _ErrPage(details.toString());
    };
    FlutterError.onError = (FlutterErrorDetails details) {
      StartupDiagnostics.report(details.toString());
      FlutterError.presentError(details);
    };
    runApp(const _App());
  }, (Object error, StackTrace stack) {
    StartupDiagnostics.report('$error\n$stack');
  });
}

class _ErrPage extends StatelessWidget {
  final String msg;
  const _ErrPage(this.msg);
  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFFFF3E0),
      child: SafeArea(child: SingleChildScrollView(child: SelectableText(msg))),
    );
  }
}

class _App extends StatelessWidget {
  const _App();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<String>>(
      valueListenable: StartupDiagnostics.errors,
      builder: (context, errs, child) {
        if (errs.isNotEmpty) {
          return _ErrPage(errs.join('\n\n---\n\n'));
        }
        return child!;
      },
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
        home: const CounterPage(),
      ),
    );
  }
}

class CounterPage extends StatefulWidget {
  const CounterPage({super.key});

  @override
  State<CounterPage> createState() => _CounterPageState();
}

class _CounterPageState extends State<CounterPage> {
  int _n = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Tidy UI')),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('$_n', style: const TextStyle(fontSize: 40)),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => setState(() => _n++),
              child: const Icon(Icons.add),
            ),
          ],
        ),
      ),
    );
  }
}
