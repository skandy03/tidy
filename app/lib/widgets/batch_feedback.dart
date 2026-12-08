import '../models/models.dart';
import '../providers/space_provider.dart';

/// U3 批量操作如实反馈：按实际完成数汇报；用户中途取消时明确标注，
/// 不再用选中总数谎报完成数。
String batchResultMessage({
  required String actionLabel,
  required int ok,
  required int failed,
  required bool cancelled,
}) {
  final msg = StringBuffer('$actionLabel $ok 个物品');
  if (failed > 0) msg.write('，$failed 个失败');
  if (cancelled) msg.write('（已取消剩余部分）');
  return msg.toString();
}

/// U2 危险确认弹窗列出具名目标（同 home_tab 样板）：最多列 5 件
/// （名称 + 位置路径），超出报总数，让用户明确知道要删的是什么。
String formatDeleteTargets(List<Item> items, SpaceProvider spaceProvider) {
  String spacePath(Space space) {
    final path = <String>[space.name];
    var parentId = space.parentId;
    while (parentId != null) {
      final parent = spaceProvider.spaces.firstWhere(
        (s) => s.id == parentId,
        orElse: () => Space(
          id: '',
          houseId: space.houseId,
          name: '',
          type: 'room',
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );
      if (parent.name.isEmpty) break;
      path.insert(0, parent.name);
      parentId = parent.parentId;
    }
    return path.join(' - ');
  }

  final lines = <String>[];
  for (final item in items.take(5)) {
    final space = spaceProvider.spaces.firstWhere(
      (s) => s.id == item.spaceId,
      orElse: () => Space(
        id: '',
        houseId: item.houseId,
        name: '未知位置',
        type: 'room',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    );
    lines.add('· ${item.name} · ${spacePath(space)}');
  }
  if (items.length > 5) lines.add('· 等共 ${items.length} 件');
  return lines.join('\n');
}
