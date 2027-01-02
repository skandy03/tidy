// 全库统一 import flutter/material（SDK 3.47 起提示改用 material_ui，属全局既有 401 基线），
// 新文件不新增基线外 info。
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../../theme/app_icon_size.dart';
import '../../../theme/app_spacing.dart';

/// v1.13.12 第 6 项（§四-C.8）：只读角色「使用+1」门控。
///
/// 「使用+1」写的是物品属性（PUT /items/{id}/attributes，服务端 editor+ 闸），
/// 只读成员（viewer）读到的是只读页面，不应出现任何写入口。
/// `canEdit == false` 时返回空占位，调用方据此不渲染 trailing（标题行保持纯标题）。
class UsageIncrementButton extends StatelessWidget {
  const UsageIncrementButton({
    super.key,
    required this.canEdit,
    required this.onPressed,
  });

  final bool canEdit;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    if (!canEdit) return const SizedBox.shrink();
    return TextButton.icon(
      onPressed: onPressed,
      icon: const Icon(Icons.touch_app_outlined, size: AppIconSize.sm),
      label: const Text('使用+1'),
      // v1.16 V1-1c：compact 扣 8px，写 44 实际落 36。
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        minimumSize: const Size(0, 44),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      ),
    );
  }
}
