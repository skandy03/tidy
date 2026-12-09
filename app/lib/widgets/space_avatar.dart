import 'package:flutter/material.dart';

import 'remote_image.dart';

/// 空间图标：有封面显示封面照片（点击查看预览由外层 onTap 提供），
/// 无封面回退到按 icon/type 计算的 Material 图标。
IconData spaceIcon(String? iconName, String type) {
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

class SpaceAvatar extends StatelessWidget {
  final String? imagePath;
  final String? icon;
  final String type;
  final double size;
  final ImageTier tier;
  final VoidCallback? onTap;
  final bool respectDataSaver;

  const SpaceAvatar({
    super.key,
    required this.imagePath,
    required this.icon,
    required this.type,
    this.size = 40,
    this.tier = ImageTier.thumb,
    this.onTap,
    this.respectDataSaver = true,
  });

  @override
  Widget build(BuildContext context) {
    final radius = size / 2;
    Widget child;
    if (imagePath != null && imagePath!.isNotEmpty) {
      child = ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: RemoteImage(
          imageFile: imagePath,
          tier: tier,
          width: size,
          height: size,
          fit: BoxFit.cover,
          respectDataSaver: respectDataSaver,
        ),
      );
    } else {
      child = CircleAvatar(
        backgroundColor: Theme.of(context).colorScheme.primaryContainer,
        radius: radius,
        child: Icon(spaceIcon(icon, type), size: size * 0.625),
      );
    }

    if (onTap == null) return SizedBox(width: size, height: size, child: child);
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(width: size, height: size, child: child),
    );
  }
}
