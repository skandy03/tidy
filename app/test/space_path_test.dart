// v1.13.14 第 3 项（P1，§3-A / §3-E.4）：空间层级路径公共实现。
//
// 旧代码在 app/lib 里散着 5 份父链回溯，其中 3 份没有环路守卫、1 份 orElse 回退自身
// 会原地打转——父链成环即死循环。现收敛到 utils/space_path.dart：visited 环守卫 +
// 深度上限截断 + 父级缺失尽力展示。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:tidy/models/models.dart';
import 'package:tidy/utils/space_path.dart';

Space _sp(String id, String name, {String? parent}) => Space(
      id: id,
      houseId: 'h1',
      name: name,
      parentId: parent,
      type: 'room',
      createdAt: DateTime(2026, 12, 20),
      updatedAt: DateTime(2026, 12, 20),
    );

void main() {
  test('正常父链：自顶向下拼接', () {
    final nodes = [
      _sp('a', '客厅'),
      _sp('b', '储物间', parent: 'a'),
      _sp('c', '箱A', parent: 'b'),
    ];
    expect(formatSpacePath(nodes, 'c'), '客厅 > 储物间 > 箱A');
    expect(formatSpacePath(nodes, 'c', separator: ' - '), '客厅 - 储物间 - 箱A');
    expect(spacePathParts(nodes, 'c'), ['客厅', '储物间', '箱A']);
  });

  test('父链成环不死循环（A↔B 环）', () {
    final nodes = [
      _sp('a', '甲', parent: 'b'),
      _sp('b', '乙', parent: 'a'),
    ];
    // 旧实现在这里会死循环；新实现停在已访问处，且只各出现一次
    final path = formatSpacePath(nodes, 'a');
    expect(path, '乙 > 甲');
    final parts = spacePathParts(nodes, 'a');
    expect(parts.toSet().length, parts.length, reason: '环上节点不得重复出现');
  });

  test('自环（parent 指向自己）不死循环', () {
    final nodes = [_sp('a', '自环', parent: 'a')];
    expect(formatSpacePath(nodes, 'a'), '自环');
  });

  test('超过 maxDepth 层以 … 前缀截断', () {
    final nodes = <Space>[_sp('n0', '层0')];
    for (var i = 1; i <= 12; i++) {
      nodes.add(_sp('n$i', '层$i', parent: 'n${i - 1}'));
    }
    final parts = spacePathParts(nodes, 'n12', maxDepth: 5);
    expect(parts.first, '…');
    expect(parts.length, 6); // … + 5 层
    expect(parts.last, '层12');
    // 默认 8 层
    final full = spacePathParts(nodes, 'n12');
    expect(full.first, '…');
    expect(full.length, 9);
  });

  test('父级缺失：尽力展示已有链', () {
    final nodes = [_sp('a', '孤儿', parent: 'missing')];
    expect(formatSpacePath(nodes, 'a'), '孤儿');
    expect(formatSpacePath(nodes, null), '');
    expect(formatSpacePath(nodes, ''), '');
    expect(formatSpacePath(nodes, 'not-found'), '');
  });

  test('特殊空间过滤（待整理/垃圾桶/回收站）与选择器口径', () {
    final src = File('lib/providers/space_provider.dart').readAsStringSync();
    expect(src, contains('s.type != \'pending\''));
    expect(src, contains('s.type != \'trash\''));
    expect(src, contains('s.type != \'recycle\''));

    // 5 份旧实现已全部收敛到公共函数
    final homeTab = File('lib/pages/home/home_tab.dart').readAsStringSync();
    expect(homeTab, contains('formatSpacePath(all, space.id)'));
    expect(homeTab, isNot(contains('guard++ < 8')));
    final expired = File('lib/pages/home/expired_items_page.dart').readAsStringSync();
    expect(expired, contains('formatSpacePath(spaceProvider.spaces, space.id'));
    final feedback = File('lib/widgets/batch_feedback.dart').readAsStringSync();
    expect(feedback, contains('formatSpacePath(spaceProvider.spaces, space.id'));
    final provider = File('lib/providers/space_provider.dart').readAsStringSync();
    expect(provider, contains('formatSpacePath(_spaces, id, separator: \' - \')'));
  });

  test('选择器：搜索框 + 路径副标题 + visited 环守卫', () {
    final src = File('lib/widgets/space_target_selector.dart').readAsStringSync();
    expect(src, contains("hintText: '搜索空间名称或路径'"));
    expect(src, contains('_buildSearchHits'));
    expect(src, contains('_pathLabel(space)'));
    expect(src, contains('seen.contains(space.id)'));
    expect(src, contains('spacePathParts'));
  });

  test('盘点分派选择器按 D2 过滤特殊空间', () {
    final src = File('lib/pages/inventory/inventory_list_page.dart').readAsStringSync();
    expect(src, contains('getAllSpacesExceptSpecial(houseId)'));
    expect(src, isNot(contains('final spaces = context.read<SpaceProvider>().spaces;')));
    expect(src, contains('盘点分派不允许特殊空间'));
  });
}
