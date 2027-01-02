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
    // v1.15.0 A2：与 chartSeries 同源换值（食品/药品/日用品/玩具文具/户外出行
    // 五色微调），注释统一为「浅页底 #FAFAF7 / 深底 #1E221E」双底实测。
    '食品': Color(0xFFAB8000), // amber  → 3.45 / 4.47
    '药品': Color(0xFF429846), // green  → 3.46 / 4.46
    '日用品': Color(0xFF0D89ED), // blue   → 3.45 / 4.47
    '数码': Color(0xFFAF2CC5), // purple → 5.03 / 3.06
    '美妆': Color(0xFFE91E63), // pink   → 4.16 / 3.71
    '书籍': Color(0xFF009688), // teal   → 3.51 / 4.39
    '衣物鞋包': Color(0xFF5364C3), // indigo → 5.05 / 3.05
    '玩具文具': Color(0xFFC37400), // orange → 3.45 / 4.47
    '家居工具': Color(0xFF8C6253), // brown  → 5.04 / 3.06
    '户外出行': Color(0xFF0094A7), // cyan   → 3.47 / 4.45
    '证件票据': Color(0xFFF33A00), // deepOrange → 3.71 / 4.16
  };

  /// 未分类物品的兜底身份色（原 Colors.grey 0xFF9E9E9E → 3.48:1）。
  static const Color categoryFallback = Color(0xFF828282);

  /// v1.15.3 C2：分类身份色深色双档（浅色表明度 +10%，保持色相与饱和度）。
  /// 对深色容器 #1E221E 实测对比度 4.12~7.70（全部 >=3:1），浅色继续用 [category]。
  static const Map<String, Color> categoryDark = {
    '食品': Color(0xFFDEA600),
    '药品': Color(0xFF57B65B),
    '日用品': Color(0xFF39A1F4),
    '数码': Color(0xFFC34DD7),
    '美妆': Color(0xFFEE4C83),
    '书籍': Color(0xFF00C9B6),
    '衣物鞋包': Color(0xFF7986D0),
    '玩具文具': Color(0xFFF69200),
    '家居工具': Color(0xFFA77B6B),
    '户外出行': Color(0xFF00C1DA),
    '证件票据': Color(0xFFFF5B27),
  };

  /// 深色兜底身份色（categoryFallback 明度 +10%）。
  static const Color categoryFallbackDark = Color(0xFF9E9E9E);

  /// 按当前主题亮度取分类身份色（深浅双档唯一入口）。
  static Color categoryFor(BuildContext context, String? category) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final table = dark ? categoryDark : AppDataPalette.category;
    final fallback = dark ? categoryFallbackDark : categoryFallback;
    return table[category] ?? fallback;
  }
  /// 属性 / 字段类型身份色（原 attribute_manager / category_edit 各自的表）。
  ///
  /// v1.15.4 W1：按 v1.15.0 A1 达标五色收口（原 Material 值浅底 1.56~2.99 不达标），
  /// 括号内为「浅页底 #FAFAF7 / 深底 #1E221E」实测；multi_select 原 teal 本已达标不动。
  /// v1.16 V1-5 A2 裁决：深底最低 3.06（select/家居工具），接受双底硬撑，
  /// 不建 attributeTypeDark 深色双档。
  static const Map<String, Color> attributeType = {
    'text': Color(0xFF0D89ED), // blue   3.45 / 4.47
    'number': Color(0xFF429846), // green  3.46 / 4.46
    'date': Color(0xFFC37400), // orange 3.45 / 4.47
    'select': Color(0xFFAF2CC5), // purple 5.03 / 3.06
    'multi_select': Color(0xFF009688), // teal   3.51 / 4.39
    'duration': Color(0xFFAB8000), // amber  3.45 / 4.47
  };

  /// 属性类型兜底色（原 Colors.grey 0xFF9E9E9E → 浅底 2.56 不达标，换 #868686：3.48 / 4.43）。
  static const Color attributeTypeFallback = Color(0xFF868686);

  /// 成员头像身份色（v1.9.10 A5）：按首字母 hash 稳定取色，深浅共用 HEX。
  /// 原 member_avatar.dart 的 6 个裸 Color 收口至此。
  /// v1.16 V1-5 A2：六色作头像底，白字实测 1.73~3.56（5 色 <3）；现码
  /// onAvatarColor 按亮度 >0.18 切深字 #1A1C19（实测 4.82~9.91 达标，
  /// #BA68C8 白字 3.56 按阈值切换）——勿改回统一白字。
  static const List<Color> memberAvatar = [
    Color(0xFFE57373), Color(0xFF64B5F6), Color(0xFF81C784),
    Color(0xFFFFB74D), Color(0xFFBA68C8), Color(0xFF4DB6AC),
  ];

  /// 屋主星标身份色（v1.9.10 A5）：原 `Colors.amber.shade600` 裸色收口。
  /// 屋主标识属身份色、深浅共用 pin HEX；memberAvatar 为无 context 的纯工具函数，
  /// 故不走 AppColors.warning 主题扩展（那需要 BuildContext）。
  /// v1.16 V1-5 A2：徽标白 shield 图标对底实测 2.49（图形 <3:1），图标改
  /// 深字色 #1A1C19 后 6.9 达标；身份色 HEX 不动。
  static const Color ownerBadge = Color(0xFFEF8C00);

  /// 功能图标身份色（v1.9.10 A5）。
  ///
  /// 「分享/导入/提醒/备份」等功能图标的强调色属身份色（非语义），深浅共用
  /// 同一 HEX；此前散落在 6 页的 `Colors.teal / amber.shade800 / blueGrey`
  /// 裸色统一收口到这里。容器**不 pin 淡底 HEX**（深色下会成白块，违反 P5），
  /// 一律由调用方用 `colorScheme.surfaceContainerLow` 承托、深浅自动适配。
  /// v1.16 V1-5 A2：作前景双底实测（浅页底 / 深底）share 3.51/4.39、
  /// import 4.05/3.80、backup 4.18/3.69，双底全 ≥3.5 达标，色值不动。
  static const Map<String, Color> functionIcon = {
    'share': Color(0xFF009688), // 原 Colors.teal
    'import': Color(0xFFB26A00), // 原 Colors.amber.shade800
    'backup': Color(0xFF607D8B), // 原 Colors.blueGrey
  };

  /// 功能分区图标绿（v1.11.7 P2：profile_tab 家庭协作/物品管理 7 处裸
  /// `Color(0xFF4CAF50)` 收口）。身份色、深浅共用 pin HEX。
  /// v1.15.4 W1：原 Material green 浅底仅 2.66:1，换 chartSeries 同源 #429846（3.46 / 4.46）。
  static const Color sectionIconGreen = Color(0xFF429846);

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
  /// - [tintSoft] = 0.12：常规身份色淡底（v1.15.4 W1 由 0.15 下调，与
  ///   [functionIconTint] 同值但语义不同：前者是身份色铺底、后者是功能图标铺底）
  /// 豁免与设计值见 redesign-vision.md §9 / §10.3 #6。
  static const double tintSubtle = 0.10;
  static const double tintSoft = 0.12;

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
  ///
  /// v1.15.0 A1：按 muse §A1 新板换值（原 Material 10 色中 7 色双底不达标），
  /// 括号内为「浅页底 #FAFAF7 / 深底 #1E221E」实测对比度，全部 ≥3.0:1。
  /// 分类维度优先取 [category] 身份色（见 stats_tab._getColors），此处只服务
  /// 空间 / 标签 / 二级饼图与自定义分类回退。
  static const List<Color> chartSeries = [
    Color(0xFF0D89ED), // blue   3.45 / 4.47（原 0xFF2196F3 浅底 2.99）
    Color(0xFF429846), // green  3.46 / 4.46（原 0xFF4CAF50 浅底 2.66）
    Color(0xFFC37400), // orange 3.45 / 4.47（原 0xFFFF9800 浅底 2.06）
    Color(0xFFAF2CC5), // purple 5.03 / 3.06（原 0xFF9C27B0 深底 2.56）
    Color(0xFFF44336), // red    3.52 / 4.38（不动）
    Color(0xFF009688), // teal   3.51 / 4.39（不动）
    Color(0xFFE91E63), // pink   4.16 / 3.71（不动）
    Color(0xFF5364C3), // indigo 5.05 / 3.05（原 0xFF3F51B5 深底 2.35）
    Color(0xFFAB8000), // amber  3.45 / 4.47（原 0xFFFFC107 浅底 1.56）
    Color(0xFF0094A7), // cyan   3.47 / 4.45（原 0xFF00BCD4 浅底 2.20）
  ];
}
