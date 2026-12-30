import 'package:flutter/material.dart';

import '../theme/app_icon_size.dart';
import '../theme/data_palette.dart';

/// 各列表页共用的分类图标/配色；fallback 默认 inventory_2，
/// 低库存/待估价等页面可自行传入 Icons.category_outlined 覆盖。
IconData categoryIconData(String? category) {
  const icons = <String, IconData>{
    '食品': Icons.local_dining_outlined,
    '药品': Icons.medication_outlined,
    '日用品': Icons.cleaning_services_outlined,
    '数码': Icons.devices_outlined,
    '美妆': Icons.spa_outlined,
    '书籍': Icons.menu_book_outlined,
    '衣物鞋包': Icons.checkroom_outlined,
    '玩具文具': Icons.toys_outlined,
    '家居工具': Icons.handyman_outlined,
    '户外出行': Icons.hiking_outlined,
    '证件票据': Icons.receipt_long_outlined,
  };
  return icons[category] ?? Icons.inventory_2_outlined;
}

/// 分类身份色（数据色板，非主题 role）。
Color categoryColor(String? category, {BuildContext? context}) {
  if (context == null) {
    return AppDataPalette.category[category] ?? AppDataPalette.categoryFallback;
  }
  return AppDataPalette.categoryFor(context, category);
}

/// 分类图标公共组件。
///
/// 部分分类用「主体 + 右下角标」组合渲染（预览 A2 规格）：
/// - 家居工具：bed 床 + handyman 工具
/// - 衣物鞋包：checkroom 衣架 + shopping_bag 购物袋
/// - 玩具文具：toys 玩具车 + edit 铅笔
/// - 户外出行：directions_bike 自行车 + beach_access 遮阳伞
///
/// 其余分类退化为普通 Icon。
class CategoryIcon extends StatelessWidget {
  final String? category;
  final IconData? fallback;
  final Color? color;
  final double size;

  /// 组合分类定义：分类名 → (主体图标, 角标图标)
  static const Map<String, (IconData, IconData)> _composite = {
    '家居工具': (Icons.bed_outlined, Icons.handyman_outlined),
    '衣物鞋包': (Icons.checkroom_outlined, Icons.shopping_bag_outlined),
    '玩具文具': (Icons.toys_outlined, Icons.edit_outlined),
    '户外出行': (Icons.directions_bike_outlined, Icons.beach_access_outlined),
  };

  const CategoryIcon({
    super.key,
    required this.category,
    this.fallback,
    this.color,
    this.size = 28,
  });

  @override
  Widget build(BuildContext context) {
    final composite = _composite[category];
    if (composite == null) {
      // v1.14.0 F4：非组合分类一律收敛到同文件 11 项 categoryIconData 映射表，
      // 修复 7/11 默认分类退化为 inventory_2 箱子的问题
      return Icon(fallback ?? categoryIconData(category), size: size, color: color);
    }
    final main = composite.$1;
    final badge = composite.$2;
    // v1.14.3 R23⑧：角标圆底下限 20dp，保证内嵌图标不低于 AppIconSize.xs(16dp)
    final badgeDiameter = size * 0.66 < 20 ? 20.0 : size * 0.66;
    // 未传色时用主题 outline（未选中/边界 role），角标底用 surface，
    // 深色主题下不再出现白块。
    final scheme = Theme.of(context).colorScheme;
    final borderColor = color ?? scheme.outline;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: Icon(main, size: size, color: color),
          ),
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: badgeDiameter,
              height: badgeDiameter,
              decoration: BoxDecoration(
                color: scheme.surface,
                shape: BoxShape.circle,
                border: Border.all(color: borderColor, width: size * 0.04),
              ),
              child: Icon(badge, size: AppIconSize.xs, color: color),
            ),
          ),
        ],
      ),
    );
  }
}
