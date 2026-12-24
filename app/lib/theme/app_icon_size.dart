/// 图标尺寸 token（v1.13.2 批次 3，§3.3 尺寸阶梯）。
///
/// 主图标 20 / 24 / 64dp，徽章与内联图标 16 / 18dp；
/// 仅约束 `Icon(..., size:)` 参数，不覆盖 `_buildAvatarStack(size:)`、
/// `BoxConstraints` 等非 Icon 尺寸参数。
abstract final class AppIconSize {
  static const double xs = 16;
  static const double sm = 18;
  static const double md = 20;
  static const double lg = 24;
  static const double display = 64;
}
