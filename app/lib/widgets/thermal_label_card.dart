import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../services/thermal_printer_service.dart';
import '../theme/app_icon_size.dart';

/// v1.12.2 热敏专用 58mm 紧凑标签（203dpi / 384 dots 行宽）。
/// 独立版式，不缩放 QrLabelCard；白底黑字便于 1-bit 二值化与扫码。
class ThermalLabelCard extends StatelessWidget {
  /// 总宽 384 dots，左右各留白 20 dots（可用宽 344 dots）。
  static const int widthDots = 384;
  static const int heightDots = 340;
  static const int qrSizeDots = 200;

  final ThermalLabelSpec spec;
  final GlobalKey? boundaryKey;

  const ThermalLabelCard({
    super.key,
    required this.spec,
    this.boundaryKey,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      key: boundaryKey,
      child: Container(
        width: widthDots.toDouble(),
        height: heightDots.toDouble(),
        color: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            SizedBox(
              width: 344,
              child: Text(
                spec.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.black,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  height: 1.1,
                ),
              ),
            ),
            QrImageView(
              data: spec.payload,
              size: qrSizeDots.toDouble(),
              backgroundColor: Colors.white,
              gapless: true,
              errorStateBuilder: (_, _) => SizedBox(
                width: qrSizeDots.toDouble(),
                height: qrSizeDots.toDouble(),
                child: const Center(child: Icon(Icons.qr_code_outlined, size: AppIconSize.qr, color: Colors.black)),
              ),
            ),
            Column(
              children: [
                Text(
                  spec.shortCode.isNotEmpty ? spec.shortCode : '短码未生成',
                  maxLines: 1,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.black,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.5,
                    fontFamily: 'monospace',
                  ),
                ),
                if (spec.subtitle.isNotEmpty)
                  SizedBox(
                    width: 344,
                    child: Text(
                      spec.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.black, fontSize: 11, height: 1.2),
                    ),
                  ),
                if (spec.footer.isNotEmpty)
                  SizedBox(
                    width: 344,
                    child: Text(
                      spec.footer,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      // v1.15.3 C3：热敏不增高、不加母题角标、不侵入 QR 静区；
                      // footer 字号 10→11 并配合更短文案，QR 模块线宽 >=2 dots。
                      style: const TextStyle(color: Colors.black, fontSize: 11, height: 1.2),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
