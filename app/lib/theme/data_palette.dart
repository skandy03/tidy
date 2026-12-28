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
  ///
  /// v1.13.11 第 12 项（a11y）：7 个色值原对浅页底 `0xFFF3F4EF` 对比度 <3:1
  /// （食品 1.47 / 药品 2.51 / 日用品 2.83 / 玩具文具 1.95 / 户外出行 2.08 /
  /// 证件票据 2.86 / 兜底 2.42），图标在浅色页底上糊成一片。按 HSL 只降明度、
  /// 保持色相与饱和度，调到对浅页底 ≥3.4:1（对纯白 ≥3.8:1）。
  ///
  /// 另有 3 个色（数码 2.56 / 衣物鞋包 2.35 / 家居工具 2.46）在浅底本已达标，
  /// 但对深色容器 `0xFF1E221E` 不足 3:1 —— 分类图标在深色主题下同样以该色作
  /// 前景，故按 HSL 只提明度调到深底 ≥3:1（浅底仍 ≥4.7:1）。
  /// 现全部 11 色 + 兜底色：浅页底 ≥3.4:1、纯白 ≥3.8:1、深底 ≥3.0:1。
  static const Map<String, Color> category = {
    '食品': Color(0xFFA57C00), // 原 amber 0xFFFFC107 → 3.46:1
    '药品': Color(0xFF409343), // 原 green 0xFF4CAF50 → 3.47:1
    '日用品': Color(0xFF0C84E4), // 原 blue 0xFF2196F3 → 3.49:1
    '数码': Color(0xFFAF2CC5), // 原 purple 0xFF9C27B0（深底仅 2.56）→ 3.06:1
    '美妆': Color(0xFFE91E63), // pink（3.93:1 原样）
    '书籍': Color(0xFF009688), // teal（3.32:1 原样）
    '衣物鞋包': Color(0xFF5364C3), // 原 indigo 0xFF3F51B5（深底仅 2.35）→ 3.05:1
    '玩具文具': Color(0xFFBD7000), // 原 orange 0xFFFF9800 → 3.47:1
    '家居工具': Color(0xFF8C6253), // 原 brown 0xFF795548（深底仅 2.46）→ 3.06:1
    '户外出行': Color(0xFF008FA1), // 原 cyan 0xFF00BCD4 → 3.49:1
    '证件票据': Color(0xFFF33A00), // 原 deepOrange 0xFFFF5722 → 3.51:1
  };

  /// 未分类物品的兜底身份色（原 Colors.grey 0xFF9E9E9E → 3.48:1）。
  static const Color categoryFallback = Color(0xFF828282);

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

  /// 成员头像身份色（v1.9.10 A5）：按首字母 hash 稳定取色，深浅共用 HEX。
  /// 原 member_avatar.dart 的 6 个裸 Color 收口至此。
  static const List<Color> memberAvatar = [
    Color(0xFFE57373), Color(0xFF64B5F6), Color(0xFF81C784),
    Color(0xFFFFB74D), Color(0xFFBA68C8), Color(0xFF4DB6AC),
  ];

  /// 屋主星标身份色（v1.9.10 A5）：原 `Colors.amber.shade600` 裸色收口。
  /// 屋主标识属身份色、深浅共用 pin HEX；memberAvatar 为无 context 的纯工具函数，
  /// 故不走 AppColors.warning 主题扩展（那需要 BuildContext）。
  static const Color ownerBadge = Color(0xFFEF8C00);

  /// 功能图标身份色（v1.9.10 A5）。
  ///
  /// 「分享/导入/提醒/备份」等功能图标的强调色属身份色（非语义），深浅共用
  /// 同一 HEX；此前散落在 6 页的 `Colors.teal / amber.shade800 / blueGrey`
  /// 裸色统一收口到这里。容器**不 pin 淡底 HEX**（深色下会成白块，违反 P5），
  /// 一律由调用方用 `colorScheme.surfaceContainerLow` 承托、深浅自动适配。
  static const Map<String, Color> functionIcon = {
    'share': Color(0xFF009688), // 原 Colors.teal
    'import': Color(0xFFB26A00), // 原 Colors.amber.shade800
    'backup': Color(0xFF607D8B), // 原 Colors.blueGrey
  };

  /// 功能分区图标绿（v1.11.7 P2：profile_tab 家庭协作/物品管理 7 处裸
  /// `Color(0xFF4CAF50)` 收口）。身份色、深浅共用 pin HEX（原 Material green）。
  static const Color sectionIconGreen = Color(0xFF4CAF50);

  /// 身份色淡底统一 alpha（v1.11.7 裁决 2）。
  ///
  /// 此前全库 `withValues(alpha:)` 出现 0.08/0.10/0.12/0.15 四种值并存，
  /// 功能图标（share/import/backup）或身份色要做「淡底承托」时无统一口径。
  /// 本 token 固定 0.12：功能图标淡底统一走
  /// `color.withValues(alpha: AppDataPalette.functionIconTint)`。
  /// 其余手写派生色（状态横幅 / 分类属性淡填充 / 相机覆盖层）按逃逸处理，
  /// 不开无条件豁免——不在此统一。
  static const double functionIconTint = 0.12;

  /// 淡底分桶（v1.13.2 批次 3）：把散落的 0.08 / 0.10 / 0.12 / 0.14 / 0.15
  /// 收敛为三个语义档，不新增 ThemeExtension 颜色字段、不改任何 pin HEX：
  /// - [tintSubtle] = 0.10：极轻淡底（原 0.08 / 0.10 / 0.1）
  /// - [functionIconTint] = 0.12：功能图标 / 状态徽标淡底
  /// - [tintSoft] = 0.15：常规身份色淡底（原 0.14 / 0.15）
  /// 豁免与设计值见 redesign-vision.md §9 / §10.3 #6。
  static const double tintSubtle = 0.10;
  static const double tintSoft = 0.15;

  /// 家庭动态「动作类型」语义分桶（v1.9.10 A2）。
  ///
  /// 与上面几张身份色表不同：动作是**语义**（新增/修改/移动/删除/同步），
  /// 深浅两态必须可辨，故不 pin 死 HEX，只存 ColorScheme role 名，
  /// 由消费方按 `switch` 解析到 `colorScheme.*` / `AppColors.warning`。
  /// 页内彩色收敛到 primary / warning / error 三色 + onSurfaceVariant 中性。
  static const Map<String, String> activityAction = {
    'item_add': 'primary',
    'item_update': 'onSurfaceVariant',
    'item_move': 'warning',
    'item_move_out': 'warning',
    'item_trash': 'error',
    'default': 'onSurfaceVariant',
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
