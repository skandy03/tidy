import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models/models.dart';
import '../../providers/house_provider.dart';
import '../../providers/item_provider.dart';
import '../../providers/category_provider.dart';
import '../../providers/space_provider.dart';
import '../../providers/tag_provider.dart';
import '../../theme/app_text.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/member_avatar.dart';
import '../../widgets/no_house_guide_view.dart';
import 'house_members_page.dart';

/// v6 家庭管理页改造（计划 5.2）：
/// - 当前家庭卡片副标题「N 位成员 · 我是屋主」+ 成员头像堆叠（数据来自 HouseOut）
/// - 点成员区 → 成员管理页（house_members_page.dart）
/// - 空列表显示三按钮空态引导（不自动建家）
class HouseManagerPage extends StatelessWidget {
  const HouseManagerPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('家庭管理'),
      ),
      body: Consumer<HouseProvider>(
        builder: (context, houseProvider, _) {
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _buildCurrentHouseSection(context, houseProvider),
              const SizedBox(height: 24),
              _buildHouseListSection(context, houseProvider),
            ],
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showCreateHouseDialog(context),
        icon: const Icon(Icons.add_outlined),
        label: const Text('创建家庭'),
      ),
    );
  }

  Widget _buildCurrentHouseSection(BuildContext context, HouseProvider houseProvider) {
    final currentHouse = houseProvider.currentHouse;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 12),
          child: Text(
            '当前家庭',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
          ),
        ),
        Card(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          child: currentHouse == null
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: Column(
                      children: [
                        Icon(Icons.home_outlined, size: 48, color: Theme.of(context).colorScheme.outline),
                        const SizedBox(height: 12),
                        Text(
                          '请选择或创建一个家庭',
                          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                )
              : InkWell(
                  onTap: () => _showSwitchHouseDialog(context, houseProvider),
                  borderRadius: BorderRadius.circular(16),
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Row(
                      children: [
                        Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.primaryContainer,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Icon(
                            Icons.home_outlined,
                            size: 32,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                currentHouse.name,
                                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _memberSubtitle(currentHouse, fallback: '点击切换家庭'),
                                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                      color: Theme.of(context).colorScheme.outline,
                                    ),
                              ),
                              // 成员头像堆叠区：点击进入成员管理页（计划 5.2 新入口）
                              if (currentHouse.memberAvatars.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                InkWell(
                                  onTap: () => _openMembersPage(context, currentHouse),
                                  borderRadius: BorderRadius.circular(20),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        _buildAvatarStack(context, currentHouse, size: 24),
                                        const SizedBox(width: 6),
                                        Icon(
                                          Icons.chevron_right_outlined,
                                          size: 16,
                                          color: Theme.of(context).colorScheme.outline,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        Icon(
                          Icons.swap_horiz_outlined,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildHouseListSection(BuildContext context, HouseProvider houseProvider) {
    // v1.8.4 A 组：不再把当前家庭置顶——顺序 = 服务端创建顺序 + 本地拖动排序
    // （HouseProvider._applyLocalHouseOrder 统一处理后下发），选中态只用描边表达。
    final houses = houseProvider.houses;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 4),
          child: Text(
            '家庭列表',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
          ),
        ),
        // 长按拖动说明（A 组拖动排序的唯一手势，提前告知）
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 12),
          child: Text(
            '长按家庭卡片可拖动调整顺序（仅本设备生效）',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.outline,
                ),
          ),
        ),
        if (houses.isEmpty)
          // v6 ★ 空列表不自动建家：三按钮空态引导（扫码加入/输码加入/创建）
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: NoHouseGuideView(),
          )
        else
          ReorderableListView(
            // 嵌套在外层 ListView 内：收缩 + 禁自身滚动，仅保留拖动重排能力
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: true,
            onReorder: (oldIndex, newIndex) =>
                houseProvider.reorderHouses(oldIndex, newIndex),
            children: [
              for (final house in houses)
                KeyedSubtree(
                  key: ValueKey(house.id),
                  child: _buildHouseCard(context, houseProvider, house),
                ),
            ],
          ),
      ],
    );
  }

  Widget _buildHouseCard(BuildContext context, HouseProvider houseProvider, House house) {
    final isCurrent = house.id == houseProvider.currentHouse?.id;
    // v6：改名/删除服务端 owner-only，非屋主隐藏入口（体验层，服务端仍裁决）
    final isOwner = house.myRole == 'owner' || house.myRole == null;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: isCurrent
            ? BorderSide(color: Theme.of(context).colorScheme.primary, width: 1.5)
            : BorderSide.none,
      ),
      child: InkWell(
        onTap: isCurrent
            ? null
            : () => _switchHouse(context, house),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: isCurrent
                      ? Theme.of(context).colorScheme.primaryContainer
                      : Theme.of(context).colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(
                  isCurrent ? Icons.home : Icons.home_outlined,
                  size: 32,
                  color: isCurrent
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).colorScheme.outline,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      house.name,
                      style: AppText.titleMedium(context).copyWith(fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w500),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _memberSubtitle(house, fallback: isCurrent ? '当前家庭' : '点击切换'),
                      style: AppText.bodySmall(context).copyWith(
                        color: isCurrent
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.outline,
                      ),
                    ),
                    if (house.memberAvatars.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      // 成员头像堆叠：点击同样进成员页（当前家庭才可管理）
                      if (isCurrent)
                        InkWell(
                          onTap: () => _openMembersPage(context, house),
                          borderRadius: BorderRadius.circular(20),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: _buildAvatarStack(context, house, size: 22),
                          ),
                        )
                      else
                        _buildAvatarStack(context, house, size: 22),
                    ],
                  ],
                ),
              ),
              if (isOwner)
                IconButton(
                  onPressed: () => _showEditHouseDialog(context, houseProvider, house),
                  icon: Icon(Icons.edit_outlined, size: 20, color: Theme.of(context).colorScheme.outline),
                  tooltip: '编辑',
                ),
              if (isOwner)
                IconButton(
                  onPressed: isCurrent
                      ? null
                      : () => _showDeleteConfirmDialog(context, houseProvider, house),
                  icon: Icon(
                    Icons.delete_outline,
                    size: 20,
                    color: isCurrent ? Theme.of(context).colorScheme.outlineVariant : Theme.of(context).colorScheme.error,
                  ),
                  tooltip: isCurrent ? '无法删除当前家庭' : '删除',
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------- v6 成员信息辅助 ----------

  String _memberSubtitle(House house, {required String fallback}) {
    if (house.memberCount <= 0 || house.myRole == null) return fallback;
    final role = house.roleLabel;
    return '${house.memberCount} 位成员 · 我是$role';
  }

  /// 成员头像堆叠（计划 5.2）：最多 3 个首字母圆头像 + "+N"
  Widget _buildAvatarStack(BuildContext context, House house, {double size = 24}) {
    const maxShow = 3;
    final avatars = house.memberAvatars;
    final files = house.memberAvatarFiles;
    final shown = avatars.length > maxShow ? avatars.sublist(0, maxShow) : avatars;
    final shownFiles = files.length >= shown.length ? files.sublist(0, shown.length) : const <String>[];
    final extra = avatars.length - shown.length;
    const overlap = 8.0;
    return SizedBox(
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var i = 0; i < shown.length; i++)
            Positioned(
              left: i * (size - overlap),
              child: _circleAvatar(shown[i], size, avatarFile: i < shownFiles.length ? shownFiles[i] : null),
            ),
          if (extra > 0)
            Positioned(
              left: shown.length * (size - overlap),
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Text(
                  '+$extra',
                  style: TextStyle(
                    fontSize: size * 0.38,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _circleAvatar(String name, double size, {String? avatarFile}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 1)),
      child: ClipOval(child: memberAvatar(name, size: size, avatarFile: avatarFile)),
    );
  }

  static const _avatarColors = [
    Color(0xFFE57373), Color(0xFF64B5F6), Color(0xFF81C784),
    Color(0xFFFFB74D), Color(0xFFBA68C8), Color(0xFF4DB6AC),
  ];

  static Color _colorFor(String name) {
    var hash = 0;
    for (final code in name.codeUnits) {
      hash = (hash * 31 + code) & 0x7fffffff;
    }
    return _avatarColors[hash % _avatarColors.length];
  }

  void _openMembersPage(BuildContext context, House house) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => HouseMembersPage(
          houseId: house.id,
          houseName: house.name,
        ),
      ),
    );
  }

  // ---------- 原有交互 ----------

  Future<void> _switchHouse(BuildContext context, House house) async {
    final houseProvider = context.read<HouseProvider>();
    await houseProvider.switchHouse(house);
    if (!context.mounted) return;
    await context.read<ItemProvider>().loadItems(house.id);
    if (!context.mounted) return;
    await context.read<CategoryProvider>().loadCategories();
    if (!context.mounted) return;
    await context.read<SpaceProvider>().loadSpaces(house.id);
    if (!context.mounted) return;
    await context.read<TagProvider>().loadTags();
    if (!context.mounted) return;
    _setSpecialSpaceIds(context, house.id);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已切换到"${house.name}"')),
    );
  }

  void _showSwitchHouseDialog(BuildContext context, HouseProvider houseProvider) {
    final houses = houseProvider.houses;
    if (houses.length <= 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('当前只有一个家庭，无法切换')),
      );
      return;
    }

    showDialog(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('选择当前家庭'),
        children: houses.map((house) {
          final isCurrent = house.id == houseProvider.currentHouse?.id;
          return SimpleDialogOption(
            onPressed: () async {
              Navigator.pop(context);
              await _switchHouse(context, house);
            },
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                // 已选中家庭加深底色
                color: isCurrent
                    ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.10) // alpha: 品牌色淡填充
                    : null,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(
                    isCurrent ? Icons.check_circle : Icons.circle_outlined,
                    color: isCurrent ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.outline,
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    house.name,
                    style: TextStyle(
                      fontWeight: isCurrent ? FontWeight.w600 : FontWeight.normal,
                    ),
                  ),
                  if (isCurrent) ...[
                    const SizedBox(width: 8),
                    Text(
                      '(当前)',
                      style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.primary),
                    ),
                  ],
                ],
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  void _showEditHouseDialog(BuildContext context, HouseProvider houseProvider, House house) {
    final controller = TextEditingController(text: house.name);
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('编辑家庭名称'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            labelText: '家庭名称',
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final newName = controller.text.trim();
              if (newName.isNotEmpty && newName != house.name) {
                houseProvider.updateHouse(house.id, newName);
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('已更名为"$newName"')),
                );
              } else {
                Navigator.pop(context);
              }
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  Future<void> _showDeleteConfirmDialog(
      BuildContext context, HouseProvider houseProvider, House house) async {
    // 收敛到统一确认组件（danger=true）：取消默认焦点 + 「无法撤销」语义标签
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showActionConfirmDialog(
      context: context,
      title: '删除家庭',
      message: '确定要删除"${house.name}"吗？\n\n'
          '该操作将删除该家庭下的所有空间和物品数据，且不可恢复。',
      confirmLabel: '删除',
      danger: true,
    );
    if (confirmed != true) return;
    houseProvider.deleteHouse(house.id);
    messenger.showSnackBar(
      SnackBar(content: Text('已删除"${house.name}"')),
    );
  }

  void _showCreateHouseDialog(BuildContext context) {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('创建新家庭'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            labelText: '家庭名称',
            hintText: '例如：我的家',
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              final name = controller.text.trim();
              if (name.isEmpty) return;
              final provider = context.read<HouseProvider>();
              final messenger = ScaffoldMessenger.of(context);
              Navigator.pop(context);
              try {
                await provider.createHouse(name);
                messenger.showSnackBar(
                  SnackBar(content: Text('已创建"$name"')),
                );
              } catch (e) {
                messenger.showSnackBar(
                  SnackBar(
                    content: const Text('创建失败，请稍后重试'),
                    backgroundColor: Theme.of(context).colorScheme.error,
                  ),
                );
              }
            },
            child: const Text('创建'),
          ),
        ],
      ),
    );
  }

  void _setSpecialSpaceIds(BuildContext context, String houseId) {
    final spaceProvider = context.read<SpaceProvider>();
    final itemProvider = context.read<ItemProvider>();
    final specialSpaceIds = <String>[];

    final recycleSpace = spaceProvider.getRecycleBinSpace(houseId);
    if (recycleSpace != null) {
      specialSpaceIds.add(recycleSpace.id);
    }

    for (final space in spaceProvider.spaces) {
      if (space.houseId == houseId && space.type == 'trash') {
        specialSpaceIds.add(space.id);
        break;
      }
    }

    itemProvider.setSpecialSpaceIds(specialSpaceIds);
  }
}
