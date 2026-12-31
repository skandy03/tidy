import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../../api/api_client.dart';
import '../../theme/app_spacing.dart';

/// v6：邀请码专用扫码页——只认 `tidy://join?c=XXXX` 二维码，
/// 纯文本二维码（微信里直接发 4 位码的场景也可以扫）返回原文。
/// 返回值：Navigator.pop(context, '4位码')。
class InviteScannerPage extends StatefulWidget {
  const InviteScannerPage({super.key});

  @override
  State<InviteScannerPage> createState() => _InviteScannerPageState();
}

class _InviteScannerPageState extends State<InviteScannerPage> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    formats: [BarcodeFormat.qrCode],
  );
  bool _hasScanned = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_hasScanned) return;
    final barcode = capture.barcodes.firstOrNull;
    final raw = barcode?.rawValue;
    if (raw == null || raw.isEmpty) return;
    _hasScanned = true;
    _controller.stop();
    // v1.15.4 W4：邀请扫码成功轻触觉
    HapticFeedback.selectionClick();

    final code = parseInviteCode(raw);
    if (code == null) {
      // 非邀请码内容：提示后继续扫
      _hasScanned = false;
      _controller.start();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('这不是简物邀请码，请扫屋主分享的加入二维码')),
      );
      return;
    }
    // v1.15.0 P1-3：跨服务器邀请——先提示目标服务器，确认后再加入
    final target = parseInviteServer(raw);
    final current = ApiClient.instance.baseUrl;
    if (target != null && !sameInviteServer(target, current)) {
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('来自其他服务器的邀请'),
          content: Text(
            '该邀请属于服务器 $target，你当前连接的是'
            '${current.isEmpty ? '（未设置）' : current}。\n\n'
            '需先切换到该服务器并重新登录后再加入；'
            '当前连接不变的情况下继续，会因服务器不一致而无法加入。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('继续加入'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (go != true) {
        _hasScanned = false;
        _controller.start();
        return;
      }
    }
    Navigator.pop(context, code);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('扫描加入二维码')),
      body: Stack(
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
          ),
          Align(
            alignment: Alignment.topCenter,
            child: SafeArea(
              child: Container(
                margin: const EdgeInsets.all(AppSpacing.lg),
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: 10),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.92), // alpha: 扫码面板浮层（豁免清单）
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: const Text('对准屋主分享的「邀请加入」二维码'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 解析 `tidy://join?c=XXXX`；纯 Base32 码文本也接受（手输场景的扫码变体）。
/// v1.13.12 第 1 项：新邀请码 6 位，存量 4 位仍兼容，故放宽为 4~8 位。
/// 返回 null 表示不是邀请码内容。
String? parseInviteCode(String raw) {
  final t = raw.trim();
  // v1.15.0 P1-3：容忍 payload 追加的 `&server=...`（向后兼容，旧码不带该参数）
  final m = RegExp(r'^tidy://join\?c=([2-9A-HJKM-NP-TV-Za-hjkm-np-tv-z]{4,8})(?:&.*)?$')
      .firstMatch(t);
  if (m != null) return m.group(1)!.toUpperCase();
  // 纯码文本（屋主直接把码截图/发文字的场景）
  if (RegExp(r'^[2-9A-HJKM-NP-TV-Za-hjkm-np-tv-z]{4,8}$').hasMatch(t)) {
    return t.toUpperCase();
  }
  return null;
}

/// v1.15.0 P1-3：解析 `tidy://join?c=XXXX&server=<encoded>` 的目标服务器；
/// 缺省/空串/非邀请链接一律 null（旧码无该参数）。
String? parseInviteServer(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null || uri.scheme != 'tidy' || uri.host != 'join') return null;
  final server = uri.queryParameters['server']?.trim() ?? '';
  return server.isEmpty ? null : server;
}

/// v1.15.0 P1-3：目标服务器与当前连接是否同一台（忽略大小写与末尾斜杠）。
bool sameInviteServer(String a, String b) {
  String norm(String s) => s.trim().replaceAll(RegExp(r'/+$'), '').toLowerCase();
  return norm(a) == norm(b);
}
