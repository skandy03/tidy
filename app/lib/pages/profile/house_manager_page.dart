import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models/models.dart';
import '../../providers/house_provider.dart';
import '../../providers/item_provider.dart';
import '../../providers/category_provider.dart';
import '../../providers/space_provider.dart';
import '../../providers/tag_provider.dart';
import '../../theme/app_text.dart';
import '../../theme/app_colors.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/member_avatar.dart';
import '../../widgets/no_house_guide_view.dart';
import 'house_members_page.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_shape.dart';
import '../../../theme/data_palette.dart';
import '../../theme/app_icon_size.dart';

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
            padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.lg,
                AppSpacing.lg, AppSpacing.fabClearance),
            children: [
              _buildCurrentHouseSection(context, houseProvider),
              const SizedBox(height: AppSpacing.xl),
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
          padding: const EdgeInsets.only(left: AppSpacing.xs, bottom: AppSpacing.md),
          child: Text(
            '当前家庭',
            style: AppText.titleMedium(context).copyWith(
                  fontWeight: FontWeight.w600,
                ),
          ),
        ),
        Card(
          shape: AppShape.card(BorderRadius.circular(AppRadius.lg)),
          child: currentHouse == null
              ? Padding(
                  padding: const EdgeInsets.all(AppSpacing.xl),
                  child: Center(
                    child: Column(
                      children: [
                        Icon(Icons.home_outlined, size: AppIconSize.empty, color: Theme.of(context).colorScheme.outline),
                        const SizedBox(height: AppSpacing.md),
                        Text(
                          '请选择或创建一个家庭',
                          style: AppText.bodyMedium(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                )
              : InkWell(
                  onTap: () => _showSwitchHouseDialog(context, houseProvider),
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Row(
                      children: [
                        Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.primaryContainer,
                            borderRadius: BorderRadius.circular(AppRadius.lg),
                          ),
                          child: Icon(
                            Icons.home_outlined,
                            size: AppIconSize.section,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.lg),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                currentHouse.name,
                                style: AppText.titleLarge(context).copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                              const SizedBox(height: AppSpacing.xs),
                              Text(
                                _memberSubtitle(currentHouse, fallback: '点击切换家庭'),
                                style: AppText.bodySmall(context).copyWith(
                                      color: Theme.of(context).colorScheme.outline,
                                    ),
                              ),
                              // 成员头像堆叠区：点击进入成员管理页（计划 5.2 新入口）
                              if (currentHouse.memberAvatars.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                InkWell(
                                  onTap: () => _openMembersPage(context, currentHouse),
                                  borderRadius: BorderRadius.circular(AppRadius.pill),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        _buildAvatarStack(context, currentHouse, size: 24),
                                        const SizedBox(width: 6),
                                        Icon(
                                          Icons.chevron_right_outlined,
                                          size: AppIconSize.xs,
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
          padding: const EdgeInsets.only(left: AppSpacing.xs, bottom: AppSpacing.xs),
          child: Text(
            '家庭列表',
            style: AppText.titleMedium(context).copyWith(
                  fontWeight: FontWeight.w600,
                ),
          ),
        ),
        // 长按拖动说明（A 组拖动排序的唯一手势，提前告知）
        Padding(
          padding: const EdgeInsets.only(left: AppSpacing.xs, bottom: AppSpacing.md),
          child: Text(
            '长按家庭卡片可拖动调整顺序（仅本设备生效）',
            style: AppText.bodySmall(context).copyWith(
                  color: Theme.of(context).colorScheme.outline,
                ),
          ),
        ),
        if (houses.isEmpty)
          // v6 ★ 空列表不自动建家：三按钮空态引导（扫码加入/输码加入/创建）
          const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpacing.xl),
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
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      clipBehavior: Clip.antiAlias,
      // v1.13.2：保留当前家庭的 1.5dp primary 描边，仅切形状族（§4.1 可选分界）。
      shape: AppShape.card(
        BorderRadius.circular(AppRadius.md),
        side: isCurrent
            ? BorderSide(color: Theme.of(context).colorScheme.primary, width: 1.5)
            : BorderSide.none,
      ),
      child: InkWell(
        onTap: isCurrent
            ? null
            : () => _switchHouse(context, house),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Row(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: isCurrent
                      ? Theme.of(context).colorScheme.primaryContainer
                      : Theme.of(context).colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                ),
                child: Icon(
                  Icons.home_outlined,
                  size: AppIconSize.section,
                  color: isCurrent
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).colorScheme.outline,
                ),
              ),
              const SizedBox(width: AppSpacing.lg),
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
                      const SizedBox(height: AppSpacing.sm),
                      // 成员头像堆叠：点击同样进成员页（当前家庭才可管理）
                      if (isCurrent)
                        InkWell(
                          onTap: () => _openMembersPage(context, house),
                          borderRadius: BorderRadius.circular(AppRadius.pill),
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
                  icon: Icon(Icons.edit_outlined, size: AppIconSize.md, color: Theme.of(context).colorScheme.outline),
                  tooltip: '编辑',
                ),
              if (isOwner)
                IconButton(
                  onPressed: isCurrent
                      ? null
                      : () => _showDeleteConfirmDialog(context, houseProvider, house),
                  icon: Icon(
                    Icons.delete_outline,
                    size: AppIconSize.md,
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
              child: _circleAvatar(context, shown[i], size, avatarFile: i < shownFiles.length ? shownFiles[i] : null),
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
                    // AppText 保留：头像叠加数随尺寸动态缩放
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

  Widget _circleAvatar(BuildContext context, String name, double size, {String? avatarFile}) {
    return Container(
      width: size,
      height: size,
      // v1.13.3：堆叠头像外圈描边改卡面色（浅 surface / 深 surfaceContainerLow），去深色白圈。
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: AppColors.cardSurface(context), width: 1),
      ),
      child: ClipOval(child: memberAvatar(name, size: size, avatarFile: avatarFile)),
    );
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
      // v1.13.15 G13：dialog 内统一用 dialogContext，pop 后用页面 context 切家
      // （此前 pop 后继续用已失活的 dialog context 调 _switchHouse，路由已卸载）。
      builder: (dialogContext) => SimpleDialog(
        title: const Text('选择当前家庭'),
        children: houses.map((house) {
          final isCurrent = house.id == houseProvider.currentHouse?.id;
          return SimpleDialogOption(
            onPressed: () async {
              Navigator.pop(dialogContext);
              await _switchHouse(context, house);
            },
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 2),
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
              decoration: BoxDecoration(
                // 已选中家庭加深底色
                color: isCurrent
                    ? Theme.of(dialogContext).colorScheme.primary.withValues(alpha: AppDataPalette.tintSubtle) // alpha: 品牌色淡填充
                    : null,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Row(
                children: [
                  Icon(
                    isCurrent ? Icons.check_circle_outline : Icons.circle_outlined,
                    color: isCurrent ? Theme.of(dialogContext).colorScheme.primary : Theme.of(dialogContext).colorScheme.outline,
                    size: 20,
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Text(
                    house.name,
                    style: AppText.bodyLarge(dialogContext).copyWith(fontWeight: isCurrent ? FontWeight.w600 : FontWeight.normal),
                  ),
                  if (isCurrent) ...[
                    const SizedBox(width: AppSpacing.sm),
                    Text(
                      '(当前)',
                      style: AppText.bodySmall(dialogContext).copyWith(color: Theme.of(dialogContext).colorScheme.primary),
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
            onPressed: () async {
              // v1.13.15 G13：await 更名结果并区分失败；pop 前预取 navigator/messenger，
              // 不再在 pop 后复用已失活的 dialog context。
              final newName = controller.text.trim();
              if (newName.isEmpty || newName == house.name) {
                Navigator.pop(context);
                return;
              }
              final navigator = Navigator.of(context);
              final messenger = ScaffoldMessenger.of(context);
              try {
                await houseProvider.updateHouse(house.id, newName);
                if (navigator.canPop()) navigator.pop();
                messenger.showSnackBar(
                  SnackBar(content: Text('已更名为"$newName"')),
                );
              } catch (_) {
                messenger.showSnackBar(
                  const SnackBar(content: Text('更名失败，请稍后重试')),
                );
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
    // v1.13.15 G13：await 删除结果并区分失败，失败不再报「已删除」
    try {
      await houseProvider.deleteHouse(house.id);
      messenger.showSnackBar(
        SnackBar(content: Text('已删除"${house.name}"')),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('删除失败，请稍后重试')),
      );
    }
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
              // v1.13.15 G13：pop 前预取错误色，不再在 catch 里用已失活的 dialog context
              final errorColor = Theme.of(context).colorScheme.error;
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
                    backgroundColor: errorColor,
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
