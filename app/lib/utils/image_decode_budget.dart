/// v1.13.12 第 10 项（M-18）：图片解码内存预算。
///
/// 相机/相册原图动辄 4000×3000（解码后约 48MB/张），预览位若直接解原图，
/// 多图页会把内存顶上去。统一按「展示尺寸 × devicePixelRatio」算解码边长，
/// 并钳到 [maxDecodePx]（1600px）上限。
class ImageDecodeBudget {
  const ImageDecodeBudget._();

  /// 解码边长上限（像素）：1600×1600 解码内存约 10MB，远低于原图。
  static const int maxDecodePx = 1600;

  /// 把展示逻辑尺寸换算成解码物理像素，并钳到上限。
  /// 未知（null / 非有限 / 非正数）返回 null。
  static int? decodePx(double? logical, double devicePixelRatio) {
    if (logical == null || !logical.isFinite || logical <= 0) return null;
    if (!devicePixelRatio.isFinite || devicePixelRatio <= 0) return null;
    final px = (logical * devicePixelRatio).round();
    if (px <= 0) return null;
    return px > maxDecodePx ? maxDecodePx : px;
  }

  /// 解码缓存宽度：优先按展示宽度，宽度未知（如 `double.infinity` 占满行宽）
  /// 时退回展示高度，两者都未知时用上限。
  static int cacheWidth({
    double? width,
    double? height,
    required double devicePixelRatio,
  }) {
    return decodePx(width, devicePixelRatio) ??
        decodePx(height, devicePixelRatio) ??
        maxDecodePx;
  }
}
