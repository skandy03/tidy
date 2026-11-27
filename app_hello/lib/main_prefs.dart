import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 模拟 tidy 的启动路径：先读 SharedPreferences 再 runApp
  final prefs = await SharedPreferences.getInstance();
  final saved = prefs.getString('hello_test_key') ?? '(空)';
  runApp(HelloApp(saved: saved));
}

class HelloApp extends StatelessWidget {
  final String saved;
  const HelloApp({super.key, required this.saved});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Hello Prefs',
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal)),
      home: HelloPage(saved: saved),
    );
  }
}

class HelloPage extends StatefulWidget {
  final String saved;
  const HelloPage({super.key, required this.saved});

  @override
  State<HelloPage> createState() => _HelloPageState();
}

class _HelloPageState extends State<HelloPage> {
  int _taps = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Hello Prefs')),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text('如果你能看到这行字，说明 SharedPreferences 正常'),
            const SizedBox(height: 12),
            Text('prefs 内容: ${widget.saved}'),
            const SizedBox(height: 12),
            Text('点击次数: $_taps',
                style: Theme.of(context).textTheme.headlineMedium),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => setState(() => _taps++),
        child: const Icon(Icons.add),
      ),
    );
  }
}
