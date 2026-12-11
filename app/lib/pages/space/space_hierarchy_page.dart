import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models/models.dart';
import '../../providers/item_provider.dart';
import '../../providers/space_provider.dart';
import '../../providers/house_provider.dart';
import '../../widgets/space_avatar.dart';
import '../../widgets/photo_preview.dart';
import '../../widgets/error_state_view.dart';
import '../../theme/app_text.dart';
import '../qr/qr_print_center_page.dart';

class SpaceHierarchyPage extends StatefulWidget {
  const SpaceHierarchyPage({super.key});

  @override
  State<SpaceHierarchyPage> createState() => _SpaceHierarchyPageState();
}

class _SpaceHierarchyPageState extends State<SpaceHierarchyPage> {
  final Map<String, bool> _expandedNodes = {};
  Space? _draggedSpace;
  Space? _dropTarget;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadExpandedNodes();
    });
  }

  void _loadExpandedNodes() {
    final spaceProvider = Provider.of<SpaceProvider>(context, listen: false);
    final houseProvider = Provider.of<HouseProvider>(context, listen: false);
    final currentHouse = houseProvider.currentHouse;
    
    if (currentHouse != null) {
      final allSpaces = spaceProvider.getAllSpacesExceptSpecial(currentHouse.id);
      _initExpandedNodes(allSpaces, null, 1);
    }
  }

  void _initExpandedNodes(List<Space> spaces, String? parentId, int level) {
    _expandedNodes.clear();
  }

  void _toggleExpand(String spaceId) {
    setState(() {
      _expandedNodes[spaceId] = !(_expandedNodes[spaceId] ?? false);
    });
  }

  bool _isExpanded(String spaceId) {
    return _expandedNodes[spaceId] ?? false;
  }

  Widget _buildTree(BuildContext context, List<Space> spaces, String? parentId, int level) {
    final children = spaces.where((s) => s.parentId == parentId).toList();
    
    if (children.isEmpty) {
      return const SizedBox();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children.map((space) {
        final hasChildren = spaces.any((s) => s.parentId == space.id);
        final isDragged = _draggedSpace?.id == space.id;
        final isDropTarget = _dropTarget?.id == space.id;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSpaceCard(context, space, hasChildren, level, isDragged, isDropTarget),
            if (hasChildren && _isExpanded(space.id))
              Padding(
                padding: EdgeInsets.only(left: 24),
                child: _buildTree(context, spaces, space.id, level + 1),
              ),
          ],
        );
      }).toList(),
    );
  }

  Widget _buildSpaceCard(BuildContext context, Space space, bool hasChildren, int level, bool isDragged, bool isDropTarget) {
    return LongPressDraggable<Space>(
      data: space,
      onDragStarted: () {
        setState(() {
          _draggedSpace = space;
        });
      },
      onDragEnd: (details) {
        setState(() {
          _draggedSpace = null;
          _dropTarget = null;
        });
      },
      feedback: Material(
        elevation: 4,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.all(12),
          width: 200,
          color: Theme.of(context).cardColor,
          child: Row(
            children: [
              Icon(spaceIcon(space.icon, space.type), size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  space.name,
                  style: Theme.of(context).textTheme.titleMedium,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
      childWhenDragging: Opacity(
        opacity: 0.5,
        child: _buildSpaceItem(context, space, hasChildren),
      ),
      child: _buildSpaceItem(context, space, hasChildren),
    );
  }

  Widget _buildSpaceItem(BuildContext context, Space space, bool hasChildren) {
    final spaceProvider = Provider.of<SpaceProvider>(context, listen: false);
    final childCount = spaceProvider.getChildSpaces(space.id).length;

    return DragTarget<Space>(
      onAccept: (draggedSpace) {
        if (draggedSpace.id != space.id) {
          _handleDrop(context, draggedSpace, space);
        }
        setState(() {
          _dropTarget = null;
        });
      },
      onLeave: (data) {
        setState(() {
          _dropTarget = null;
        });
      },
      onWillAccept: (data) {
        if (data != null && data.id != space.id) {
          setState(() {
            _dropTarget = space;
          });
          return true;
        }
        return false;
      },
      builder: (context, candidateData, rejectedData) {
        final isDropTarget = _dropTarget?.id == space.id;
        
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          decoration: isDropTarget 
              ? BoxDecoration(
                  border: Border.all(color: Theme.of(context).colorScheme.primary, width: 2),
                  borderRadius: BorderRadius.circular(12),
                )
              : null,
          child: Card(
            margin: const EdgeInsets.symmetric(vertical: 4),
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            child: InkWell(
              onTap: () {
                if (hasChildren) {
                  _toggleExpand(space.id);
                }
              },
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    SizedBox(
                      width: 24,
                      height: 24,
                      child: hasChildren
                          ? IconButton(
                              icon: Icon(
                                _isExpanded(space.id)
                                    ? Icons.expand_more_outlined
                                    : Icons.chevron_right_outlined,
                                size: 18,
                              ),
                              // v1.7.25 P2-2：展开按钮补 tooltip + 动态语义
                              tooltip: _isExpanded(space.id)
                                  ? '收起 ${space.name}'
                                  : '展开 ${space.name}',
                              semanticsLabel: _isExpanded(space.id)
                                  ? '收起 ${space.name} 的子空间'
                                  : '展开 ${space.name} 的子空间',
                              onPressed: () => _toggleExpand(space.id),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                            )
                          : null,
                    ),
                    _buildSpaceAvatar(context, space),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            space.name,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(
                            '${_getSpaceTypeLabel(space.type)} · $childCount 个子空间',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    // H2 空间跨家庭转移入口（多家庭时显示）
                    Builder(
                      builder: (rowContext) {
                        final houseCount =
                            Provider.of<HouseProvider>(rowContext, listen: false)
                                .houses
                                .length;
                        if (houseCount <= 1) return const SizedBox.shrink();
                        return IconButton(
                          icon: const Icon(Icons.drive_file_move_outlined, size: 20),
                          tooltip: '移到其他家庭',
                          onPressed: () => _showMoveHouseDialog(context, space),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// H2 空间（含子树）跨家庭转移：先选目标家庭，再确认代价（子空间数/物品数），
  /// 确认后走 move-house 端点；完成后两家庭空间列表刷新，当前位置跳到目标家庭。
  Future<void> _showMoveHouseDialog(BuildContext context, Space space) async {
    final spaceProvider = Provider.of<SpaceProvider>(context, listen: false);
    final houseProvider = Provider.of<HouseProvider>(context, listen: false);
    final itemProvider = Provider.of<ItemProvider>(context, listen: false);
    final otherHouses = houseProvider.houses
        .where((h) => h.id != houseProvider.currentHouse?.id)
        .toList();
    if (otherHouses.isEmpty) return;

    final targetHouse = await showDialog<House>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text('将「${space.name}」移到哪个家庭？'),
        children: [
          for (final h in otherHouses)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, h),
              child: Row(
                children: [
                  const Icon(Icons.home_outlined, size: 20),
                  const SizedBox(width: 8),
                  Text(h.name),
                ],
              ),
            ),
        ],
      ),
    );
    if (targetHouse == null || !context.mounted) return;

    // 代价统计：子树空间数（不含自身）+ 子树内物品数（当前家庭已加载列表）
    final subtreeIds = spaceProvider.collectSubtreeIds(space.id);
    final subSpaceCount = subtreeIds.length - 1;
    final itemCount =
        itemProvider.items.where((i) => subtreeIds.contains(i.spaceId)).length;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('确认跨家庭转移'),
        content: Text(
          '「${space.name}」及其 $subSpaceCount 个子空间、$itemCount 件物品'
          '将转移到「${targetHouse.name}」，子空间与物品的位置保持不变。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('确认转移'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    try {
      final (spacesMoved, itemsMoved) =
          await spaceProvider.moveHouseToHouse(space.id, targetHouse.id);
      // 当前位置自动跳到目标家庭，直接看到转移结果
      await houseProvider.switchHouse(targetHouse);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已转移到「${targetHouse.name}」：$spacesMoved 个空间、$itemsMoved 件物品',
          ),
        ),
      );
    } catch (e) {
      // v1.7.25 P2-3：失败文案 friendly，原始异常只进日志
      debugPrint('跨家庭转移失败: $e');
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('转移失败，请检查网络后重试')),
      );
    }
  }

  void _handleDrop(BuildContext context, Space draggedSpace, Space targetSpace) async {
    // v1.7.25 P2-3：拖拽移动加成功/失败反馈 + 异常捕获（原先无反馈、失败抛框架）
    final spaceProvider = Provider.of<SpaceProvider>(context, listen: false);
    try {
      await spaceProvider.moveSpace(draggedSpace.id, targetSpace.id);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已将「${draggedSpace.name}」移到「${targetSpace.name}」下')),
      );
    } catch (e) {
      debugPrint('拖拽移动空间失败: $e');
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('移动失败，请检查网络后重试')),
      );
    }
  }

  String _getSpaceTypeLabel(String type) {
    switch (type) {
      case 'room':
        return '房间';
      case 'container':
        return '容器';
      case 'sub_container':
        return '子容器';
      case 'pending':
        return '特殊';
      case 'trash':
        return '特殊';
      case 'recycle':
        return '特殊';
      default:
        return '空间';
    }
  }

  Widget _buildSpaceAvatar(BuildContext context, Space space) {
    final hasImage = space.imagePath != null && space.imagePath!.isNotEmpty;
    return SpaceAvatar(
      imagePath: space.imagePath,
      icon: space.icon,
      type: space.type,
      size: 32,
      onTap: hasImage ? () => showPhotoPreview(context, space.imagePath!) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Consumer2<SpaceProvider, HouseProvider>(
      builder: (context, spaceProvider, houseProvider, _) {
        final currentHouse = houseProvider.currentHouse;
        
        if (currentHouse == null) {
          return Scaffold(
            body: ErrorStateView(
              message: '未能加载家庭信息',
              detail: houseProvider.loadError ??
                  '请检查服务器连接后重试，或到「我的 → 服务器设置」确认地址。',
              onRetry: () => houseProvider.init(),
            ),
          );
        }

        final allSpaces = spaceProvider.getAllSpacesExceptSpecial(currentHouse.id);

        return Scaffold(
          appBar: AppBar(
            title: const Text('空间层级管理'),
            leading: IconButton(
              icon: const Icon(Icons.arrow_back_outlined),
              onPressed: () => Navigator.pop(context),
            ),
            actions: [
              IconButton(
                icon: const Icon(Icons.print_outlined),
                tooltip: '打印标签',
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => QrPrintCenterPage(initialHouseId: currentHouse.id),
                    ),
                  );
                },
              ),
            ],
          ),
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: ListView(
              children: [
                _buildTree(context, allSpaces, null, 0),
              ],
            ),
          ),
          bottomSheet: Container(
            padding: const EdgeInsets.all(16),
            color: Theme.of(context).scaffoldBackgroundColor,
            child: Text(
              '长按空间卡片可拖拽移动，子空间和物品将跟随移动',
              style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ),
        );
      },
    );
  }
}
