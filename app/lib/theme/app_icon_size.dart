/// 图标尺寸 token（v1.13.2 批次 3 建立，v1.14.3 R23② 扩展至 §3.3 全档）。
///
/// 仅约束 `Icon(..., size:)` 参数，不覆盖 `_buildAvatarStack(size:)`、
/// `BoxConstraints` 等非 Icon 尺寸参数；`10/11→micro(12)`、`22→lg(24)`
/// 为 ≤2dp 栅格归整，其余档位逐位不变。
abstract final class AppIconSize {
  static const double micro = 12;
  static const double badge = 14;
  static const double xs = 16;
  static const double sm = 18;
  static const double md = 20;
  static const double lg = 24;
  static const double action = 28;
  static const double section = 32;
  static const double feature = 36;
  static const double notice = 40;
  static const double empty = 48;
  static const double placeholder = 56;
  static const double display = 64;
  static const double qr = 80;
}
