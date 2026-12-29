// v1.9.12 P1-b：物品滑动操作与移动动作。
// part of space_tab.dart（同一 library）；方法体逐行原样搬移，逻辑零变化。
part of '../space_tab.dart';

mixin SpaceItemActions on State<SpaceTab> {
  // ==== 宿主 State 私有字段（同库字段满足抽象声明）====
  // ==== 跨分节 / 宿主方法（ignore unused）====
  // ignore: unused_element, unused_element_parameter
  Future<void> _refreshData({bool reloadItems = true});
  ActionPane? _buildLeftSlideActions(BuildContext context, Item item, bool isExpired) {
    // 恒定映射（§4.9）：过期物品左侧不提供动作（右滑有 补货/扔掉），
    // 未过期左 = -1/+1，与首页一致。
    if (isExpired) {
      return null;
    }
    // v1.8.4 E 组：查看角色无左滑写动作——与首页同款守卫（服务端仍裁决）
    if (!context.read<HouseProvider>().canEdit) {
      return null;
    }
    return ActionPane(
      motion: const ScrollMotion(),
      extentRatio: 0.32,
      children: [
        SlidableActionButton(
          onPressed: (ctx) async {
            if (item.quantity <= 1) {
              _showConfirmDialog(ctx, '移至回收站',
                  '确定将物品移至回收站吗？', () async {
                await _moveToRecycleBin(context, item);
              }, danger: true, dangerNote: '可在回收站找回'); // v1.8.4 J 组红色化
            } else {
              await quickAdjustQuantity(ctx, item, context.read<ItemProvider>(), delta: -1);
              // 刷新数据以即时更新空间物品数量
              if (mounted) await _refreshData();
            }
          },
          backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,

          foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
          // v1.14.2 G4：数量 ≤1 时视觉与读屏同步为回收
          label: item.quantity <= 1 ? '回收' : '-1',
          icon: item.quantity <= 1 ? Icons.delete_outline : null,
          // v1.8.2 B4：语义与实际行为一致——库存 1 时该动作触发回收站确认
          semanticsLabel: item.quantity <= 1 ? '移入回收站' : '减少数量',
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        SlidableActionButton(
          onPressed: (context) async {
            await quickAdjustQuantity(context, item, context.read<ItemProvider>(), delta: 1);
            // 刷新数据以即时更新空间物品数量
            if (mounted) await _refreshData();
          },
          backgroundColor: Theme.of(context).colorScheme.primaryContainer,

          foregroundColor: Theme.of(context).colorScheme.onPrimaryContainer,
          label: '+1',
          semanticsLabel: '增加数量',
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ],
    );
  }

  ActionPane _buildRightSlideActions(BuildContext context, Item item, bool isExpired) {
    // v1.8.4 E 组：查看角色无右滑写动作——空 pane，与首页同款（服务端仍裁决）
    if (!context.read<HouseProvider>().canEdit) {
      return ActionPane(motion: const ScrollMotion(), extentRatio: 0, children: const []);
    }
    if (isExpired) {
      // 恒定映射（§4.9）：过期物品右 = 补货/扔掉，与首页、过期页一致；
      // 扔掉固定右 2 位 + 二次确认。
      return ActionPane(
        motion: const ScrollMotion(),
        extentRatio: 0.32,
        children: [
          SlidableActionButton(
            onPressed: (context) async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => RestockPage(item: item),
                ),
              );
              if (mounted) {
                await _refreshData();
              }
            },
            backgroundColor: Theme.of(context).colorScheme.primaryContainer,
            foregroundColor: Theme.of(context).colorScheme.onPrimaryContainer,
            icon: Icons.refresh_outlined,
            label: '补货',
            semanticsLabel: '补货',
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          SlidableActionButton(
            onPressed: (context) {
              _showConfirmDialog(context, '扔掉物品',
                  '确定将物品移至垃圾桶吗？', () async {
                await _moveItemToTrash(context, item);
              }, danger: true, dangerNote: '可在垃圾桶找回'); // v1.8.4 J 组红色化
            },
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
            icon: Icons.delete_outlined,
            label: '扔掉',
            semanticsLabel: '扔掉，移至垃圾桶，可在垃圾桶找回',
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
        ],
      );
    }
    return ActionPane(
      motion: const ScrollMotion(),
      // 恒定映射（§4.9）：右 = 复制/拆分，2 个动作固定 0.32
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
            if (mounted) {
              await _refreshData();
            }
          },
          backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,

          foregroundColor: Theme.of(context).colorScheme.tertiary,
          icon: Icons.copy_outlined,
          label: '复制',
          semanticsLabel: '复制物品',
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
            if (mounted) {
              await _refreshData();
            }
          },
          backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,

          foregroundColor: Theme.of(context).colorScheme.tertiary,
          icon: Icons.cut_outlined,
          label: '拆分',
          semanticsLabel: '拆分物品',
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ],
    );
  }

  ActionPane _buildSpecialSpaceItemSlideActions(BuildContext context, Item item) {
    return ActionPane(
      motion: const ScrollMotion(),
      // 特殊空间（回收站/垃圾桶）：2 个动作固定 0.32（§4.9 几何规则）
      extentRatio: 0.32,
      children: [
        SlidableActionButton(
          onPressed: (context) async {
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => RestockPage(item: item),
              ),
            );
            // 返回后刷新数据
            if (mounted) {
              await _refreshData();
            }
          },
          backgroundColor: Theme.of(context).colorScheme.primaryContainer,

          foregroundColor: Theme.of(context).colorScheme.onPrimaryContainer,
          icon: Icons.refresh_outlined,
          label: '补货',
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        SlidableActionButton(
          onPressed: (context) async {
            // ⚠️ 数据安全：彻底删除不可恢复，此前滑动直接删、无任何确认。
            // provider 与 messenger 在弹窗前取好，onConfirm 里不再碰弹窗 context。
            final itemProvider =
                Provider.of<ItemProvider>(this.context, listen: false);
            _showConfirmDialog(
              context,
              '彻底删除',
              '确定要彻底删除「${item.name}」吗？此操作无法撤销。',
              () async {
                await itemProvider.permanentDeleteItem(item);
                // 删除后刷新数据
                if (mounted) {
                  await _refreshData();
                }
              },
              danger: true, // 不可逆：主按钮 error 色 + 读屏播报「无法撤销」
            );
          },
          backgroundColor: Theme.of(context).colorScheme.error,

          foregroundColor: Theme.of(context).colorScheme.onError,
          icon: Icons.delete_forever_outlined,
          label: '删除',
          // U7：真正不可逆的彻底删除才标「无法撤销」。
          semanticsLabel: '彻底删除，无法撤销',
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ],
    );
  }

  void _showConfirmDialog(BuildContext context, String title, String message, Future<void> Function() onConfirm, {bool danger = false, String? dangerNote}) {
    // 统一走 danger_confirm_dialog：动词主按钮 + 取消默认焦点（§2.3）。
    // dangerNote：可恢复危险动作的读屏附注（默认仍为「无法撤销」）。
    showActionConfirmDialog(
      context: context,
      title: title,
      message: message,
      confirmLabel: title,
      danger: danger,
      dangerNote: dangerNote,
    ).then((confirmed) {
      if (confirmed == true) onConfirm();
    });
  }

  Future<void> _moveToRecycleBin(BuildContext context, Item item) async {
    final itemProvider = context.read<ItemProvider>();
    // 服务端 DELETE 默认软删（移入回收站）
    await itemProvider.deleteItem(item);
    // 刷新数据以即时更新空间物品数量
    await _refreshData();
  }

  Future<void> _moveItemToTrash(BuildContext context, Item item) async {
    final itemProvider = context.read<ItemProvider>();
    // 服务端减至 0 自动移入垃圾桶（这里直接走 provider 的 moveToTrash）
    await itemProvider.moveToTrash(item);
    // 刷新数据以即时更新空间物品数量
    await _refreshData();
  }
}
