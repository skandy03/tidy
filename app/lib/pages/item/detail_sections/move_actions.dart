// G4 详情页专属区块拆分：移动/恢复/跨家庭搬移动作。
part of '../item_detail_page.dart';

/// 移动动作：仅详情页使用的区块。
mixin ItemDetailMoveActions on State<ItemDetailPage> {
  // ==== 宿主 State 私有成员 ====
  set _selectedSpaceId(String? v);

  Widget _buildRestoreToOriginalButton() {
    return SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: () => _restoreToOriginal(context),
        icon: const Icon(Icons.restore_outlined),
        label: const Text('恢复到原位置'),
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
        ),
      ),
    );
  }

  Future<void> _restoreToOriginal(BuildContext context) async {
    final spaceProvider = context.read<SpaceProvider>();
    final itemProvider = context.read<ItemProvider>();
    final original = spaceProvider.getSpaceById(widget.item.originalSpaceId);
    if (original == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('原位置已被删除，请手动选择位置')),
      );
      return;
    }
    try {
      await itemProvider.moveItem(widget.item, original.id);
      if (mounted && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已恢复到「${original.name}」')),
        );
        setState(() {
          _selectedSpaceId = original.id;
        });
      }
    } catch (_) {
      if (mounted && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('恢复失败，请手动选择位置')),
        );
      }
    }
  }

  Widget _buildMoveButton() {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: () => _moveToSpace(context),
        icon: const Icon(Icons.drive_file_move_outlined),
        label: const Text('移动到其他空间'),
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
        ),
      ),
    );
  }

  Widget _buildMoveToOtherHouseButton() {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: () => _moveToOtherHouse(context),
        icon: const Icon(Icons.home_outlined),
        label: const Text('移动到其他家庭'),
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
        ),
      ),
    );
  }

  Future<void> _moveToSpace(BuildContext context) async {
    final spaceProvider = context.read<SpaceProvider>();
    final itemProvider = context.read<ItemProvider>();

    final result = await SpaceTargetSelector.show(
      context: context,
      spaceProvider: spaceProvider,
      houseId: widget.item.houseId,
      title: '选择目标空间',
      excludedSpaceId: widget.item.spaceId,
    );

    if (result != null) {
      await itemProvider.moveItem(widget.item, result);
      if (mounted && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('物品已移动')),
        );
        setState(() {
          _selectedSpaceId = result;
        });
      }
    }
  }

  Future<void> _moveToOtherHouse(BuildContext context) async {
    final houseProvider = context.read<HouseProvider>();
    final spaceProvider = context.read<SpaceProvider>();
    final itemProvider = context.read<ItemProvider>();

    // 获取除当前家庭外的其他家庭
    final otherHouses = houseProvider.houses
        .where((h) => h.id != widget.item.houseId)
        .toList();

    if (otherHouses.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('没有其他家庭可移动')),
        );
      }
      return;
    }

    if (!mounted) return;

    // 第一步：选择目标家庭
    final selectedHouse = await showModalBottomSheet<models.House>(
      context: context,
      isScrollControlled: true,
      builder: (context) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.6,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Row(
                children: [
                  Text('选择目标家庭', style: AppText.titleLarge(context)),
                  const Spacer(),
                  IconButton(
                    tooltip: '关闭',
                    icon: const Icon(Icons.close_outlined),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              // v1.13.14 第 6 项：父级 Expanded 已给紧约束，shrinkWrap 冗余（去掉）
              child: ListView.builder(
                itemCount: otherHouses.length,
                itemBuilder: (context, index) {
                  final house = otherHouses[index];
                  return ListTile(
                    leading: const Icon(Icons.home_outlined),
                    title: Text(house.name),
                    onTap: () => Navigator.pop(context, house),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );

    if (selectedHouse == null || !mounted || !context.mounted) return;

    // 第二步：选择目标空间
    final selectedSpaceId = await SpaceTargetSelector.show(
      context: context,
      spaceProvider: spaceProvider,
      houseId: selectedHouse.id,
      title: '选择 ${selectedHouse.name} 中的空间',
    );

    if (selectedSpaceId != null) {
      await itemProvider.moveItem(
        widget.item,
        selectedSpaceId,
        targetHouseId: selectedHouse.id,
      );

      // 切换到目标家庭（v1.9.11 P1-a2）：switchHouse 内已触发
      // onHouseSwitched 钩子统一重载 item/space/familyAi，去掉此处的
      // 显式 loadItems/loadSpaces，避免同一家庭两轮全量请求 + 写竞争。
      houseProvider.switchHouse(selectedHouse);

      if (mounted && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('物品已移动到 ${selectedHouse.name}')),
        );
        Navigator.pop(context);
      }
    }
  }
}
