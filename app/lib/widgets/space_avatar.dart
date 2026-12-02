import 'package:flutter/material.dart';

import 'remote_image.dart';

/// 空间图标：有封面显示封面照片（点击查看预览由外层 onTap 提供），
/// 无封面回退到按 icon/type 计算的 Material 图标。
IconData spaceIcon(String? iconName, String type) {
  switch (iconName) {
    case '文件夹':
      return Icons.folder;
    case '房间':
      return Icons.meeting_room;
    case '容器':
      return Icons.inventory_2;
    case '箱子':
      return Icons.luggage;
    case '书架':
      return Icons.book;
    case '抽屉':
      return Icons.view_agenda;
    case '柜子':
      return Icons.store;
    case '盒子':
      return Icons.inbox;
    case '沙发':
      return Icons.weekend;
    case '床':
      return Icons.bed;
    case '餐具':
      return Icons.restaurant;
    case '马桶':
      return Icons.wc;
  }
  switch (type) {
    case 'room':
      return Icons.meeting_room;
    case 'container':
      return Icons.inventory_2;
    case 'sub_container':
      return Icons.luggage;
    case 'pending':
      return Icons.pending_actions;
    case 'trash':
      return Icons.delete;
    case 'recycle':
      return Icons.delete_outline;
    default:
      return Icons.folder;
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
