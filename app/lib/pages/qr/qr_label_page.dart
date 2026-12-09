import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

/// 二维码标签页：物品码 / 空间码共用。
///
/// 标签卡固定白底（保证扫码对比度），可渲染为 PNG 后分享/保存。
class QrLabelPage extends StatefulWidget {
  final String title; // AppBar 标题，如「物品标签」
  final String payload; // tidy://item/{id} 或 tidy://space/{id}
  final String name; // 物品名 / 空间名
  final String? subtitle; // 位置 / 家庭等说明行
  final String footer; // 扫码后的行为说明，如「扫码直达物品详情」

  const QrLabelPage({
    super.key,
    required this.title,
    required this.payload,
    required this.name,
    required this.footer,
    this.subtitle,
  });

  @override
  State<QrLabelPage> createState() => _QrLabelPageState();
}

class _QrLabelPageState extends State<QrLabelPage> {
  final GlobalKey _labelKey = GlobalKey();
  bool _isSharing = false;

  Future<void> _shareLabel() async {
    if (_isSharing) return;
    setState(() => _isSharing = true);
    try {
      final boundary = _labelKey.currentContext?.findRenderObject();
      if (boundary is! RenderRepaintBoundary) return;
      final image = await boundary.toImage(pixelRatio: 3);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return;
      final dir = await getTemporaryDirectory();
      final safeName = widget.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final file = File(
          '${dir.path}/tidy_label_${safeName}_${DateTime.now().millisecondsSinceEpoch}.png');
      await file.writeAsBytes(data.buffer.asUint8List());
      await Share.shareXFiles(
        [XFile(file.path)],
        text: '${widget.name} — ${widget.footer}',
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..removeCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('标签图已生成，可保存或打印张贴')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..removeCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('标签图生成失败，请重试')));
      }
    } finally {
      if (mounted) setState(() => _isSharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          IconButton(
            icon: _isSharing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.ios_share_outlined),
            tooltip: '分享标签图',
            onPressed: _shareLabel,
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            RepaintBoundary(
              key: _labelKey,
              child: Container(
                // 固定白底：二维码需要高对比度，深色模式下也不能反色
                color: Colors.white,
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.inventory_2_outlined,
                            size: 18, color: Color(0xFF3B6E5A)),
                        SizedBox(width: 6),
                        Text(
                          '简物 · 收纳标签',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF3B6E5A),
                            letterSpacing: 2,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    QrImageView(
                      data: widget.payload,
                      version: QrVersions.auto,
                      size: 220,
                      backgroundColor: Colors.white,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      widget.name,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1F2A25),
                      ),
                    ),
                    if (widget.subtitle != null &&
                        widget.subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        widget.subtitle!,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xFF5C615A),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF3F0),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        widget.footer,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF3B6E5A),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      widget.payload,
                      style: const TextStyle(
                        fontSize: 10,
                        color: Color(0xFF9AA39D),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _shareLabel,
                icon: const Icon(Icons.ios_share_outlined),
                label: const Text('分享 / 保存标签图'),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '打印后贴在实物或收纳箱外侧，App 内扫码即可直达',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
