import 'package:flutter/material.dart';

import 'remote_image.dart';

/// 统一全屏照片预览。所有调用方都位于 MultiProvider 树内，
/// 因此弹窗里的 RemoteImage 能正常读取 SettingsProvider。
///
/// v1.9.7 O 组：可选 urlBuilder 供孤儿图走 owner-only 端点；普通物品/空间预览不传，
/// 行为不变（仍走 /api/images）。
Future<void> showPhotoPreview(
  BuildContext context,
  String imagePath, {
  String Function(String file, ImageTier tier)? urlBuilder,
}) {
  final size = MediaQuery.of(context).size;
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black,
    builder: (dialogContext) => GestureDetector(
      onTap: () => Navigator.of(dialogContext).pop(),
      behavior: HitTestBehavior.opaque,
      child: Center(
        child: InteractiveViewer(
          child: RemoteImage(
            imageFile: imagePath,
            tier: ImageTier.medium,
            width: size.width,
            height: size.height,
            fit: BoxFit.contain,
            respectDataSaver: false,
            urlBuilder: urlBuilder,
          ),
        ),
      ),
    ),
  );
}
