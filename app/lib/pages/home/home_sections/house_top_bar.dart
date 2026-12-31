// v1.9.12 P1-b：家庭顶栏
// part of pages/home/home_tab.dart（同一 library）；方法体逐行原样搬移，逻辑零变化。
part of '../home_tab.dart';

mixin HomeHouseTopBar on State<HomeTab> {
  // ==== 宿主 State 私有字段（同库字段满足抽象声明）====
  // ==== 跨分节 / 宿主方法（ignore unused）====
  // ignore: unused_element
  void _setSpecialSpaceIds(SpaceProvider spaceProvider, ItemProvider itemProvider, String houseId);
  Widget _buildNotificationButton(BuildContext context) {
    // G1：只订阅未读数，通知列表内部变化不再重建按钮
    final unreadCount = context.select<NotificationProvider, int>((n) => n.unreadCount);
    return GestureDetector(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (context) => const NotificationPage()),
        );
      },
      child: Container(
        decoration: BoxDecoration(
          // §1.3：L2 底替代白块，去掉手写阴影（层级靠色阶，不靠阴影）
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          shape: BoxShape.circle,
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            IconButton(
              icon: Icon(
                unreadCount > 0 ? Icons.notifications_outlined : Icons.notifications_none_outlined,
                size: AppIconSize.lg,
              ),
              // U5：onPressed 接跳转（读屏可达），外层 GestureDetector 只保留
              // 视觉容器职责；tooltip 兼做语义标签，未读数并入语义描述。
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (context) => const NotificationPage()),
                );
              },
              tooltip: unreadCount > 0 ? '消息通知，$unreadCount 条未读' : '消息通知',
              padding: const EdgeInsets.all(AppSpacing.md),
              constraints: const BoxConstraints(),
            ),
            if (unreadCount > 0)
              Positioned(
                right: 4,
                top: 4,
                child: Container(
                  padding: const EdgeInsets.all(AppSpacing.xs),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.error,
                    // v1.15.4 A4：胶囊形，多位数（99+）横向拉伸不再拉成椭圆
                    shape: BoxShape.rectangle,
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                  ),
                  constraints: const BoxConstraints(
                    minWidth: 16,
                    minHeight: 16,
                  ),
                  child: Text(
                    unreadCount > 99 ? '99+' : '$unreadCount',
                    style: AppText.labelSmall(context).copyWith(
                      color: Theme.of(context).colorScheme.onError,
                      fontWeight: FontWeight.w600,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHouseSelector(BuildContext context, HouseProvider houseProvider, dynamic currentHouse) {
    // G1 拆区：切家庭要联动刷新的四个 provider 在本区块内自取。
    return Consumer4<ItemProvider, CategoryProvider, SpaceProvider, TagProvider>(
      builder: (context, itemProvider, categoryProvider, spaceProvider, tagProvider, _) {
    return Container(
      decoration: BoxDecoration(
        // §1.3：L2 底替代白块，去掉手写阴影
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        shape: BoxShape.circle,
      ),
      child: PopupMenuButton<String>(
        icon: const Icon(Icons.home_outlined, size: AppIconSize.lg),
        padding: const EdgeInsets.all(AppSpacing.md),
        constraints: const BoxConstraints(),
        // v1.13.4：顺序 = 家庭管理页顺序；选中态统一为右侧对勾
        itemBuilder: (context) {
          return houseProvider.houses.map((house) {
            final selected = house.id == currentHouse.id;
            return PopupMenuItem<String>(
              value: house.id,
              child: Row(
                children: [
                  Icon(
                    Icons.home_outlined,
                    size: AppIconSize.sm,
                    color: selected
                        ? Theme.of(context).colorScheme.primary
                        : null,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      house.name,
                      style: AppText.bodyMedium(context).copyWith(
                        fontWeight: selected ? FontWeight.w600 : null,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (selected)
                    Icon(
                      Icons.check,
                      size: AppIconSize.sm,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                ],
              ),
            );
          }).toList();
        },
        onSelected: (houseId) async {
          final house =
              houseProvider.houses.firstWhere((h) => h.id == houseId);
          houseProvider.switchHouse(house);
          try {
            await itemProvider.loadItems(houseId);
            if (!mounted) return;
            await categoryProvider.loadCategories();
            if (!mounted) return;
            await spaceProvider.loadSpaces(houseId);
            if (!mounted) return;
            await tagProvider.loadTags();
            if (!mounted) return;

            _setSpecialSpaceIds(spaceProvider, itemProvider, houseId);
          } catch (e) {
            // 弱网下切换家庭失败不能静默：提示并给重试
            if (!context.mounted) return;
            RetrySnackBar.show(
              context,
              '切换家庭失败，请稍后重试',
              onRetry: () => itemProvider.loadItems(houseId),
            );
          }
        },
      ),
        );
        },
    );
  }
}
