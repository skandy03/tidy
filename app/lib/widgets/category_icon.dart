import 'package:flutter/material.dart';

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
    '家居工具': (Icons.bed, Icons.handyman),
    '衣物鞋包': (Icons.checkroom, Icons.shopping_bag),
    '玩具文具': (Icons.toys, Icons.edit),
    '户外出行': (Icons.directions_bike, Icons.beach_access),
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
      return Icon(fallback ?? Icons.inventory_2, size: size, color: color);
    }
    final main = composite.$1;
    final badge = composite.$2;
    final badgeDiameter = size * 0.66;
    final borderColor = color ?? Colors.grey;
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
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: borderColor, width: size * 0.04),
              ),
              child: Icon(badge, size: badgeDiameter * 0.76, color: color),
            ),
          ),
        ],
      ),
    );
  }
}
