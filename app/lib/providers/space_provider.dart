import 'package:flutter/foundation.dart';
import '../api/api_client.dart';
import '../api/spaces_api.dart';
import '../models/models.dart';
import '../utils/space_path.dart';

class SpaceProvider extends ChangeNotifier {
  final ApiClient _api;
  late final SpacesApi _spacesApi;
  List<Space> _spaces = [];
  List<Space> _currentSpaces = [];
  Space? _currentSpace;
  List<Space> _breadcrumb = [];
  // v1.13.7 第 8 项：家庭切换代次保护
  int _generation = 0;
  String? _loadedHouseId;
  int get loadGeneration => _generation;
  String? get loadedHouseId => _loadedHouseId;

  SpaceProvider(this._api) {
    _spacesApi = SpacesApi(_api);
  }

  List<Space> get spaces => _spaces;
  List<Space> get currentSpaces => _currentSpaces;
  Space? get currentSpace => _currentSpace;
  List<Space> get breadcrumb => _breadcrumb;

  /// 排序函数：优先按 position 排序，position 为 null 的按 createdAt 排序
  int _sortSpaces(Space a, Space b) {
    // 如果两个都有 position，按 position 排序
    if (a.position != null && b.position != null) {
      final pa = int.tryParse(a.position!);
      final pb = int.tryParse(b.position!);
      if (pa != null && pb != null) return pa.compareTo(pb);
      // 脏数据（非数值 position）退回字符串比较，保持 comparator 一致性
      return a.position!.compareTo(b.position!);
    }
    // 如果只有一个有 position，有 position 的排前面
    if (a.position != null) return -1;
    if (b.position != null) return 1;
    // 都没有 position，按 createdAt 排序
    return a.createdAt.compareTo(b.createdAt);
  }

  Future<void> loadSpaces(String houseId) async {
    final gen = ++_generation;
    _loadedHouseId = houseId;
    final spaces = await _spacesApi.list(houseId: houseId);
    // v1.13.7 第 8 项：await 后校验代次，旧家庭响应晚到不得覆盖新家庭
    if (gen != _generation || houseId != _loadedHouseId) return;
    _spaces = spaces;
    // 按 position/createdAt 排序
    _spaces.sort(_sortSpaces);

    _currentSpace = null;
    _breadcrumb = [];
    _currentSpaces = _spaces
        .where((s) =>
            s.houseId == houseId &&
            s.parentId == null &&
            s.type != 'pending' &&
            s.type != 'trash' &&
            s.type != 'recycle')
        .toList();
    _currentSpaces.sort(_sortSpaces);
    notifyListeners();
  }

  /// v1.15.0 A3（G12）：切换服务器档案时清掉旧服务器的空间缓存。
  void resetForServerSwitch() {
    _generation++;
    _loadedHouseId = null;
    _spaces = [];
    _currentSpaces = [];
    _currentSpace = null;
    _breadcrumb = [];
    notifyListeners();
  }

  Future<void> loadCurrentLevel(String houseId, {String? parentId}) async {
    if (parentId == null) {
      _currentSpace = null;
      _breadcrumb = [];
      _currentSpaces = _spaces
          .where((s) =>
              s.houseId == houseId &&
              s.parentId == null &&
              s.type != 'pending' &&
              s.type != 'trash' &&
              s.type != 'recycle')
          .toList();
      _currentSpaces.sort(_sortSpaces);
    } else {
      _currentSpace = _spaces.firstWhere((s) => s.id == parentId);
      _updateBreadcrumb(houseId);
      _currentSpaces = _spaces.where((s) => s.parentId == parentId).toList();
      _currentSpaces.sort(_sortSpaces);
    }
    notifyListeners();
  }

  /// 扫码 deep link：聚焦指定空间（须已加载其所属家庭的 spaces）。
  /// 返回 false 表示当前未加载该空间（他家庭/已删除）。
  Future<bool> focusSpace(String spaceId) async {
    final idx = _spaces.indexWhere((s) => s.id == spaceId);
    if (idx == -1) return false;
    final space = _spaces[idx];
    await loadCurrentLevel(space.houseId, parentId: spaceId);
    return true;
  }

  void _updateBreadcrumb(String houseId) {
    _breadcrumb = [];
    Space? space = _currentSpace;
    // v1.13.15 G5：父链成环或父级缺失时必须终止（旧实现 orElse 回退自身
    // 会原地打转死循环/OOM）；环上节点不重复出现。
    final visited = <String>{};
    while (space != null) {
      if (!visited.add(space.id)) break;
      _breadcrumb.insert(0, space);
      final parentId = space.parentId;
      if (parentId == null) break;
      Space? parent;
      for (final s in _spaces) {
        if (s.id == parentId) {
          parent = s;
          break;
        }
      }
      if (parent == null) break;
      space = parent;
    }
  }

  Future<void> addSpace({
    required String houseId,
    required String name,
    String? parentId,
    String? icon,
    String? imagePath,
    String? defaultCategoryId,
  }) async {
    // 计算新空间的 position：当前层级最大 position + 1
    final siblings = parentId == null
        ? _spaces.where((s) =>
            s.houseId == houseId &&
            s.parentId == null &&
            s.type != 'pending' &&
            s.type != 'trash' &&
            s.type != 'recycle').toList()
        : _spaces.where((s) => s.parentId == parentId).toList();

    String? position;
    if (siblings.isEmpty) {
      position = '0';
    } else {
      final maxPosition = siblings
          .map((s) => int.tryParse(s.position ?? '0') ?? 0)
          .reduce((a, b) => a > b ? a : b);
      position = '${maxPosition + 1}';
    }

    await _spacesApi.create(
      houseId: houseId,
      name: name,
      icon: icon,
      imageFile: imagePath,
      parentId: parentId,
      type: parentId == null ? 'room' : 'container',
      position: position,
      defaultCategoryId: defaultCategoryId,
    );
    await loadSpaces(houseId);
    await loadCurrentLevel(houseId, parentId: parentId);
  }

  Future<void> updateSpace(Space space, {
    String? newName,
    String? newIcon,
    String? newImagePath,
    String? defaultCategoryId,
  }) async {
    await _spacesApi.update(
      space.id,
      houseId: space.houseId,
      name: newName ?? space.name,
      icon: newIcon ?? space.icon,
      // 由调用方传入最终值：保留旧封面传旧值，删除传 null。
      // 这里不能用 ?? space.imagePath，否则删除封面不生效。
      imageFile: newImagePath,
      parentId: space.parentId,
      type: space.type,
      position: space.position,
      defaultCategoryId: defaultCategoryId ?? space.defaultCategoryId,
      // v1.12.0 D：透传搬家箱双字段，避免全字段覆盖清掉标记
      isBox: space.isBox,
      boxNo: space.boxNo,
    );
    await loadSpaces(space.houseId);
    await loadCurrentLevel(space.houseId, parentId: space.parentId);
  }

  /// v1.12.0 D：标记 / 取消搬家箱。取消标记只置 is_box=false，box_no 保留。
  Future<void> setBoxFlag(Space space, {required bool isBox}) async {
    await _spacesApi.update(
      space.id,
      houseId: space.houseId,
      name: space.name,
      icon: space.icon,
      imageFile: space.imagePath,
      parentId: space.parentId,
      type: space.type,
      position: space.position,
      defaultCategoryId: space.defaultCategoryId,
      isBox: isBox,
      boxNo: space.boxNo,
    );
    await loadSpaces(space.houseId);
    await loadCurrentLevel(space.houseId, parentId: space.parentId);
  }

  /// v1.12.0 D-2：生成（或取回已有）搬家箱号；服务端幂等。
  Future<String> generateBoxNo(Space space) async {
    final code = await _spacesApi.genBoxNo(space.id);
    await loadSpaces(space.houseId);
    await loadCurrentLevel(space.houseId, parentId: space.parentId);
    return code;
  }

  Future<void> deleteSpace(Space space) async {
    // 服务端级联删除后代空间，物品移入回收站
    await _spacesApi.delete(space.id);
    await loadSpaces(space.houseId);
    await loadCurrentLevel(space.houseId, parentId: space.parentId);
  }

  List<Space> getChildSpaces(String parentId) {
    final children = _spaces.where((s) => s.parentId == parentId).toList();
    children.sort(_sortSpaces);
    return children;
  }

  List<Item> getItemsInSpace(List<Item> allItems, String spaceId) {
    return allItems.where((item) => item.spaceId == spaceId).toList();
  }

  Space? getPendingSpace(String houseId) {
    try {
      return _spaces.firstWhere(
        (s) => s.houseId == houseId && s.type == 'pending',
      );
    } catch (e) {
      return null;
    }
  }

  Space? getTrashSpace(String houseId) {
    try {
      return _spaces.firstWhere(
        (s) => s.houseId == houseId && s.type == 'trash',
      );
    } catch (e) {
      return null;
    }
  }

  Space? getRecycleBinSpace(String houseId) {
    try {
      return _spaces.firstWhere(
        (s) => s.houseId == houseId && s.type == 'recycle',
      );
    } catch (e) {
      return null;
    }
  }

  bool isSpecialSpace(dynamic space) {
    final type = space.type as String?;
    return type == 'pending' || type == 'trash' || type == 'recycle';
  }

  Future<void> moveSpace(String spaceId, String? newParentId) async {
    final space = _spaces.firstWhere((s) => s.id == spaceId);

    // 计算新位置的 position
    final siblings = newParentId == null
        ? _spaces.where((s) =>
            s.houseId == space.houseId &&
            s.parentId == null &&
            s.type != 'pending' &&
            s.type != 'trash' &&
            s.type != 'recycle').toList()
        : _spaces.where((s) => s.parentId == newParentId).toList();

    final maxPosition = siblings.isEmpty
        ? 0
        : siblings
            .map((s) => int.tryParse(s.position ?? '0') ?? 0)
            .reduce((a, b) => a > b ? a : b);

    await _spacesApi.update(
      spaceId,
      houseId: space.houseId,
      name: space.name,
      icon: space.icon,
      imageFile: space.imagePath, // 移动时保留封面，避免被全字段覆盖清空
      parentId: newParentId,
      type: space.type,
      position: '${maxPosition + 1}',
      defaultCategoryId: space.defaultCategoryId,
      isBox: space.isBox,
      boxNo: space.boxNo,
    );
    await loadSpaces(space.houseId);
    await loadCurrentLevel(space.houseId, parentId: space.parentId);
  }

  /// H2 空间（含整棵子树）跨家庭转移：服务端 move-house 整树改写 house_id，
  /// 返回 (迁移空间数, 迁移物品数, 重置短码数)；旧家庭与目标家庭的空间列表都刷新。
  Future<(int, int, int)> moveHouseToHouse(String spaceId, String targetHouseId) async {
    final space = _spaces.firstWhere((s) => s.id == spaceId);
    final stats = await _spacesApi.moveHouse(spaceId, targetHouseId);
    // 后加载目标家庭：_spaces 最终与当前浏览家庭一致
    await loadSpaces(space.houseId);
    await loadSpaces(targetHouseId);
    return stats;
  }

  /// H2 确认弹层统计用：收集 spaceId 的全部后代空间 id（含自身），
  /// 仅在已加载的空间列表内递归（特殊空间不参与跨家庭转移）。
  List<String> collectSubtreeIds(String spaceId) {
    final result = <String>[spaceId];
    var frontier = <String>[spaceId];
    while (frontier.isNotEmpty) {
      final next = <String>[];
      for (final pid in frontier) {
        for (final child in _spaces.where((s) => s.parentId == pid)) {
          if (!result.contains(child.id)) {
            result.add(child.id);
            next.add(child.id);
          }
        }
      }
      frontier = next;
    }
    return result;
  }

  List<Space> getAllSpacesExceptSpecial(String houseId) {
    return _spaces.where((s) =>
      s.houseId == houseId &&
      s.type != 'pending' &&
      s.type != 'trash' &&
      s.type != 'recycle'
    ).toList();
  }

  String getSpacePath(Space space, {bool includeSelf = false}) {
    // v1.13.14 第 3 项：收敛到公共实现（带 visited 环守卫 + 深度截断）。
    // 旧实现在父级缺失时 orElse 回退自身会原地打转（死循环）。
    final id = includeSelf ? space.id : (space.parentId ?? '');
    return formatSpacePath(_spaces, id, separator: ' - ');
  }

  Space? getSpaceById(String? spaceId) {
    if (spaceId == null) return null;
    try {
      return _spaces.firstWhere((s) => s.id == spaceId);
    } catch (e) {
      return null;
    }
  }

  /// 更新空间排序顺序
  Future<void> reorderSpaces(String houseId, String? parentId, int oldIndex, int newIndex) async {
    // 获取当前层级的空间列表
    final currentLevelSpaces = parentId == null
        ? _spaces.where((s) =>
            s.houseId == houseId &&
            s.parentId == null &&
            s.type != 'pending' &&
            s.type != 'trash' &&
            s.type != 'recycle').toList()
        : _spaces.where((s) => s.parentId == parentId).toList();

    // 确保按 position 排序，与 UI 显示的顺序一致
    currentLevelSpaces.sort(_sortSpaces);

    if (oldIndex < 0 || oldIndex >= currentLevelSpaces.length ||
        newIndex < 0 || newIndex >= currentLevelSpaces.length) {
      return;
    }

    // 重新排序
    final item = currentLevelSpaces.removeAt(oldIndex);
    currentLevelSpaces.insert(newIndex, item);

    // 更新服务端 position 字段
    for (int i = 0; i < currentLevelSpaces.length; i++) {
      final space = currentLevelSpaces[i];
      await _spacesApi.update(
        space.id,
        houseId: space.houseId,
        name: space.name,
        icon: space.icon,
        imageFile: space.imagePath, // 排序时保留封面，避免被全字段覆盖清空
        parentId: space.parentId,
        type: space.type,
        position: '$i',
        defaultCategoryId: space.defaultCategoryId,
        isBox: space.isBox,
        boxNo: space.boxNo,
      );
    }

    // 重新加载
    await loadSpaces(houseId);
    if (parentId != null) {
      await loadCurrentLevel(houseId, parentId: parentId);
    }
  }
}
