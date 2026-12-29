// v1.13.15 批次 2/3 回归守卫：纯静态/纯函数断言（不依赖 Flutter binding 的部分）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String rel) => File(rel).readAsStringSync();

void main() {
  group('G5 面包屑环守卫（静态）', () {
    final src = _read('lib/providers/space_provider.dart');
    test('_updateBreadcrumb 不再用 orElse: () => space! 原地打转', () {
      expect(src, isNot(contains('orElse: () => space!')));
      expect(src, contains('final visited = <String>{};'));
      expect(src, contains('if (!visited.add(space.id)) break;'));
    });
  });

  group('G3 属性选项更新不回退首项', () {
    final src = _read('lib/providers/attribute_provider.dart');
    test('不再用 orElse: () => _attributes.first 兜底', () {
      expect(src, isNot(contains('orElse: () => _attributes.first')));
    });
    test('未命中按 indexWhere==-1 直接返回', () {
      expect(src, contains('final idx = _attributes.indexWhere((a) => a.id == attributeId);'));
      expect(src, contains('if (idx == -1) return;'));
      expect(src, contains('final attr = _attributes[idx];'));
    });
  });
}
