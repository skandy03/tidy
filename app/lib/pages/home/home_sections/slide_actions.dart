// v1.9.12 P1-b：滑动操作
// part of pages/home/home_tab.dart（同一 library）；方法体逐行原样搬移，逻辑零变化。
part of '../home_tab.dart';

mixin HomeSlideActions on State<HomeTab> {
  // ==== 宿主 State 私有字段（同库字段满足抽象声明）====
  // ==== 跨分节 / 宿主方法（ignore unused）====
  // ignore: unused_element
  Future<void> _moveToRecycleBin(BuildContext context, dynamic item, ItemProvider itemProvider, SpaceProvider spaceProvider);
  // ignore: unused_element
  Future<void> _moveToTrashOrDelete(BuildContext context, dynamic item, ItemProvider itemProvider, SpaceProvider spaceProvider, bool isExpired);
  // ignore: unused_element
  void _navigateToRestockPage(BuildContext context, dynamic item);
  // ignore: unused_element, unused_element_parameter
  void _showConfirmDialog(BuildContext context, String title, String message, Future<void> Function() onConfirm, {bool danger = false});
  ActionPane? _buildLeftSlideActions(BuildContext context, dynamic item, ItemProvider itemProvider, 
      SpaceProvider spaceProvider, bool isExpired) {
    if (isExpired) {
      return null;
    }
    // v6 5.4：查看角色无左滑写动作（服务端仍裁决）
    if (!context.read<HouseProvider>().canEdit) {
      return null;
    }
    final colorScheme = Theme.of(context).colorScheme;
    return ActionPane(
      motion: const ScrollMotion(),
      extentRatio: 0.32,
      children: [
        SlidableActionButton(
          onPressed: (ctx) async {
            if (item.quantity <= 1) {
              _showConfirmDialog(ctx, '移至回收站',
                  '确定将物品移至回收站吗？', () async {
                await _moveToRecycleBin(ctx, item, itemProvider, spaceProvider);
              }, danger: true); // v1.8.4 J 组：回收站确认红色化（与「扔掉」同族）
            } else {
              await quickAdjustQuantity(ctx, item, itemProvider, delta: -1);
            }
          },
          backgroundColor: colorScheme.surfaceContainerHighest,
          foregroundColor: colorScheme.onSurfaceVariant,
          // 动态语义：数量 ≤1 时这个动作实际是「移至回收站」（见 onPressed 分支），
          // 语义标签必须与真实动作一致，不能照抄视觉文案「-1」。
          semanticsLabel: item.quantity <= 1 ? '移至回收站' : '减少数量',
          // v1.14.2 G4：数量 ≤1 时实际动作是回收，视觉文案与图标同步
          label: item.quantity <= 1 ? '回收' : '-1',
          icon: item.quantity <= 1 ? Icons.delete_outline : null,
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        SlidableActionButton(
            onPressed: (context) async {
              await quickAdjustQuantity(context, item, itemProvider, delta: 1);
            },
          backgroundColor: colorScheme.primaryContainer,
          foregroundColor: colorScheme.onPrimaryContainer,
          semanticsLabel: '增加数量',
          label: '+1',
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ],
    );
  }

  ActionPane _buildRightSlideActions(BuildContext context, dynamic item, ItemProvider itemProvider, 
      SpaceProvider spaceProvider, bool isExpired) {
    final colorScheme = Theme.of(context).colorScheme;
    // v6 5.4：查看角色无右滑写动作——空 pane（无动作可滑）
    if (!context.read<HouseProvider>().canEdit) {
      return ActionPane(motion: const ScrollMotion(), extentRatio: 0, children: const []);
    }
    if (isExpired) {
      return ActionPane(
        motion: const ScrollMotion(),
        extentRatio: 0.32,
        children: [
          SlidableActionButton(
            onPressed: (context) => _navigateToRestockPage(context, item),
            backgroundColor: colorScheme.primaryContainer,
            foregroundColor: colorScheme.onPrimaryContainer,
            semanticsLabel: '补货',
            icon: Icons.refresh_outlined,
            label: '补货',
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          SlidableActionButton(
            onPressed: (context) => _showConfirmDialog(context, '扔掉物品',
                '确定将物品移至垃圾桶吗？', () async {
              await _moveToTrashOrDelete(context, item, itemProvider, spaceProvider, true);
            }, danger: true), // v1.8.4 J 组：与「扔掉」按钮 error 红底同族
            // 危险操作保留固定位置 + 二次确认（§4.9 允许「若保留」路径）
            backgroundColor: colorScheme.error,
            foregroundColor: colorScheme.onError,
            semanticsLabel: '扔掉，移至垃圾桶，可在垃圾桶找回',
            icon: Icons.delete_outlined,
            label: '扔掉',
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
        ],
      );
    }

    return ActionPane(
      motion: const ScrollMotion(),
      // 恒定映射（§4.9）：右 = 复制/拆分，2 个动作固定 0.32，不随显示模式变化
      extentRatio: 0.32,
      children: [
        SlidableActionButton(
          onPressed: (context) async {
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => ItemDetailPage(item: item, isCopy: true),
              ),
            );
            // 返回后刷新数据
            if (mounted && context.mounted) {
              final houseProvider = context.read<HouseProvider>();
              final currentHouse = houseProvider.currentHouse;
              if (currentHouse != null) {
                await context.read<ItemProvider>().loadItems(currentHouse.id);
              }
            }
          },
          backgroundColor: colorScheme.surfaceContainerHighest,
          foregroundColor: colorScheme.tertiary,
          semanticsLabel: '复制物品',
          icon: Icons.copy_outlined,
          label: '复制',
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        SlidableActionButton(
          onPressed: (context) async {
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => ItemDetailPage(item: item, isSplit: true),
              ),
            );
            // 返回后刷新数据
            if (mounted && context.mounted) {
              final houseProvider = context.read<HouseProvider>();
              final currentHouse = houseProvider.currentHouse;
              if (currentHouse != null) {
                await context.read<ItemProvider>().loadItems(currentHouse.id);
              }
            }
          },
          backgroundColor: colorScheme.surfaceContainerHighest,
          foregroundColor: colorScheme.tertiary,
          semanticsLabel: '拆分物品',
          icon: Icons.cut_outlined,
          label: '拆分',
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ],
    );
  }
}
