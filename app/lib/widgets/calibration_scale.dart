// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../theme/app_spacing.dart';
import '../theme/app_text.dart';

/// v1.15.3 C3：屏显实物尺寸标注 + 20mm 校准方块（屏显专用，不进 RepaintBoundary）。
///
/// 96dpi 下 20mm ≈ 75.6 逻辑像素；打印后以实体尺量 A4 拼版右下角 20mm 方块，
/// 应为 20±1mm。裁切线仅屏显辅助，不写入打印像素。
class CalibrationScale extends StatelessWidget {
  final String label;
  final bool showCutGuides;

  const CalibrationScale({
    super.key,
    required this.label,
    this.showCutGuides = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$label · 20mm 校准方块（屏显参考，打印后以尺量应为 20±1mm）',
          textAlign: TextAlign.center,
          style: AppText.bodySmall(context).copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: AppSpacing.xs),
        Container(
          width: 75.6,
          height: 75.6,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border.all(
              color: showCutGuides ? scheme.outline : scheme.outlineVariant,
              width: 1,
            ),
          ),
          child: Text(
            '20mm',
            style: AppText.bodySmall(context).copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

/// 热敏 footer 缩文案：保留核心语义与日期，避免 11 号字在 344 dots 内溢出。
String shortThermalFooter(String footer) {
  final cleaned = footer
      .replaceAll('扫码直达物品详情', '扫码直达')
      .replaceAll('扫码直达该空间', '扫码直达');
  return cleaned.length > 22 ? cleaned.substring(0, 22) : cleaned;
}
