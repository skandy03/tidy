import 'package:flutter/material.dart';

/// 二分诊断入口：与简物完全相同的工程（插件/资源/Manifest），
/// 仅把 UI 换成最小计数器，用于区分「插件/原生/资源层」与「Dart 启动代码」。
void main() {
  runApp(const MinApp());
}

class MinApp extends StatelessWidget {
  const MinApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(title: const Text('Tidy Min')),
        body: const Center(child: Counter()),
      ),
    );
  }
}

class Counter extends StatefulWidget {
  const Counter({super.key});

  @override
  State<Counter> createState() => _CounterState();
}

class _CounterState extends State<Counter> {
  int _n = 0;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text('$_n', style: const TextStyle(fontSize: 40)),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () => setState(() => _n++),
          child: const Icon(Icons.add),
        ),
      ],
    );
  }
}
