import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../utils/image_decode_budget.dart';

/// v1.13.12 第 10 项（M-18）：带解码预算的本地图片（相机/相册刚选的图）。
///
/// 统一替代裸 `Image.file`：按展示尺寸 × devicePixelRatio 限制解码边长
/// （上限 [ImageDecodeBudget.maxDecodePx]），避免原图整张解码。
/// 只传宽度轴（按宽等比解码），同时传宽高会把非等比原图拉伸。
/// 全库禁止再新增裸 `Image.file`（见 image_decode_budget_test.dart 守卫）。
class BudgetedFileImage extends StatelessWidget {
  const BudgetedFileImage(
    this.file, {
    super.key,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
  });

  final File file;
  final double? width;
  final double? height;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    final decodeWidth = ImageDecodeBudget.cacheWidth(
      width: width,
      height: height,
      devicePixelRatio: dpr,
    );
    // 本 SDK 的 Image.file 用 cacheWidth/cacheHeight（旧名 memCacheWidth 已移除）
    return Image.file(
      file,
      width: width,
      height: height,
      fit: fit,
      cacheWidth: decodeWidth,
    );
  }
}
