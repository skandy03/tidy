// v1.9.12 P1-b：面包屑与空间浏览列表。
// part of space_tab.dart（同一 library）；方法体逐行原样搬移，逻辑零变化。
part of '../space_tab.dart';

mixin SpaceBreadcrumbBrowser on State<SpaceTab> {
  // ==== 宿主 State 私有字段（同库字段满足抽象声明）====
  /// v1.13.15 M2：一键建房防连点闸（同一时刻只跑一轮，避免重复建「客厅/厨房」）。
  bool _quickCreatingRooms = false;
  // ==== 跨分节 / 宿主方法（ignore unused）====
  // ignore: unused_element
  Widget _buildGridSpaceCard(BuildContext context, dynamic space,
      SpaceProvider spaceProvider, String houseId, int index);
  // ignore: unused_element
  Widget _buildItemCard(BuildContext context, Item item, [String? spaceType]);
  // ignore: unused_element
  SliverPadding _buildItemGridSliver(BuildContext context, List<Item> items, String? spaceType);
  // ignore: unused_element
  Widget _buildReorderableSpaceCard(BuildContext context, dynamic space,
      SpaceProvider spaceProvider, String houseId);
  // ignore: unused_element
  Widget _buildSpecialSpaceCard(BuildContext context, dynamic space,
      IconData icon, String title, Color color, int directItemCount, int childCount, int totalCount);
  // ignore: unused_element
  int _getChildItemsCount(SpaceProvider spaceProvider, List<Item> allItems, String parentSpaceId);
  Widget _buildBreadcrumb(BuildContext context, List<dynamic> breadcrumb, String houseName) {
    return Container(
      // v1.15.4 F4-③：vertical sm→xs，收紧与下方 chip 栏的间距
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.xs),
      alignment: Alignment.centerLeft,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.start,
          children: [
            InkWell(
              onTap: () async {
                final houseProvider = context.read<HouseProvider>();
                final spaceProvider = context.read<SpaceProvider>();
                final currentHouse = houseProvider.currentHouse;
                if (currentHouse != null) {
                  await spaceProvider.loadCurrentLevel(currentHouse.id);
                }
              },
              child: Padding(
                // v1.13.4：去水平 4dp，home 图标与「物品 (N)」标题、卡片统一 16dp 同轴
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                child: Row(
                  children: [
                    Icon(Icons.home_outlined, size: AppIconSize.lg, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 6),
                    Text(
                      houseName,
                      style: AppText.titleMedium(context).copyWith(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(width: AppSpacing.xs), // 保留原右侧 4dp 点击热区
                  ],
                ),
              ),
            ),
            ...breadcrumb.asMap().entries.map((entry) {
              final space = entry.value;
              return Row(
                children: [
                  Icon(Icons.chevron_right_outlined, size: AppIconSize.xs, color: Theme.of(context).colorScheme.outline),
                  InkWell(
                    onTap: () async {
                      final spaceProvider = context.read<SpaceProvider>();
                      final houseProvider = context.read<HouseProvider>();
                      final currentHouse = houseProvider.currentHouse;
                      if (currentHouse != null) {
                        await spaceProvider.loadCurrentLevel(
                          currentHouse.id,
                          parentId: space.id,
                        );
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs, vertical: AppSpacing.xs),
                      child: Text(space.name),
                    ),
                  ),
                ],
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildSpaceList(BuildContext context, SpaceProvider spaceProvider,
      String houseId, List<Item> allItems, bool isGrid) {
    final currentSpaces = spaceProvider.currentSpaces;
    final pendingSpace = spaceProvider.getPendingSpace(houseId);
    final recycleBinSpace = spaceProvider.getRecycleBinSpace(houseId);
    final currentSpace = spaceProvider.currentSpace;
    final currentSpaceItems = currentSpace != null
        ? spaceProvider.getItemsInSpace(allItems, currentSpace.id)
        : <Item>[];
    final hasItems = currentSpaceItems.isNotEmpty;

    final List<Widget> topItems = [];

    // 特殊空间卡片（顶层，固定位置，不参与排序）
    if (currentSpace == null && pendingSpace != null) {
      final pendingDirectCount = spaceProvider.getItemsInSpace(allItems, pendingSpace.id).length;
      final pendingChildCount = spaceProvider.getChildSpaces(pendingSpace.id).length;
      final pendingTotalCount = pendingDirectCount + _getChildItemsCount(spaceProvider, allItems, pendingSpace.id);
      topItems.add(_buildSpecialSpaceCard(
        context, pendingSpace, Icons.pending_actions_outlined, '待整理', AppColors.of(context).warning,
        pendingDirectCount, pendingChildCount, pendingTotalCount,
      ));
    }
    if (currentSpace == null && recycleBinSpace != null) {
      final recycleDirectCount = spaceProvider.getItemsInSpace(allItems, recycleBinSpace.id).length;
      final recycleChildCount = spaceProvider.getChildSpaces(recycleBinSpace.id).length;
      final recycleTotalCount = recycleDirectCount + _getChildItemsCount(spaceProvider, allItems, recycleBinSpace.id);
      topItems.add(_buildSpecialSpaceCard(
        context, recycleBinSpace, Icons.delete_outline, '回收站', Theme.of(context).colorScheme.error,
        recycleDirectCount, recycleChildCount, recycleTotalCount,
      ));
    }

    if (currentSpaces.isEmpty) {
      // v1.13.15 M2：空态按「当前层级无普通空间」判断——新家庭恒有「待整理 / 回收站」
      // 两张特殊卡，旧条件 topItems.isEmpty && !hasItems 导致一键建房永不显示。
      if (currentSpace == null || !hasItems) return _buildSpaceEmptyState(context);
      if (isGrid) {
        return CustomScrollView(
          slivers: [
            if (topItems.isNotEmpty)
              // v1.13.3：大图标模式特殊空间卡补 gutter16（与网格卡、列表模式同轴）。
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.gutter),
                sliver: SliverList(delegate: SliverChildListDelegate(topItems)),
              ),
            if (hasItems) _buildItemsTitleSliver(context, currentSpaceItems.length),
            if (hasItems) _buildItemGridSliver(context, currentSpaceItems, currentSpace.type),
          ],
        );
      }
      // v1.13.14 第 6 项：列表模式长列表改懒加载（此前一次性构造全部物品卡）
      final rowCount =
          topItems.length + (hasItems ? 1 + currentSpaceItems.length : 0);
      // v1.14.3 第 9 组：去顶部 16dp，四分支标题距前一块统一 8dp（有特殊卡 20dp）
      return ListView.builder(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.lg,
        ),
        itemCount: rowCount,
        itemBuilder: (context, index) {
          if (index < topItems.length) return topItems[index];
          final i = index - topItems.length;
          if (i == 0) {
            return _buildItemsTitle(context, currentSpaceItems.length);
          }
          final item = currentSpaceItems[i - 1];
          return KeyedSubtree(
            key: ValueKey('space-item-${item.id}'),
            child: _buildItemCard(context, item, currentSpace.type),
          );
        },
      );
    }

    if (isGrid) {
      return CustomScrollView(
        slivers: [
          if (topItems.isNotEmpty)
            // v1.13.3：大图标模式特殊空间卡补 gutter16（与网格卡、列表模式同轴）。
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.gutter),
              sliver: SliverList(delegate: SliverChildListDelegate(topItems)),
            ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.gutter),
            sliver: SliverGrid(
              // v1.15.4 F4-④：1.0 → 0.78（与主物品网格一致）——双行 meta 不再撑破卡片下缘
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: 0.78,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, index) => _buildGridSpaceCard(
                    context, currentSpaces[index], spaceProvider, houseId, index),
                childCount: currentSpaces.length,
              ),
            ),
          ),
          if (hasItems) _buildItemsTitleSliver(context, currentSpaceItems.length),
          if (hasItems) _buildItemGridSliver(context, currentSpaceItems, currentSpace!.type),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: AppSpacing.lg, bottom: 80),
              child: Text(
                '拖住卡片右上角手柄调整空间顺序\n滑动空间卡片可编辑删除',
                style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
      );
    }

    // 列表模式：保留原 ReorderableList，并修正 onReorder 的槽位换算
    return CustomScrollView(
      slivers: [
        // v1.13.2 批次 1：列表模式补 gutter16，与网格模式 / 物品列表 / 分类管理同轴。
        // SliverPadding 一次只包一个 sliver，故 topItems 与 ReorderableList 各包一层。
        if (topItems.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.gutter),
            sliver: SliverList(delegate: SliverChildListDelegate(topItems)),
          ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.gutter),
          sliver: SliverReorderableList(
            itemBuilder: (context, index) {
              final space = currentSpaces[index];
              return ReorderableDelayedDragStartListener(
                key: ValueKey(space.id),
                index: index,
                child: _buildReorderableSpaceCard(
                    context, space, spaceProvider, houseId),
              );
            },
            itemCount: currentSpaces.length,
            onReorder: (oldIndex, newIndex) async {
              await spaceProvider.reorderSpaces(
                houseId,
                currentSpace?.id,
                oldIndex,
                _normalizedInsertIndex(oldIndex, newIndex),
              );
            },
          ),
        ),
        if (hasItems)
          // v1.13.4：列表模式物品段补 gutter16（标题 + 卡片与空间卡同轴）
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.gutter),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                _buildItemsTitle(context, currentSpaceItems.length),
                ...currentSpaceItems.map((item) =>
                    _buildItemCard(context, item, currentSpace!.type)),
              ]),
            ),
          ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: AppSpacing.lg, bottom: 80),
            child: Text(
              '长按空间卡片可拖拽排序\n滑动空间卡片可编辑删除',
              style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSpaceEmptyState(BuildContext context) {
    // v1.13.3：接入 EmptyStateView（页面级默认：96dp 圆 + 64dp 图标 + titleLarge）。
    // v1.13.14 第 2 项：新家庭一键建「客厅 / 厨房」，建完家庭不必逐个添加空间
    return EmptyStateView(
      icon: Icons.folder_open_outlined,
      motif: BrandMotifVariant.jarCheck,
      title: '暂无空间',
      message: '点击右下角"+"添加空间，或一键建好「客厅 / 厨房」',
      actionLabel: '一键建客厅和厨房',
      onAction: () => _quickCreateRooms(context),
    );
  }

  /// v1.13.14 第 2 项：空态一键建两个最常用房间。
  /// v1.13.15 M2：建在当前层级（带 parentId），并加防连点闸。
  Future<void> _quickCreateRooms(BuildContext context) async {
    if (_quickCreatingRooms) return;
    final houseId = context.read<HouseProvider>().currentHouse?.id;
    if (houseId == null) return;
    final spaceProvider = context.read<SpaceProvider>();
    final parentId = spaceProvider.currentSpace?.id;
    _quickCreatingRooms = true;
    try {
      for (final name in const ['客厅', '厨房']) {
        await spaceProvider.addSpace(
            houseId: houseId, name: name, parentId: parentId);
      }
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已建好「客厅」「厨房」')),
      );
    } on ApiException catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('创建失败：${e.message}')),
      );
    } finally {
      _quickCreatingRooms = false;
    }
  }

  Widget _buildItemsTitle(BuildContext context, int count) {
    // v1.13.4：去水平 16dp（由调用方统一提供），列表/网格两视图与卡片 16dp 同轴
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Text('物品 ($count)', style: AppText.titleMedium(context)),
    );
  }

  Widget _buildItemsTitleSliver(BuildContext context, int count) {
    // v1.13.4：网格视图两处调用（顶层 / 子空间）统一外包 gutter16
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.gutter),
      sliver: SliverToBoxAdapter(child: _buildItemsTitle(context, count)),
    );
  }
}
