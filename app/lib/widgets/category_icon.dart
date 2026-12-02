import 'package:flutter/material.dart';

/// 各列表页共用的分类图标/配色；fallback 默认 inventory_2，
/// 低库存/待估价等页面可自行传入 Icons.category 覆盖。
IconData categoryIconData(String? category) {
  const icons = <String, IconData>{
    '食品': Icons.local_dining,
    '药品': Icons.medication,
    '日用品': Icons.cleaning_services,
    '数码': Icons.devices,
    '美妆': Icons.spa,
    '书籍': Icons.menu_book,
    '衣物鞋包': Icons.checkroom,
    '玩具文具': Icons.toys,
    '家居工具': Icons.handyman,
    '户外出行': Icons.hiking,
    '证件票据': Icons.receipt_long,
  };
  return icons[category] ?? Icons.inventory_2;
}

Color categoryColor(String? category) {
  const colors = <String, Color>{
    '食品': Colors.amber,
    '药品': Colors.green,
    '日用品': Colors.blue,
    '数码': Colors.purple,
    '美妆': Colors.pink,
    '书籍': Colors.teal,
    '衣物鞋包': Colors.indigo,
    '玩具文具': Colors.orange,
    '家居工具': Colors.brown,
    '户外出行': Colors.cyan,
    '证件票据': Colors.deepOrange,
  };
  return colors[category] ?? Colors.grey;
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
