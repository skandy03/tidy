import 'package:flutter/material.dart';

import 'category_icon.dart';
import 'remote_image.dart';
import '../../theme/data_palette.dart';

/// 物品缩略图 / 大图公共组件。
/// 有图走 RemoteImage（带鉴权头与统一缓存），无图回退分类图标。
class ItemThumbnail extends StatelessWidget {
  final String? imagePath;
  final String? category;
  final double size;
  final ImageTier tier;
  final double radius;
  final IconData? fallback;
  final Color? color;
  final VoidCallback? onTap;
  final bool respectDataSaver;

  const ItemThumbnail({
    super.key,
    required this.imagePath,
    required this.category,
    this.size = 40,
    this.tier = ImageTier.thumb,
    this.radius = 8,
    this.fallback,
    this.color,
    this.onTap,
    this.respectDataSaver = true,
  });

  @override
  Widget build(BuildContext context) {
    Widget child;
    if (imagePath != null && imagePath!.isNotEmpty) {
      child = ClipRSuperellipse(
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
      final iconData = fallback ?? categoryIconData(category);
      final iconColor = color ?? categoryColor(category, context: context);
      child = CircleAvatar(
        backgroundColor: iconColor.withValues(alpha: AppDataPalette.tintSoft), // alpha: 动态色淡填充
        radius: size / 2,
        child: CategoryIcon(
          category: category,
          fallback: iconData,
          color: iconColor,
          size: size * 0.7,
        ),
      );
    }

    if (onTap == null) return SizedBox(width: size, height: size, child: child);
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(width: size, height: size, child: child),
    );
  }
}
