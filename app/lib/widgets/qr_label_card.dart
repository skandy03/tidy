import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../theme/app_spacing.dart';
import 'brand_motif.dart';

/// 标签卡公共组件（v1.7.22 U3③ 版式重排）：单张标签页与打印中心共用，
/// 禁止任何一处复制本布局。
///
/// 打印物专用固定色板，不参与主题收口；与深色模式无关。
/// 固定色板：墨 `#1F2A25` / 灰 `#5C615A` / 绿 `#3B6E5A` / pill 底 `#EFF3F0`。
///
/// 版式（自上而下）：名称 18/w600 墨色（maxLines 2 居中）→ 16 间距 →
/// 二维码 220 → 副标题 13 灰 → footer pill（绿底绿字）→ 短码行
/// （fontSize 12 / letterSpacing 4 / 居中 / 灰，快递单号样式）。
class QrLabelCard extends StatelessWidget {
  final String name; // 物品名 / 空间名
  final String payload; // 二维码内容（tidy://bind/{code} 或降级 UUID 深链）
  final String? subtitle; // 位置 / 家庭说明行
  final String footer; // 扫码后的行为说明，如「扫码直达物品详情 · 2026-12-10」
  final String? shortCode; // 非空显示短码行；空（降级 UUID 场景）则底部显 payload

  const QrLabelCard({
    super.key,
    required this.name,
    required this.payload,
    required this.footer,
    this.subtitle,
    this.shortCode,
  });

  @override
  Widget build(BuildContext context) {
    final hasShortCode = shortCode != null && shortCode!.isNotEmpty;
    // v1.7.25 P2-2：打印载体是纯展示、非交互控件，给整体语义标签，
    // 让读屏读出「标签摘要」而非逐段无名字号文本；固定白底印刷特例不动。
    return Semantics(
      label: '标签：$name${hasShortCode ? '，短码 $shortCode' : ''}',
      child: Stack(
        children: [
          Container(
      // 固定白底：二维码需要高对比度，深色模式下也不能反色
      color: Colors.white,
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            name,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              // AppText 保留：打印标签固定物理尺寸+墨色，跨主题一致
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: Color(0xFF1F2A25),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          QrImageView(
            data: payload,
            version: QrVersions.auto,
            size: 220,
            backgroundColor: Colors.white,
          ),
          if (subtitle != null && subtitle!.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.lg),
            Text(
              subtitle!,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                // AppText 保留：打印标签固定物理尺寸+墨色，跨主题一致
                fontSize: 13,
                color: Color(0xFF5C615A),
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: AppSpacing.xs),
            decoration: BoxDecoration(
              color: const Color(0xFFEFF3F0),
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
            child: Text(
              footer,
              style: const TextStyle(
                // AppText 保留：打印标签固定物理尺寸+墨色，跨主题一致
                fontSize: 11,
                color: Color(0xFF3B6E5A),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (hasShortCode)
            Text(
              shortCode!,
              style: const TextStyle(
                // AppText 保留：打印标签固定物理尺寸+墨色，跨主题一致
                fontSize: 12,
                // AppText 保留：打印短码专用字距，不套 role
                letterSpacing: 4,
                color: Color(0xFF5C615A),
              ),
            )
          else
            // v1.7.26 P2-9：降级 UUID 深链对比度 2.59:1 → 6.34:1（真短码上处已达标不动）
            // AppText 保留：打印标签固定物理尺寸+墨色，跨主题一致
            Text(
              payload,
              style: const TextStyle(
                fontSize: 12,
                color: Color(0xFF5C615A),
              ),
            ),
        ],
      ),
          ),
          // v1.15.3 C3：20dp 母题角标进 RepaintBoundary，位于左上空白处，
          // 不占名称行、不侵入下方二维码静区；固定印刷墨绿，与打印色板同源。
          const Positioned(
            left: 8,
            top: 8,
            child: BrandMotif(
              variant: BrandMotifVariant.jarCheck,
              size: 20,
              color: Color(0xFF3B6E5A),
              strokeWidth: 6.0,
            ),
          ),
        ],
      ),
    );
  }
}
