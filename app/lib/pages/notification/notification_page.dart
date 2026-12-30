import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import 'package:provider/provider.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import '../../models/models.dart';
import '../../providers/notification_provider.dart';
import '../../providers/item_provider.dart';
import '../../providers/loan_provider.dart';
import '../item/item_detail_page.dart';
import '../loan/loan_detail_page.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/brand_motif.dart';
import '../../widgets/slidable_action_button.dart';
import '../../theme/app_text.dart';
import '../../theme/app_spacing.dart';

class NotificationPage extends StatelessWidget {
  const NotificationPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('消息通知'),
        actions: [
          Consumer<NotificationProvider>(
            builder: (context, provider, _) {
              if (provider.notifications.isEmpty) return const SizedBox.shrink();
              return TextButton(
                onPressed: () => _showClearAllDialog(context, provider),
                style: TextButton.styleFrom(
                  // P3：命中区 ≥48dp（AppBar 内 TextButton 默认高度不足）。
                  minimumSize: const Size(48, 48),
                ),
                child: Text(
                  '全部清除',
                  style: AppText.bodyMedium(context).copyWith(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w500),
                ),
              );
            },
          ),
        ],
      ),
      body: Consumer<NotificationProvider>(
        builder: (context, provider, _) {
          if (provider.notifications.isEmpty) {
            // P2-9：空态收口 EmptyStateView。
            return EmptyStateView(
              icon: Icons.notifications_none_outlined,
              motif: BrandMotifVariant.jarCheck,
              title: '暂无消息通知',
              message: '过期提醒与库存预警会出现在这里',
            );
          }

          return SlidableAutoCloseBehavior(
            child: RefreshIndicator(
              onRefresh: () => provider.loadNotifications(),
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                itemCount: provider.notifications.length,
                itemBuilder: (context, index) {
                  return _buildNotificationItem(context, provider, provider.notifications[index]);
                },
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildNotificationItem(BuildContext context, NotificationProvider provider, AppNotification notification) {
    final isUnread = !notification.isRead;
    final timeAgo = _formatTimeAgo(notification.createdAt);

    return Slidable(
      groupTag: 'tidy_notifications',
      // U4：只保留左滑一个删除入口 + 二次确认，避免两侧同动作误触。
      endActionPane: ActionPane(
        motion: const BehindMotion(),
        extentRatio: 0.2,
        children: [
          SlidableActionButton(
            onPressed: (ctx) => _confirmDelete(ctx, provider, notification),
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
            icon: Icons.delete_outline,
            label: '删除',
            semanticsLabel: '删除通知',
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
        ],
      ),
      child: MergeSemantics(
        // P2-7：未读态原本只有颜色+粗体两个视觉线索，读屏用户拿不到。
        // 合并整行为单条语义节点，未读状态显式念出来。
        child: Semantics(
          label: '${isUnread ? '未读通知：' : ''}${notification.title}，'
              '${notification.body}，$timeAgo${notification.itemId != null ? '，点按查看关联物品' : ''}',
          child: InkWell(
        onTap: () {
          if (isUnread) {
            provider.markAsRead(notification.id);
          }
          // v1.11.0 §4：loan_due 通知跳借出详情（服务端通知只带 item_id，
          // 客户端按当前家庭 active 借出里该物品那笔定位，找不到回退物品详情）。
          if (notification.type == 'loan_due' &&
              notification.itemId != null) {
            final loan = context
                .read<LoanProvider>()
                .loans
                .where((l) =>
                    l.itemId == notification.itemId && l.isActive)
                .toList();
            if (loan.isNotEmpty && context.mounted) {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => LoanDetailPage(loanId: loan.first.id),
                ),
              );
              return;
            }
          }
          // U4：关联了物品的通知点击跳详情。
          if (notification.itemId != null) {
            final item = context
                .read<ItemProvider>()
                .allItems
                .firstWhere(
                  (i) => i.id == notification.itemId,
                  orElse: () => Item(
                    id: '', houseId: '', spaceId: '', name: '', unit: '',
                    quantity: 0, creatorId: '', modifierId: '',
                    createdAt: DateTime.now(), updatedAt: DateTime.now(),
                  ),
                );
            if (item.id.isEmpty) {
              // v1.14.2 G13：关联物品已不存在时给明确反馈，不再静默吞。
              // v1.15.0 A4：失效通知带「删除该通知」动作，可一键清掉；
              // 连续点多条失效通知时先收掉上一条，避免排队堆叠。
              if (context.mounted) {
                final messenger = ScaffoldMessenger.of(context);
                messenger.hideCurrentSnackBar();
                messenger.showSnackBar(
                  SnackBar(
                    content: const Text('关联物品已不存在'),
                    action: SnackBarAction(
                      label: '删除该通知',
                      onPressed: () =>
                          provider.deleteNotification(notification.id),
                    ),
                  ),
                );
              }
            } else if (context.mounted) {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => ItemDetailPage(item: item),
                ),
              );
            }
          }
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
          decoration: BoxDecoration(
            // P3：未读底回正语义色（surfaceContainerHighest 承托，不再 15% 手调透明度），
            // 圆角走 AppRadius.md；未读信号由圆点+粗体+语义标签承担。
            color: isUnread
                ? Theme.of(context).colorScheme.surfaceContainerHighest
                : null,
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                margin: const EdgeInsets.only(right: AppSpacing.md),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerLow,
                  // v1.11.8 N-P3-3：circular(10) off-grid → AppRadius.sm。
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Icon(
                  _getTypeIcon(notification.type),
                  color: _typeColor(context, notification.type),
                  size: 22,
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            notification.title,
                            style: AppText.bodyMedium(context).copyWith(fontWeight: isUnread ? FontWeight.w600 : FontWeight.w500),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (isUnread) ...[
                          const SizedBox(width: AppSpacing.sm),
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.primary,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      notification.body,
                      style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      timeAgo,
                      style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                  ],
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

  /// U4：删除前二次确认。
  Future<void> _confirmDelete(
    BuildContext context,
    NotificationProvider provider,
    AppNotification notification,
  ) async {
    final confirmed = await showActionConfirmDialog(
      context: context,
      title: '删除通知',
      message: '「${notification.title}」将被删除。',
      confirmLabel: '删除',
      danger: true,
    );
    if (confirmed == true) {
      await provider.deleteNotification(notification.id);
    }
  }

  IconData _getTypeIcon(String type) {
    switch (type) {
      case 'expire':
        return Icons.event_busy_outlined;
      case 'low_stock':
        return Icons.inventory_2_outlined;
      case 'update':
        return Icons.system_update_outlined;
      case 'loan_due':
        // v1.11.0 §2.2 B10：借出箭头图标
        return Icons.arrow_outward_outlined;
      case 'warranty_due':
        // v1.13.14 第 9 项：保修到期
        return Icons.verified_user_outlined;
      case 'maintenance_due':
        // v1.13.14 第 9 项：周期维护到期
        return Icons.build_outlined;
      default:
        return Icons.notifications_outlined;
    }
  }

  /// 通知类型语义色：expire=临期(warning)、low_stock=缺货(error)、
  /// update=更新(primary)、loan_due=借出(tertiary 专属色)，走主题 token。
  Color _typeColor(BuildContext context, String type) {
    final scheme = Theme.of(context).colorScheme;
    switch (type) {
      case 'expire':
        return AppColors.of(context).warning;
      case 'low_stock':
        return scheme.error;
      case 'loan_due':
        return scheme.tertiary;
      case 'warranty_due':
        return AppColors.of(context).warning;
      case 'maintenance_due':
        return scheme.secondary;
      case 'update':
      default:
        return scheme.primary;
    }
  }

  String _formatTimeAgo(DateTime dateTime) {
    final now = DateTime.now();
    // v1.10.0：服务端时间点带 Z，_parseDate 解析为 UTC DateTime。
    // difference 基于绝对时刻不受影响；但月/日字段需按本地时区显示，
    // 否则北京时间凌晨 0~8 点创建的通知会显示为前一天。
    final local = dateTime.toLocal();
    final diff = now.difference(dateTime);

    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes}分钟前';
    if (diff.inHours < 24) return '${diff.inHours}小时前';
    if (diff.inDays < 7) return '${diff.inDays}天前';
    return '${local.month}月${local.day}日';
  }

  Future<void> _showClearAllDialog(
      BuildContext context, NotificationProvider provider) async {
    final confirmed = await showActionConfirmDialog(
      context: context,
      title: '全部清除',
      message: '所有消息通知将被清除，此操作无法撤销。',
      confirmLabel: '清除',
      danger: true,
    );
    if (confirmed == true) {
      await provider.deleteAllNotifications();
    }
  }
}
