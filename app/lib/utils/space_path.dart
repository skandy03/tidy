import '../models/models.dart';

/// 空间层级路径的唯一实现（v1.13.14 第 3 项）。
///
/// 此前 app/lib 里散着 5 份各自回溯父链的实现：
/// - `expired_items_page._getSpacePath`、`home_tab._getSpacePath`、`batch_feedback.spacePath`
///   三份**没有环路守卫**，父链成环（脏数据/并发改父级）会直接死循环；
/// - `SpaceProvider.getSpacePath` 的 `orElse: () => current!` 在父级缺失时原地打转，同样死循环；
/// - `home_tab._spacePathFor` 只有 `guard < 8` 的计数，环上会重复同一段名字。
///
/// 这里收敛为一份带 `visited` 环守卫 + 深度上限的公共实现：成环停在已访问处，
/// 超过 [maxDepth] 层以 `…` 前缀截断，父级缺失则尽力展示已有链。
String formatSpacePath(
  List<Space> nodes,
  String? spaceId, {
  String separator = ' > ',
  int maxDepth = 8,
}) {
  final parts = spacePathParts(nodes, spaceId, maxDepth: maxDepth);
  return parts.join(separator);
}

/// 同 [formatSpacePath]，但返回自顶向下的分段（便于 UI 逐段渲染/截断）。
List<String> spacePathParts(
  List<Space> nodes,
  String? spaceId, {
  int maxDepth = 8,
}) {
  if (spaceId == null || spaceId.isEmpty) return const [];
  final byId = <String, Space>{for (final s in nodes) s.id: s};
  final parts = <String>[];
  final visited = <String>{};
  Space? current = byId[spaceId];
  var truncated = false;
  while (current != null) {
    if (!visited.add(current.id)) break; // 环：停在已访问处，绝不死循环
    if (parts.length >= maxDepth) {
      truncated = true;
      break;
    }
    parts.insert(0, current.name);
    final pid = current.parentId;
    current = (pid == null || pid.isEmpty) ? null : byId[pid];
  }
  if (truncated) parts.insert(0, '…');
  return parts;
}
