import 'package:flutter/material.dart';

/// 数据身份色板（非主题 role，深浅主题共用）。
///
/// 设计契约（redesign-vision.md §1.1 / §1.5）：
/// - 这里的颜色不是 ColorScheme role，也不进 [AppColors] 扩展（扩展仅
///   `warning` 一个字段）。它们表达「类型身份」（分类 / 属性类型 / 录入方式），
///   类似图表分类色，深浅主题下取同一值。
/// - 与主题色互不混用：主题语境（错误 / 警告 / 主操作）一律读 `colorScheme`。
/// - 全部 pin 死 HEX（取自原 Material 色值），避免依赖 Material 调色板对象。
class AppDataPalette {
  const AppDataPalette._();

  /// 分类身份色（原 category_icon.dart 色表，逐位平移）。
  static const Map<String, Color> category = {
    '食品': Color(0xFFFFC107), // Colors.amber
    '药品': Color(0xFF4CAF50), // Colors.green
    '日用品': Color(0xFF2196F3), // Colors.blue
    '数码': Color(0xFF9C27B0), // Colors.purple
    '美妆': Color(0xFFE91E63), // Colors.pink
    '书籍': Color(0xFF009688), // Colors.teal
    '衣物鞋包': Color(0xFF3F51B5), // Colors.indigo
    '玩具文具': Color(0xFFFF9800), // Colors.orange
    '家居工具': Color(0xFF795548), // Colors.brown
    '户外出行': Color(0xFF00BCD4), // Colors.cyan
    '证件票据': Color(0xFFFF5722), // Colors.deepOrange
  };

  /// 未分类物品的兜底身份色（原 Colors.grey）。
  static const Color categoryFallback = Color(0xFF9E9E9E);

  /// 属性 / 字段类型身份色（原 attribute_manager / category_edit 各自的表）。
  static const Map<String, Color> attributeType = {
    'text': Color(0xFF2196F3), // Colors.blue
    'number': Color(0xFF4CAF50), // Colors.green
    'date': Color(0xFFFF9800), // Colors.orange
    'select': Color(0xFF9C27B0), // Colors.purple
    'multi_select': Color(0xFF009688), // Colors.teal
    'duration': Color(0xFFFFC107), // Colors.amber
  };

  /// 属性类型兜底色（原 Colors.grey）。
  static const Color attributeTypeFallback = Color(0xFF9E9E9E);

  /// AI 模型类型身份色（原 ai_provider_detail 的 vision/text 区分）。
  static const Map<String, Color> modelType = {
    'vision': Color(0xFF9C27B0), // Colors.purple
    'text': Color(0xFF2196F3), // Colors.blue
  };

  /// 录入方式身份色（原 add_tab 的 4 个 pin 死 HEX，逐位平移）。
  static const Map<String, Color> entryMode = {
    'vision': Color(0xFF9356DC), // AI 识图
    'chat': Color(0xFF00B5D6), // AI 聊天
    'scan': Color(0xFFFF9F43), // 扫码
    'manual': Color(0xFF00D68F), // 手动
  };

  /// 图表系列循环色（统计页饼图/趋势图按序取用，身份色非语义色）。
  static const List<Color> chartSeries = [
    Color(0xFF2196F3), // blue
    Color(0xFF4CAF50), // green
    Color(0xFFFF9800), // orange
    Color(0xFF9C27B0), // purple
    Color(0xFFF44336), // red
    Color(0xFF009688), // teal
    Color(0xFFE91E63), // pink
    Color(0xFF3F51B5), // indigo
    Color(0xFFFFC107), // amber
    Color(0xFF00BCD4), // cyan
  ];
}
