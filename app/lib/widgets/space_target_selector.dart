import 'package:flutter/material.dart';
import '../models/models.dart';
import '../providers/house_provider.dart';
import '../providers/space_provider.dart';
import '../theme/app_text.dart';
import '../theme/app_spacing.dart';
import '../theme/app_icon_size.dart';

/// 可复用的空间目标选择器。
///
/// 参考物品详情页“选择位置”的底部弹窗样式，展示“待整理”空间和树形结构的空间列表，
/// 并在用户确认后返回选中的空间 ID。
class SpaceTargetSelector {
  static Future<String?> show({
    required BuildContext context,
    required SpaceProvider spaceProvider,
    required String houseId,
    String title = '选择目标位置',
    String? excludedSpaceId,
    int itemCount = 1,
  }) async {
    await spaceProvider.loadSpaces(houseId);
    final allSpaces = spaceProvider.getAllSpacesExceptSpecial(houseId);
    final pendingSpace = spaceProvider.getPendingSpace(houseId);

    if (!context.mounted) return null;

    return await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => _SpaceTargetSelectorSheet(
        title: title,
        allSpaces: allSpaces,
        pendingSpace: pendingSpace,
        excludedSpaceId: excludedSpaceId,
        itemCount: itemCount,
      ),
    );
  }

  /// 跨家庭选位置（v1.7.22 D-6 A）：顶部家庭切换 ChoiceChip 条 + 底部跨家庭确认条。
  ///
  /// 与 [show] 同一弹层组件（外观单源）；旧 show 签名与行为零变化，
  /// 既有调用点一律继续用 show。
  static Future<SpaceTargetSelection?> showWithHouse({
    required BuildContext context,
    required SpaceProvider spaceProvider,
    required HouseProvider houseProvider,
    required String houseId,
    String title = '选择目标位置',
    String? excludedSpaceId,
    int itemCount = 1,
  }) async {
    await spaceProvider.loadSpaces(houseId);
    final allSpaces = spaceProvider.getAllSpacesExceptSpecial(houseId);
    final pendingSpace = spaceProvider.getPendingSpace(houseId);

    if (!context.mounted) return null;

    return await showModalBottomSheet<SpaceTargetSelection>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => _SpaceTargetSelectorSheet(
        title: title,
        allSpaces: allSpaces,
        pendingSpace: pendingSpace,
        excludedSpaceId: excludedSpaceId,
        itemCount: itemCount,
        allowCrossHousePick: true,
        houses: houseProvider.houses,
        initialHouseId: houseId,
        spaceProvider: spaceProvider,
      ),
    );
  }

  static IconData _getSpaceIcon(String? iconName, String type) {
    if (iconName != null) {
      switch (iconName) {
        case '文件夹':
          return Icons.folder_outlined;
        case '房间':
          return Icons.meeting_room_outlined;
        case '容器':
          return Icons.inventory_2_outlined;
        case '箱子':
          return Icons.luggage_outlined;
        case '书架':
          return Icons.book_outlined;
        case '抽屉':
          return Icons.view_agenda_outlined;
        case '柜子':
          return Icons.store_outlined;
        case '盒子':
          return Icons.inbox_outlined;
        case '沙发':
          return Icons.weekend_outlined;
        case '床':
          return Icons.bed_outlined;
        case '餐具':
          return Icons.restaurant_outlined;
        case '马桶':
          return Icons.wc_outlined;
      }
    }
    switch (type) {
      case 'room':
        return Icons.meeting_room_outlined;
      case 'container':
        return Icons.inventory_2_outlined;
      case 'sub_container':
        return Icons.luggage_outlined;
      case 'pending':
        return Icons.pending_actions_outlined;
      case 'trash':
        return Icons.delete_outlined;
      case 'recycle':
        return Icons.delete_outline;
      default:
        return Icons.folder_outlined;
    }
  }

  static String _getSpaceTypeName(String type) {
    switch (type) {
      case 'room':
        return '房间';
      case 'container':
        return '容器';
      case 'sub_container':
        return '子容器';
      case 'pending':
        return '待整理';
      case 'trash':
        return '垃圾桶';
      case 'recycle':
        return '回收站';
      default:
        return type;
    }
  }
}

class SpaceTargetSelection {
  final String spaceId;
  final String houseId;
  final String spaceName;
  final String houseName;

  const SpaceTargetSelection({
    required this.spaceId,
    required this.houseId,
    required this.spaceName,
    required this.houseName,
  });
}

class _SpaceTargetSelectorSheet extends StatefulWidget {
  final String title;
  final List<Space> allSpaces;
  final Space? pendingSpace;
  final String? excludedSpaceId;
  final int itemCount;
  // 跨家庭扩展（D-6 A）：默认关闭，旧 show 行为零变化
  final bool allowCrossHousePick;
  final List<House>? houses;
  final String? initialHouseId;
  final SpaceProvider? spaceProvider;

  const _SpaceTargetSelectorSheet({
    required this.title,
    required this.allSpaces,
    this.pendingSpace,
    this.excludedSpaceId,
    required this.itemCount,
    this.allowCrossHousePick = false,
    this.houses,
    this.initialHouseId,
    this.spaceProvider,
  });

  @override
  State<_SpaceTargetSelectorSheet> createState() =>
      _SpaceTargetSelectorSheetState();
}

class _SpaceTargetSelectorSheetState extends State<_SpaceTargetSelectorSheet> {
  String? _pendingSelectedSpaceId;
  late String _currentHouseId = widget.initialHouseId ?? '';

  bool get _crossEnabled => widget.allowCrossHousePick && widget.houses != null;

  String _houseNameOf(String houseId) {
    for (final h in widget.houses ?? const <House>[]) {
      if (h.id == houseId) return h.name;
    }
    return '';
  }

  Future<void> _switchHouse(String houseId) async {
    if (houseId == _currentHouseId) return;
    final provider = widget.spaceProvider;
    if (provider == null) return;
    await provider.loadSpaces(houseId);
    if (!mounted) return;
    setState(() {
      _currentHouseId = houseId;
      _pendingSelectedSpaceId = null;
    });
  }

  Future<bool> _showConfirmDialog(String targetSpaceName, {bool crossHouse = false}) async {
    final itemText = widget.itemCount > 1 ? '${widget.itemCount} 个物品' : '物品';
    final content = crossHouse
        ? '确定将$itemText移动到 "${_houseNameOf(_currentHouseId)} · $targetSpaceName" 吗？\n跨家庭转移后物品将出现在目标家庭中。'
        : '确定将$itemText移动到 "$targetSpaceName" 吗？';
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('移动物品'),
            content: Text(content),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('确定'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _selectSpace(Space space) async {
    if (space.id == widget.excludedSpaceId) return;

    setState(() {
      _pendingSelectedSpaceId = space.id;
    });

    final navigator = Navigator.of(context);
    final confirmed =
        await _showConfirmDialog(space.name, crossHouse: _crossEnabled);
    if (confirmed && mounted) {
      if (_crossEnabled) {
        navigator.pop(SpaceTargetSelection(
          spaceId: space.id,
          houseId: _currentHouseId,
          spaceName: space.name,
          houseName: _houseNameOf(_currentHouseId),
        ));
      } else {
        navigator.pop(space.id);
      }
    } else {
      setState(() {
        _pendingSelectedSpaceId = null;
      });
    }
  }

  Future<void> _selectPendingSpace() async {
    final pendingSpace = widget.pendingSpace;
    if (pendingSpace == null) return;

    setState(() {
      _pendingSelectedSpaceId = pendingSpace.id;
    });

    final navigator = Navigator.of(context);
    final confirmed = await _showConfirmDialog('待整理', crossHouse: _crossEnabled);
    if (confirmed && mounted) {
      if (_crossEnabled) {
        navigator.pop(SpaceTargetSelection(
          spaceId: pendingSpace.id,
          houseId: _currentHouseId,
          spaceName: '待整理',
          houseName: _houseNameOf(_currentHouseId),
        ));
      } else {
        navigator.pop(pendingSpace.id);
      }
    } else {
      setState(() {
        _pendingSelectedSpaceId = null;
      });
    }
  }

  /// 跨家庭模式：列表随当前选中家庭实时取（切家庭后 loadSpaces 已刷新）。
  List<Space> get _effectiveSpaces {
    final provider = widget.spaceProvider;
    if (_crossEnabled && provider != null && _currentHouseId.isNotEmpty) {
      return provider.getAllSpacesExceptSpecial(_currentHouseId);
    }
    return widget.allSpaces;
  }

  Space? get _effectivePendingSpace {
    final provider = widget.spaceProvider;
    if (_crossEnabled && provider != null && _currentHouseId.isNotEmpty) {
      return provider.getPendingSpace(_currentHouseId);
    }
    return widget.pendingSpace;
  }

  List<Widget> _buildSpaceTreeItems(String? parentId, int level) {
    final children = _effectiveSpaces.where((s) => s.parentId == parentId).toList();
    return children.map((space) {
      final subChildren =
          widget.allSpaces.where((s) => s.parentId == space.id).toList();
      final isSelected = _pendingSelectedSpaceId == space.id;
      final isExcluded = space.id == widget.excludedSpaceId;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.only(left: 16.0 * level + 16, right: AppSpacing.lg),
            leading: Icon(
              isSelected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
              color: isExcluded
                  ? Theme.of(context).colorScheme.outline
                  : isSelected
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).colorScheme.outline,
            ),
            title: Text(
              space.name,
              style: AppText.bodyLarge(context).copyWith(fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal, color: isExcluded ? Theme.of(context).colorScheme.outline : null),
            ),
            subtitle: Text(
              SpaceTargetSelector._getSpaceTypeName(space.type),
              style: AppText.bodyMedium(context).copyWith(color: isExcluded ? Theme.of(context).colorScheme.outline : null),
            ),
            trailing: subChildren.isNotEmpty
                ? Icon(
                    SpaceTargetSelector._getSpaceIcon(null, space.type),
                    size: 18,
                    color: isExcluded ? Theme.of(context).colorScheme.outline : Theme.of(context).colorScheme.outline,
                  )
                : null,
            onTap: isExcluded ? null : () => _selectSpace(space),
          ),
          ..._buildSpaceTreeItems(space.id, level + 1),
        ],
      );
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final pendingSpace = _effectivePendingSpace;
    final isPendingSelected = _pendingSelectedSpaceId == pendingSpace?.id;

    return DraggableScrollableSheet(
      initialChildSize: 0.5,
      minChildSize: 0.3,
      maxChildSize: 0.8,
      expand: false,
      builder: (context, scrollController) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              children: [
                Text(
                  widget.title,
                  style: AppText.titleMedium(context).copyWith(fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                IconButton(
                  tooltip: '关闭',
                  icon: const Icon(Icons.close_outlined),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          if (_crossEnabled)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final house in widget.houses!)
                    ChoiceChip(
                      label: Text(house.name),
                      selected: house.id == _currentHouseId,
                      onSelected: (_) => _switchHouse(house.id),
                    ),
                ],
              ),
            ),
          const Divider(height: 1),
          Expanded(
            child: ListView(
              controller: scrollController,
              padding: const EdgeInsets.all(AppSpacing.sm),
              children: [
                if (pendingSpace != null)
                  ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.only(left: AppSpacing.lg, right: AppSpacing.lg),
                    leading: Icon(
                      isPendingSelected
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      color: isPendingSelected
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).colorScheme.outline,
                    ),
                    title: Text(
                      '待整理',
                      style: AppText.bodyLarge(context).copyWith(fontWeight: isPendingSelected ? FontWeight.w600 : FontWeight.normal),
                    ),
                    trailing: Icon(Icons.inbox_outlined, size: AppIconSize.sm, color: Theme.of(context).colorScheme.outline),
                    onTap: _selectPendingSpace,
                  ),
                ..._buildSpaceTreeItems(null, 0),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
