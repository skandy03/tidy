// v1.14.2 G7：防止错误提示回退到不存在的「服务器设置」入口。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/theme/app_text.dart';

Directory _libRoot() {
  var root = Directory.current;
  while (!File('${root.path}${Platform.pathSeparator}lib'
      '${Platform.pathSeparator}theme${Platform.pathSeparator}data_palette.dart')
      .existsSync()) {
    final parent = root.parent;
    if (parent.path == root.path) fail('未找到 app/lib');
    root = parent;
  }
  return Directory('${root.path}${Platform.pathSeparator}lib');
}

void main() {
  test('AppCopy 指向真实入口名「服务器连接」', () {
    expect(AppCopy.serverConnectionEntry, '服务器连接');
    expect(AppCopy.serverConnectionHint, contains('我的 → 服务器连接'));
    expect(AppCopy.serverConnectionHint, isNot(contains('服务器设置')));
  });

  test('app/lib 用户可见文案不再出现「服务器设置」', () {
    final lib = _libRoot();
    final hits = <String>[];
    for (final f in lib.listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final lines = f.readAsStringSync().split('\n');
      for (var i = 0; i < lines.length; i++) {
        final trimmed = lines[i].trim();
        if (trimmed.startsWith('//') || trimmed.startsWith('*')) continue;
        if (trimmed.contains('服务器设置')) hits.add('${f.path}:${i + 1}');
      }
    }
    expect(hits, isEmpty,
        reason: '以下仍有「服务器设置」用户可见文案：\n${hits.join('\n')}');
  });
}
