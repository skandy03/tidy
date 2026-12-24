/// 4pt 栅格间距与圆角 token（redesign-vision.md §3.1 / §3.2）。
///
/// 页面所有纵向节奏与卡片内边距都应由这些 token 组合而成，禁止继续新增
/// 手写 `SizedBox(height:)` / `EdgeInsets.all(奇数)`。
class AppSpacing {
  const AppSpacing._();

  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;

  /// 列表左右安全边距，与 [lg] 同值但语义独立，便于统一调整。
  static const double gutter = 16;
}

/// 圆角 token。
class AppRadius {
  const AppRadius._();

  /// 进度条端点、属性色条容器（v1.13.1 批次 1 补）。
  static const double xxs = 2;

  /// 小徽章、预览容器、内嵌块（v1.13.1 批次 1 补）。
  static const double xs = 4;

  /// 缩略图、小徽章、内嵌块。
  static const double sm = 8;

  /// 输入框、小卡片、进度条端点。
  static const double md = 12;

  /// 物品卡、统计卡、对话框、弹层。
  static const double lg = 16;

  /// 搜索栏、Chip、状态徽章、数量步进器。
  static const double pill = 999;
}
