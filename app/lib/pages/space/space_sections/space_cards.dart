// v1.9.12 P1-b：空间卡片（网格/拖拽/特殊空间/头像）。
// part of space_tab.dart（同一 library）；方法体逐行原样搬移，逻辑零变化。
part of '../space_tab.dart';

mixin SpaceCards on State<SpaceTab> {
  // ==== 宿主 State 私有字段（同库字段满足抽象声明）====
  int? get _hoveredGridIndex;
  set _hoveredGridIndex(int? v);
  bool get _isGridDragging;
  set _isGridDragging(bool v);
  // ==== 跨分节 / 宿主方法（ignore unused）====
  // ignore: unused_element
  Future<void> _deleteSpace(BuildContext context, SpaceProvider spaceProvider, dynamic space);
  // ignore: unused_element
  void _editSpace(BuildContext context, SpaceProvider spaceProvider, dynamic space);
  // ignore: unused_element
  int _getChildItemsCount(SpaceProvider spaceProvider, List<Item> allItems, String parentSpaceId);
  // ignore: unused_element
  Future<void> _navigateToSpace(BuildContext context, dynamic space);
  // ignore: unused_element — 被其它分节 mixin 调用
  Widget _buildGridSpaceCard(BuildContext context, dynamic space,
      SpaceProvider spaceProvider, String houseId, int index) {
    final allItems = context.read<ItemProvider>().allItems;
    final childCount = spaceProvider.getChildSpaces(space.id).length;
    final directCount = spaceProvider.getItemsInSpace(allItems, space.id).length;
    final totalCount = directCount + _getChildItemsCount(spaceProvider, allItems, space.id);
    final itemCountText = childCount > 0 && totalCount != directCount
        ? '$directCount ($totalCount) 个物品'
        : '$directCount 个物品';
    final hasImage = space.imagePath != null && space.imagePath!.isNotEmpty;

    final cell = Slidable(
      key: ValueKey(space.id),
      groupTag: 'tidy_space_cards',
      enabled: !_isGridDragging,
      endActionPane: ActionPane(
        motion: const ScrollMotion(),
        extentRatio: 0.32,
        children: [
          SlidableActionButton(
            onPressed: (ctx) => _editSpace(ctx, spaceProvider, space),
            backgroundColor: Theme.of(context).colorScheme.primary,

            foregroundColor: Theme.of(context).colorScheme.onPrimary,
            icon: Icons.edit_outlined,
            label: '编辑',
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          SlidableActionButton(
            onPressed: (ctx) => _deleteSpace(ctx, spaceProvider, space),
            backgroundColor: Theme.of(context).colorScheme.error,

            foregroundColor: Theme.of(context).colorScheme.onError,
            icon: Icons.delete_outlined,
            label: '删除',
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
        ],
      ),
      child: Card(
        margin: EdgeInsets.zero,
        elevation: 0,
        shape: AppShape.card(BorderRadius.circular(AppRadius.lg)),
        // R 角回归 cardTheme(AppRadius.lg=16)，与首页/列表卡对齐（点检 2026-12-10）
        child: Stack(
          children: [
            InkWell(
              onTap: () => _navigateToSpace(context, space),
              customBorder: AppShape.card(BorderRadius.circular(AppRadius.lg)),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: SpaceAvatar(
                        imagePath: space.imagePath,
                        icon: space.icon,
                        type: space.type,
                        size: 96,
                        tier: ImageTier.medium,
                        onTap: hasImage
                            ? () => showPhotoPreview(context, space.imagePath!)
                            : null,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      space.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.titleMedium(context),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      childCount > 0
                          ? '$childCount 个子空间 · $itemCountText'
                          : itemCountText,
                      maxLines: 2,
                      // v1.15.4 F4-④：双行上限 + 省略号，任何计数长度都不越出卡片
                      overflow: TextOverflow.ellipsis,
                      style: AppText.bodySmall(context),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              right: 4,
              top: 4,
              child: _buildGridDragHandle(context, space, spaceProvider, houseId, index),
            ),
          ],
        ),
      ),
    );

    return DragTarget<_GridDragPayload>(
      onWillAccept: (data) {
        if (data == null || data.spaceId == space.id) return false;
        if (_hoveredGridIndex != index) {
          setState(() => _hoveredGridIndex = index);
        }
        return true;
      },
      onLeave: (_) {
        if (_hoveredGridIndex == index) {
          setState(() => _hoveredGridIndex = null);
        }
      },
      onAccept: (data) => _commitGridReorder(data, index, spaceProvider, houseId),
      builder: (context, candidate, rejected) {
        final hovered = _hoveredGridIndex == index;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: hovered
                ? Border.all(
                    color: Theme.of(context).colorScheme.primary, width: 2)
                : null,
          ),
          child: cell,
        );
      },
    );
  }

  Widget _buildGridDragHandle(BuildContext context, dynamic space,
      SpaceProvider spaceProvider, String houseId, int index) {
    return LongPressDraggable<_GridDragPayload>(
      data: _GridDragPayload(space.id, index),
      feedback: IgnorePointer(
        child: Transform.scale(
          scale: 0.9,
          // v1.9.10 A5：拖拽 feedback 与 reorderItemProxy 视觉统一——
          // 去 elevation/黑阴影，改 surfaceContainerLow + 1dp outline。
          child: Material(
            elevation: 0,
            shadowColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
              side: BorderSide(
                  color: Theme.of(context).colorScheme.outline, width: 1),
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
              constraints: const BoxConstraints(maxWidth: 180),
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(spaceIcon(space.icon, space.type), size: 20),
                  const SizedBox(width: AppSpacing.sm),
                  Flexible(
                    child: Text(
                      space.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.titleMedium(context),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      childWhenDragging: const SizedBox(width: AppSpacing.xxl, height: 32),
      onDragStarted: () => setState(() => _isGridDragging = true),
      onDragEnd: (_) => setState(() {
        _isGridDragging = false;
        _hoveredGridIndex = null;
      }),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {}, // 吞掉轻点，避免误触发整卡进入子空间
        child: const Padding(
          padding: EdgeInsets.all(AppSpacing.xs),
          child: Icon(Icons.drag_handle_outlined, size: AppIconSize.lg),
        ),
      ),
    );
  }

  Future<void> _commitGridReorder(_GridDragPayload payload, int cellIndex,
      SpaceProvider spaceProvider, String houseId) async {
    setState(() => _hoveredGridIndex = null);
    final currentSpaces = spaceProvider.currentSpaces;
    final oldIndex = currentSpaces.indexWhere((s) => s.id == payload.spaceId);
    if (oldIndex < 0 || oldIndex >= currentSpaces.length) return;
    if (cellIndex < 0 || cellIndex >= currentSpaces.length) return;
    if (cellIndex == oldIndex) return;
    // 网格目标格 index 即最终位置，reorderSpaces 内部是 removeAt + insert
    await spaceProvider.reorderSpaces(
      houseId,
      spaceProvider.currentSpace?.id,
      oldIndex,
      cellIndex,
    );
  }

  // ignore: unused_element — 被其它分节 mixin 调用
  Widget _buildReorderableSpaceCard(BuildContext context, dynamic space,
      SpaceProvider spaceProvider, String houseId) {
    final allItems = context.read<ItemProvider>().allItems;
    final childCount = spaceProvider.getChildSpaces(space.id).length;
    final directCount = spaceProvider.getItemsInSpace(allItems, space.id).length;
    final totalCount = directCount + _getChildItemsCount(spaceProvider, allItems, space.id);
    final itemCountText = childCount > 0 && totalCount != directCount
        ? '$directCount ($totalCount) 个物品'
        : '$directCount 个物品';

    // F2：① key 只留外层 ReorderableDelayedDragStartListener——内层 Slidable
    // 再挂同一个 ValueKey 会在列表 diff 时 element 复用错乱（滑动时文字消失）；
    // ② Card margin 移出 Slidable（外层 Padding 承担）——margin 在 child 内时
    // ActionPane 高度=Slidable 高度 > Card 高度，按钮上下溢出；
    // ③ 按钮圆角成对：首按钮左圆、末按钮右圆。
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Slidable(
        groupTag: 'tidy_space_cards',
        endActionPane: ActionPane(
          motion: const ScrollMotion(),
          extentRatio: 0.32,
          children: [
            SlidableActionButton(
              onPressed: (context) => _editSpace(context, spaceProvider, space),
              backgroundColor: Theme.of(context).colorScheme.primary,

              foregroundColor: Theme.of(context).colorScheme.onPrimary,
              icon: Icons.edit_outlined,
              label: '编辑',
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(12),
                bottomLeft: Radius.circular(12),
              ),
              flex: 1,
            ),
            SlidableActionButton(
              onPressed: (context) => _deleteSpace(context, spaceProvider, space),
              backgroundColor: Theme.of(context).colorScheme.error,

              foregroundColor: Theme.of(context).colorScheme.onError,
              icon: Icons.delete_outlined,
              label: '删除',
              borderRadius: const BorderRadius.only(
                topRight: Radius.circular(12),
                bottomRight: Radius.circular(12),
              ),
              flex: 1,
            ),
          ],
        ),
        child: Card(
          margin: EdgeInsets.zero,
        elevation: 0,
        shape: AppShape.card(BorderRadius.circular(AppRadius.lg)),
        child: InkWell(
          onTap: () => _navigateToSpace(context, space),
          customBorder: AppShape.card(BorderRadius.circular(AppRadius.lg)),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Row(
              children: [
                _buildSpaceAvatar(context, space),
                const SizedBox(width: AppSpacing.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        space.name,
                        style: AppText.titleMedium(context),
                      ),
                      Text(
                        childCount > 0
                            ? '$childCount 个子空间 · $itemCountText'
                            : itemCountText,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.bodySmall(context),
                      ),
                    ],
                  ),
                ),
                // 拖拽手柄图标
                ReorderableDragStartListener(
                  index: spaceProvider.currentSpaces.indexOf(space),
                  child: Icon(
                    Icons.drag_handle_outlined,
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
              ],
            ),
          ),
        ),
          ),
        ),
      );
  }

  // ignore: unused_element — 被其它分节 mixin 调用
  Widget _buildSpecialSpaceCard(BuildContext context, dynamic space,
      IconData icon, String title, Color color, int directItemCount, int childCount, int totalCount) {
    final itemCountText = childCount > 0 && totalCount != directItemCount
        ? '$directItemCount ($totalCount) 个物品'
        : '$directItemCount 个物品';
    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      // P3：卡底回正语义色（默认 surfaceContainerLow 承托，颜色信号留给图标），
      // 不再手调 15% 透明度。
      elevation: 0,
      shape: AppShape.card(BorderRadius.circular(AppRadius.lg)),
      child: InkWell(
        onTap: () => _navigateToSpace(context, space),
        customBorder: AppShape.card(BorderRadius.circular(AppRadius.lg)),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: color.withValues(alpha: 0.2), // alpha: 动态色淡填充
                radius: 20,
                child: Icon(icon, color: color, size: AppIconSize.lg),
              ),
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppText.titleMedium(context),
                    ),
                    Text(
                      childCount > 0
                          ? '$childCount 个子空间 · $itemCountText'
                          : itemCountText,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.bodySmall(context),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSpaceAvatar(BuildContext context, dynamic space) {
    final hasImage = space.imagePath != null && space.imagePath!.isNotEmpty;
    return SpaceAvatar(
      imagePath: space.imagePath,
      icon: space.icon,
      type: space.type,
      size: 40,
      onTap: hasImage ? () => showPhotoPreview(context, space.imagePath!) : null,
    );
  }
}
