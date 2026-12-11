import 'dart:io';

import 'package:flutter_image_compress/flutter_image_compress.dart';

/// 图片方向调整服务（v1.8.3 F）。
///
/// 零新依赖：复用 flutter_image_compress 的 rotate 参数做字节级旋转。
/// 旋转后写入 targetPath（不覆写源文件，由调用方决定预览/上传策略）。
class ImageRotate {
  ImageRotate._();

  /// 顺时针旋转 [turns] × 90°，返回旋转后文件路径。
  ///
  /// [targetPath] 必须与 [sourcePath] 不同（compressAndGetFile 不允许同路径覆写）。
  /// [autoCorrectionAngle] 先应用 EXIF 方向再旋转，保证「转一次 = 视觉顺时针 90°」。
  static Future<String> rotate90({
    required String sourcePath,
    required String targetPath,
    int turns = 1,
  }) async {
    final result = await FlutterImageCompress.compressAndGetFile(
      sourcePath,
      targetPath,
      rotate: (90 * turns) % 360,
      quality: 90,
      autoCorrectionAngle: true,
      format: CompressFormat.jpeg,
    );
    if (result == null) {
      throw StateError('图片旋转失败：压缩器未产出文件');
    }
    return result.path;
  }

  /// 读取文件字节；异常原样抛出由调用方提示。
  static Future<File> writeBytes(List<int> bytes, String path) async {
    final f = File(path);
    await f.writeAsBytes(bytes, flush: true);
    return f;
  }
}
