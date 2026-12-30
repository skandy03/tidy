import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../models/models.dart';
import '../../providers/item_provider.dart';
import '../../providers/space_provider.dart';
import '../../providers/house_provider.dart';
import '../../services/snapshot_report_service.dart';
import '../../widgets/space_avatar.dart';
import '../../widgets/photo_preview.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/icon_round_button.dart';
import '../../theme/app_text.dart';
import '../../theme/app_spacing.dart';
import '../../utils/app_navigation.dart';
import '../qr/qr_print_center_page.dart';
import 'space_edit_page.dart';
import '../../theme/app_icon_size.dart';

class SpaceHierarchyPage extends StatefulWidget {
  const SpaceHierarchyPage({super.key});

  @override
  State<SpaceHierarchyPage> createState() => _SpaceHierarchyPageState();
}

class _SpaceHierarchyPageState extends State<SpaceHierarchyPage> {
  final Map<String, bool> _expandedNodes = {};
  Space? _draggedSpace;
  // v1.9.2 B/L6：hover 目标 id 改 ValueNotifier——拖拽过程中的高频 onWillAccept/
  // onLeave 不再整页 setState，只由 DragTarget builder 内的
  // ValueListenableBuilder 局部 rebuild（拖拽数据结构与放置行为不变）。
  final ValueNotifier<String?> _hoverTargetId = ValueNotifier<String?>(null);
  // v1.15.0 R24④：快照导出态（防抖，避免连点重复生成文件）
  bool _isExportingSnapshot = false;

  @override
  void dispose() {
    _hoverTargetId.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // v1.7.26 P2-5：postFrame 在第一帧后执行，需 setState 才能刷新首层展开态
      setState(() => _loadExpandedNodes());
    });
  }

  void _loadExpandedNodes() {
    final spaceProvider = Provider.of<SpaceProvider>(context, listen: false);
    final houseProvider = Provider.of<HouseProvider>(context, listen: false);
    final currentHouse = houseProvider.currentHouse;
    
    if (currentHouse != null) {
      final allSpaces = spaceProvider.getAllSpacesExceptSpecial(currentHouse.id);
      _initExpandedNodes(allSpaces);
    }
  }

  /// v1.9.0 L4：叶子卡编辑返回后重新拉取层级数据（改名/封面即时生效）。
  Future<void> _refreshAfterEdit() async {
    final spaceProvider = context.read<SpaceProvider>();
    final houseProvider = context.read<HouseProvider>();
    final hid = houseProvider.currentHouse?.id;
    if (hid == null) return;
    await spaceProvider.loadSpaces(hid);
    if (mounted) setState(() {});
  }

  /// v1.9.0 L4：默认展开首层（parentId 为空的顶层空间），
  /// 让「层级管理」一进来就看到结构，而非全折叠。
  void _initExpandedNodes(List<Space> spaces) {
    _expandedNodes.clear();
    for (final space in spaces) {
      if (space.parentId == null) {
        _expandedNodes[space.id] = true;
      }
    }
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

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // v1.9.2 B/L6：高亮改由 _buildSpaceItem 内 DragTarget+ValueListenableBuilder
            // 按 hoverId 局部渲染，isDropTarget 形参保留占位（恒 false）
            _buildSpaceCard(context, space, hasChildren, level, isDragged, false),
            if (hasChildren && _isExpanded(space.id))
              Padding(
                padding: EdgeInsets.only(left: AppSpacing.xl),
                child: _buildTree(context, spaces, space.id, level + 1),
              ),
          ],
        );
      }).toList(),
    );
  }

  Widget _buildSpaceCard(BuildContext context, Space space, bool hasChildren, int level, bool isDragged, bool isDropTarget) {
    // v1.14.2 G10：查看角色不启用长按拖动，避免松手后 403
    if (!context.read<HouseProvider>().canEdit) {
      return _buildSpaceItem(context, space, hasChildren);
    }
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
        });
        // v1.9.2 B/L6：hover 高亮经 ValueNotifier 清理（不走 setState）
        _hoverTargetId.value = null;
      },
      feedback: Material(
        // v1.8.2 G6：elevation 不走 4（契约 L1/L2 之外），改 0 + outline 描边呈现抬升
        elevation: 0,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          width: 200,
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
          child: Row(
            children: [
              Icon(spaceIcon(space.icon, space.type), size: 20),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  space.name,
                  style: AppText.titleMedium(context),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
      childWhenDragging: _buildDraggingDimmed(
        context,
        _buildSpaceItem(context, space, hasChildren),
      ),
      // v1.11.8 R1：补 button + expanded 语义——读屏可定位「可点」并读出当前
      // 展开/收起态（原来只有 container/label/hint，展开态对读屏不透明）。
      child: Semantics(
        container: true,
        button: true,
        label: '空间「${space.name}」',
        hint: '长按拖动可移动；使用展开按钮查看或收起子空间',
        expanded: hasChildren ? _isExpanded(space.id) : null,
        child: _buildSpaceItem(context, space, hasChildren),
      ),
    );
  }

  /// v1.8.2 G6：拖拽态不用 Opacity（半透明会透出下层卡片，层级视觉混乱），
  /// 改整体降饱和 + 压向中灰的 ColorFilter，保持不透明但明显「变灰」。
  Widget _buildDraggingDimmed(BuildContext context, Widget child) {
    const dim = <double>[
      0.35, 0.45, 0.20, 0, 0.45, //
      0.35, 0.45, 0.20, 0, 0.45, //
      0.35, 0.45, 0.20, 0, 0.45, //
      0, 0, 0, 1, 0, //
    ];
    return ColorFiltered(colorFilter: const ColorFilter.matrix(dim), child: child);
  }

  Widget _buildSpaceItem(BuildContext context, Space space, bool hasChildren) {
    final spaceProvider = Provider.of<SpaceProvider>(context, listen: false);
    final childCount = spaceProvider.getChildSpaces(space.id).length;

    return DragTarget<Space>(
      onAccept: (draggedSpace) {
        if (!context.read<HouseProvider>().canEdit) return;
        // v1.7.26 P2-6：双保险——拒绝把空间拖进自己或自己的后代（防成环）
        final forbidden = spaceProvider.collectSubtreeIds(draggedSpace.id);
        if (draggedSpace.id != space.id && !forbidden.contains(space.id)) {
          _handleDrop(context, draggedSpace, space);
        }
        _hoverTargetId.value = null;
      },
      onLeave: (data) {
        _hoverTargetId.value = null;
      },
      onWillAccept: (data) {
        if (!context.read<HouseProvider>().canEdit) return false;
        if (data != null && data.id != space.id) {
          // v1.7.26 P2-6：拖到自身后代时拒绝（拖放高亮也不显示）
          final forbidden = spaceProvider.collectSubtreeIds(data.id);
          if (forbidden.contains(space.id)) return false;
          _hoverTargetId.value = space.id;
          return true;
        }
        return false;
      },
      builder: (context, candidateData, rejectedData) {
        // v1.9.2 B/L6：仅本卡监听 hover id——hover 变化只 rebuild 该卡容器描边
        return ValueListenableBuilder<String?>(
          valueListenable: _hoverTargetId,
          builder: (context, hoverId, _) {
            final isDropTarget = hoverId == space.id;
            // v1.13.4：「更多」按钮锚点，_showMoreMenu 按它定位弹层
            final moreKey = GlobalKey();
            return Container(
          margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          decoration: isDropTarget 
              ? BoxDecoration(
                  border: Border.all(color: Theme.of(context).colorScheme.primary, width: 2),
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                )
              : null,
          child: Card(
            margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
            elevation: 0,
            // v1.7.26 P2-10：删本地 shape，继承全局 cardTheme（AppRadius.lg=16）
            child: InkWell(
              onTap: () async {
                if (hasChildren) {
                  _toggleExpand(space.id);
                } else {
                  // v1.9.0 L4：叶子卡点击进入编辑页（可改名/传封面），返回后刷新层级
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => SpaceEditPage(isAdd: false, space: space),
                    ),
                  );
                  if (context.mounted) _refreshAfterEdit();
                }
              },
              borderRadius: BorderRadius.circular(AppRadius.lg),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Row(
                  children: [
                    // v1.13.4：视觉占位 40→32dp，OverflowBox 保 48×48 命中（§4.3/P4 契约不破）；
                    // 叶子卡保留同宽占位，保证有/无子空间的文字左缘对齐。
                    SizedBox(
                      width: 32,
                      height: 48,
                      child: hasChildren
                          ? Align(
                              alignment: Alignment.centerLeft,
                              child: OverflowBox(
                                minWidth: 48,
                                maxWidth: 48,
                                minHeight: 48,
                                maxHeight: 48,
                                alignment: Alignment.centerLeft,
                                child: IconButton(
                                  alignment: Alignment.centerLeft,
                                  icon: Icon(
                                    _isExpanded(space.id)
                                        ? Icons.expand_more_outlined
                                        : Icons.chevron_right_outlined,
                                    size: 18,
                                  ),
                                  tooltip: _isExpanded(space.id)
                                      ? '收起 ${space.name} 的子空间'
                                      : '展开 ${space.name} 的子空间',
                                  onPressed: () => _toggleExpand(space.id),
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                ),
                              ),
                            )
                          : null,
                    ),
                    _buildSpaceAvatar(context, space),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            space.name,
                            style: AppText.titleMedium(context),
                          ),
                          Text(
                            '${space.isBox ? '搬家箱${space.boxNo != null && space.boxNo!.isNotEmpty ? ' · ${space.boxNo}' : ''} · ' : ''}'
                            '${_getSpaceTypeLabel(space.type)} · $childCount 个子空间',
                            style: AppText.bodySmall(context),
                          ),
                        ],
                      ),
                    ),
                    // v1.13.4：行尾收敛为「移动」+「更多」2 个圆按钮
                    // （IconRoundButton 36dp 视觉 / 36dp 命中）；搬家箱 / 快照导出 /
                    // 跨家庭转移收进 _showMoreMenu，标题区 141→217dp。
                    IconRoundButton(
                      icon: Icons.move_down_outlined,
                      tooltip: '移动「${space.name}」',
                      onPressed: () => _showMoveMenu(context, space),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    IconRoundButton(
                      key: moreKey,
                      icon: Icons.more_vert_outlined,
                      tooltip: '「${space.name}」更多操作',
                      onPressed: () => _showMoreMenu(context, space, moreKey),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
          },
        );
      },
    );
  }

  /// v1.13.4：行尾「更多」菜单——搬家箱 / 快照导出 / 跨家庭转移（仅多家庭时显示）。
  /// 以「更多」按钮的 GlobalKey 定位弹层，不依赖 Builder 的隐式行位置。
  Future<void> _showMoreMenu(
      BuildContext context, Space space, GlobalKey moreKey) async {
    final box = moreKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return;
    final houseCount =
        Provider.of<HouseProvider>(context, listen: false).houses.length;
    final selection = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        box.localToGlobal(Offset.zero) & box.size,
        Offset.zero & MediaQuery.sizeOf(context),
      ),
      items: [
        PopupMenuItem<String>(
          value: 'box',
          child: Text(space.isBox
              ? '搬家箱「${space.boxNo ?? space.name}」'
              : '标记为搬家箱'),
        ),
        PopupMenuItem<String>(
          value: 'snapshot',
          child: Text('导出「${space.name}」快照'),
        ),
        if (houseCount > 1)
          const PopupMenuItem<String>(
            value: 'move_house',
            child: Text('移到其他家庭'),
          ),
      ],
    );
    if (selection == null || !context.mounted) return;
    switch (selection) {
      case 'box':
        await _showBoxMenu(context, space);
      case 'snapshot':
        await _shareSpaceSnapshot(context, space);
      case 'move_house':
        await _showMoveHouseDialog(context, space);
    }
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
                  const Icon(Icons.home_outlined, size: AppIconSize.md),
                  const SizedBox(width: AppSpacing.sm),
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
      final (spacesMoved, itemsMoved, resetCodes) =
          await spaceProvider.moveHouseToHouse(space.id, targetHouse.id);
      // v1.8.1 U4：转移与切换分两段 try——切换失败不再误报"转移失败"
      // （转移其实已成功，重试会造成二次转移）。
      String? switchError;
      try {
        // 当前位置自动跳到目标家庭，直接看到转移结果
        await houseProvider.switchHouse(targetHouse);
      } catch (e) {
        debugPrint('跨家庭转移后切换家庭失败: $e');
        switchError = '已转移到「${targetHouse.name}」，但切换视图失败，请手动切换查看';
      }
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            switchError ??
                '已转移到「${targetHouse.name}」：$spacesMoved 个空间、$itemsMoved 件物品'
                    '${resetCodes > 0 ? '（$resetCodes 个短码因冲突已重置，可重新绑码）' : ''}',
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

  /// v1.12.0 改动 2：导出该空间（含全部后代子树）只读快照，纯客户端、不含附件与 PII。
  Future<void> _shareSpaceSnapshot(BuildContext context, Space space) async {
    // v1.15.0 R24④：导出进行中重复点击直接忽略（防抖）
    if (_isExportingSnapshot) return;
    final pdf = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('导出「${space.name}」快照'),
        content: const Text('包含该空间及其全部子空间内的物品（不含附件与账户信息）：'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('纯文本')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('PDF')),
        ],
      ),
    );
    if (pdf == null || !context.mounted) return;
    setState(() => _isExportingSnapshot = true);
    try {
      final spaces = context.read<SpaceProvider>().spaces;
      final items = context.read<ItemProvider>().allItems;
      final scoped = SnapshotReportService.itemsInScope(
        spaces: spaces, items: items, spaceId: space.id,
      );
      // v1.15.0 R24④：空范围提示（原来会导出一份空快照）
      if (scoped.isEmpty) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('「${space.name}」及其子空间内没有物品，暂无可导出的快照')),
        );
        return;
      }
      await shareSnapshot(
        pdf: pdf,
        scopeLabel: '空间「${space.name}」含子空间',
        fileNameScope: space.name,
        spaces: spaces,
        items: scoped,
      );
    } catch (e) {
      if (!context.mounted) return;
      showFriendlyError(context, e.toString(), prefix: '导出快照失败：');
    } finally {
      if (mounted) setState(() => _isExportingSnapshot = false);
    }
  }

  /// v1.12.0 D：搬家箱操作菜单——标记 / 箱号复制 / 箱内清单 / 打印箱号标签 / 取消标记。
  Future<void> _showBoxMenu(BuildContext context, Space space) async {
    final house = context.read<HouseProvider>();
    final canEdit = house.canEdit;
    final houseId = house.currentHouse?.id;
    final code = space.boxNo;

    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Text(
                space.isBox ? '搬家箱 · ${code ?? "待生成箱号"}' : '「${space.name}」搬家箱操作',
                style: AppText.titleMedium(sheetContext),
              ),
            ),
            if (space.isBox) ...[
              ListTile(
                leading: const Icon(Icons.list_alt_outlined),
                title: const Text('查看箱内清单'),
                subtitle: Text('进入「${space.name}」查看物品'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  AppNavigation.goToSpace(space.id);
                },
              ),
              if (code != null && code.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.copy_outlined),
                  title: Text('复制箱号：$code'),
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: code));
                    if (sheetContext.mounted) Navigator.pop(sheetContext);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('箱号已复制')),
                      );
                    }
                  },
                ),
              if (houseId != null)
                ListTile(
                  leading: const Icon(Icons.print_outlined),
                  title: const Text('打印箱号标签'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => QrPrintCenterPage(
                          initialHouseId: houseId,
                          initialSelection: {'s:${space.id}'},
                          // v1.15.0 R24⑨：箱号标签预设 60×50 标签纸
                          initialPaper: '60x50',
                        ),
                      ),
                    );
                  },
                ),
              if (canEdit)
                ListTile(
                  leading: const Icon(Icons.bookmark_remove_outlined),
                  title: const Text('取消搬家箱标记'),
                  subtitle: const Text('仅取消标记，箱号保留以便追溯'),
                  onTap: () async {
                    Navigator.pop(sheetContext);
                    try {
                      await context.read<SpaceProvider>().setBoxFlag(space, isBox: false);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已取消搬家箱标记')),
                        );
                      }
                    } catch (e) {
                      if (context.mounted) {
                        showFriendlyError(context, e.toString(), prefix: '操作失败：');
                      }
                    }
                  },
                ),
            ] else ...[
              if (canEdit)
                ListTile(
                  leading: const Icon(Icons.inventory_2_outlined),
                  title: const Text('标记为搬家箱'),
                  subtitle: Text(code == null ? '同时生成 BX-XXXX 箱号' : '沿用已有箱号 $code'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _markAsBox(context, space);
                  },
                )
              else
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
                  child: Text('仅编辑成员可标记搬家箱'),
                ),
              ListTile(
                leading: const Icon(Icons.list_alt_outlined),
                title: const Text('查看空间内清单'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  AppNavigation.goToSpace(space.id);
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _markAsBox(BuildContext context, Space space) async {
    final sp = context.read<SpaceProvider>();
    // v1.15.0 R24⑨：两步写（先取箱号、再打标记）中途失败要给汇总——
    // 否则用户只看到「标记失败」，不知道箱号其实已经生成。
    String? generated;
    try {
      final code = space.boxNo != null && space.boxNo!.isNotEmpty
          ? space.boxNo!
          : await sp.generateBoxNo(space);
      generated = code;
      await sp.setBoxFlag(space, isBox: true);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已标记为搬家箱 $code')),
        );
      }
    } catch (e) {
      if (!context.mounted) return;
      final detail = friendlyActionDetail(e.toString());
      if (generated != null && generated.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                '箱号 $generated 已生成，但标记搬家箱失败：$detail；可重试标记（沿用该箱号）'),
          ),
        );
        return;
      }
      showFriendlyError(context, e.toString(), prefix: '标记失败：');
    }
  }

  void _handleDrop(BuildContext context, Space draggedSpace, Space targetSpace) {
    _performMove(context, draggedSpace, targetSpace.id, targetSpace.name);
  }

  /// v1.7.25 P2-3 + v1.7.26 P2-6：移动核心逻辑——成功/失败反馈、异常捕获、撤销。
  Future<void> _performMove(BuildContext context, Space dragged, String? targetId, String targetName) async {
    final spaceProvider = Provider.of<SpaceProvider>(context, listen: false);
    final oldParentId = dragged.parentId;
    try {
      await spaceProvider.moveSpace(dragged.id, targetId);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('已将「${dragged.name}」移到「$targetName」下'),
            action: SnackBarAction(
              label: '撤销',
              onPressed: () => _handleUndoMove(context, dragged, oldParentId),
            ),
          ),
        );
    } catch (e) {
      debugPrint('移动空间失败: $e');
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('移动失败，请检查网络后重试')),
      );
    }
  }

  /// v1.7.26 P2-6（D-3=A）：撤销移动——把空间放回原父节点
  Future<void> _handleUndoMove(BuildContext context, Space space, String? oldParentId) async {
    final spaceProvider = Provider.of<SpaceProvider>(context, listen: false);
    try {
      await spaceProvider.moveSpace(space.id, oldParentId);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已撤销移动')),
      );
    } catch (e) {
      debugPrint('撤销空间移动失败: $e');
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('撤销失败，请检查网络后重试')),
      );
    }
  }

  /// v1.7.26 P2-6（D-3=A）：拖拽的读屏/键盘等价入口——选一个目标父空间。
  Future<void> _showMoveMenu(BuildContext context, Space draggedSpace) async {
    final spaceProvider = Provider.of<SpaceProvider>(context, listen: false);
    final houseProvider = Provider.of<HouseProvider>(context, listen: false);
    final currentHouseId = houseProvider.currentHouse?.id;
    if (currentHouseId == null) return;
    // 候选：同家庭的全部普通空间，排除自身与自身后代（防成环）
    final forbidden = spaceProvider.collectSubtreeIds(draggedSpace.id).toSet();
    final candidates = spaceProvider
        .getAllSpacesExceptSpecial(currentHouseId)
        .where((s) => !forbidden.contains(s.id))
        .toList();

    // 用 _MoveTarget 包装区分「取消」（返回 null）与「选顶层」（返回 space=null 的对象）
    final picked = await showModalBottomSheet<_MoveTarget>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          // 上限 60% 屏高：空间很多时可滚动，不会撑爆屏幕；少时按内容收缩
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(sheetContext).size.height * 0.6,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Text('把「${draggedSpace.name}」移到',
                    style: AppText.titleMedium(sheetContext)),
              ),
              Flexible(
                // v1.13.14 第 6 项：候选空间列表改懒加载（此前一次性构造全部候选）
                child: ListView.builder(
                  shrinkWrap: true,
                  // 底部预留间距，末项不被手势条/边缘遮挡
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  itemCount: 1 + candidates.length,
                  itemBuilder: (sheetContext, index) {
                    if (index == 0) {
                      return ListTile(
                        leading: const Icon(Icons.arrow_upward_outlined),
                        title: const Text('顶层（无父空间）'),
                        selected: draggedSpace.parentId == null,
                        onTap: () => Navigator.pop(
                            sheetContext, const _MoveTarget(null, '顶层')),
                      );
                    }
                    final s = candidates[index - 1];
                    return ListTile(
                      key: ValueKey('move-${s.id}'),
                      leading: const Icon(Icons.folder_outlined),
                      title: Text(s.name),
                      selected: draggedSpace.parentId == s.id,
                      onTap: () => Navigator.pop(
                          sheetContext, _MoveTarget(s.id, s.name)),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == null) return; // 用户取消
    if (!context.mounted) return;
    await _performMove(context, draggedSpace, picked.targetId, picked.targetName);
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
          // v1.7.26 P3-V16：错误分支补 AppBar，与正常态一致（原先无标题栏）
          return Scaffold(
            appBar: AppBar(title: const Text('空间层级管理')),
            body: ErrorStateView(
              message: '未能加载家庭信息',
              detail: houseProvider.loadError ??
                  AppCopy.serverConnectionHint,
              onRetry: () => houseProvider.init(),
            ),
          );
        }

        final allSpaces = spaceProvider.getAllSpacesExceptSpecial(currentHouse.id);

        return Scaffold(
          appBar: AppBar(
            title: const Text('空间层级管理'),
            leading: IconButton(
              tooltip: '返回',
              icon: const Icon(Icons.arrow_back_outlined),
              onPressed: () => Navigator.pop(context),
            ),
            actions: [
              // v6 5.4：查看角色隐藏打印中心入口（服务端仍裁决）
              if (context.read<HouseProvider>().canEdit)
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
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: ListView(
              // v1.11.8 R2：bottomSheet 常驻遮挡末项——ListView 底部留白补齐，
              // 1.3× 字号下提示条可到 3 行 + viewPadding，留 128dp 保证末项完全滚出遮挡区。
              padding: const EdgeInsets.only(bottom: 128),
              children: [
                _buildTree(context, allSpaces, null, 0),
              ],
            ),
          ),
          bottomSheet: Container(
            padding: EdgeInsets.only(
              left: AppSpacing.lg,
              right: AppSpacing.lg,
              top: AppSpacing.lg,
              bottom: AppSpacing.lg + MediaQuery.of(context).viewPadding.bottom,
            ),
            color: Theme.of(context).scaffoldBackgroundColor,
            child: Text(
              '长按空间卡片可拖拽移动，或点卡片右侧「移动」按钮选择目标；子空间和物品将跟随移动',
              style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ),
        );
      },
    );
  }
}

/// v1.7.26 P2-6：移动目标包装——targetId=null 表示顶层，
/// 与「用户取消」（showModalBottomSheet 返回 null）区分。
class _MoveTarget {
  final String? targetId;
  final String targetName;
  const _MoveTarget(this.targetId, this.targetName);
}
