// v1.9.12 P1-b：空间导航与增删改弹窗。
// part of space_tab.dart（同一 library）；方法体逐行原样搬移，逻辑零变化。
part of '../space_tab.dart';

mixin SpaceDialogs on State<SpaceTab> {
  // ==== 宿主 State 私有字段（同库字段满足抽象声明）====
  // ==== 跨分节 / 宿主方法（ignore unused）====
  // ignore: unused_element, unused_element_parameter
  Future<void> _refreshData({bool reloadItems = true});
  // ignore: unused_element — 被其它分节 mixin 调用
  Future<void> _navigateToSpace(BuildContext context, dynamic space) async {
    final houseProvider = context.read<HouseProvider>();
    final spaceProvider = context.read<SpaceProvider>();
    final currentHouse = houseProvider.currentHouse;

    if (currentHouse != null) {
      await spaceProvider.loadCurrentLevel(currentHouse.id, parentId: space.id);
    }
  }

  void _showAddSpaceDialog(BuildContext context, SpaceProvider spaceProvider,
      String houseId, String? parentId) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => SpaceEditPage(
          isAdd: true,
          houseId: houseId,
          parentId: parentId,
        ),
      ),
    );
    // 返回后刷新数据
    if (mounted) {
      await _refreshData();
    }
  }

  // ignore: unused_element — 被其它分节 mixin 调用
  void _editSpace(
      BuildContext context, SpaceProvider spaceProvider, dynamic space) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => SpaceEditPage(
          isAdd: false,
          space: space,
        ),
      ),
    );
    // 返回后刷新数据
    if (mounted) {
      await _refreshData();
    }
  }

  // ignore: unused_element — 被其它分节 mixin 调用
  Future<void> _deleteSpace(
      BuildContext context, SpaceProvider spaceProvider, dynamic space) async {
    // U8：如实描述行为——物品移入回收站而非删除；删除后给出成功反馈。
    final confirmed = await showActionConfirmDialog(
      context: context,
      title: '删除空间',
      message: '「${space.name}」及其子空间将被删除，'
          '空间下的物品会移入回收站。',
      confirmLabel: '删除',
      danger: true,
    );
    if (confirmed != true || !mounted || !context.mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    await spaceProvider.deleteSpace(space);
    messenger.showSnackBar(
      SnackBar(content: Text('空间「${space.name}」已删除，物品已移入回收站')),
    );
  }

  void _showSpaceHierarchy(BuildContext context, SpaceProvider spaceProvider, String houseId) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const SpaceHierarchyPage()),
    );
  }

  // ignore: unused_element — 被其它分节 mixin 调用
  int _getChildItemsCount(SpaceProvider spaceProvider, List<Item> allItems, String parentSpaceId) {
    int count = 0;
    final childSpaces = spaceProvider.getChildSpaces(parentSpaceId);
    for (final child in childSpaces) {
      count += spaceProvider.getItemsInSpace(allItems, child.id).length;
      count += _getChildItemsCount(spaceProvider, allItems, child.id);
    }
    return count;
  }
}
