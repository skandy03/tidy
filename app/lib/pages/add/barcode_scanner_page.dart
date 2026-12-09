import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/space_provider.dart';
import '../../providers/server_settings_provider.dart';
import '../../api/items_api.dart';
import '../../services/barcode_service.dart';
import '../../utils/app_navigation.dart';
import '../item/item_detail_page.dart';
import '../../api/books_api.dart';
import '../../api/book_transport.dart';
import '../../config/book_config.dart';

class BarcodeScannerPage extends StatefulWidget {
  /// 是否允许扫描 App 内二维码标签（tidy:// deep link）直达详情。
  /// 物品表单里的扫码框（填条码字段）应传 false，避免误触丢失表单状态。
  final bool allowDeepLink;

  /// 连续录入提示：上一件保存成功后重新打开相机时传入
  /// （如「已添加"XX"× 2」），在取景框顶部页内展示 2.5s，不遮挡取景中心。
  final String? successHint;

  const BarcodeScannerPage({
    super.key,
    this.allowDeepLink = true,
    this.successHint,
  });

  @override
  State<BarcodeScannerPage> createState() => _BarcodeScannerPageState();
}

class _BarcodeScannerPageState extends State<BarcodeScannerPage> with WidgetsBindingObserver {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    formats: [
      BarcodeFormat.ean13,
      BarcodeFormat.ean8,
      BarcodeFormat.upcA,
      BarcodeFormat.upcE,
      BarcodeFormat.qrCode,
    ],
  );
  bool _isProcessing = false;
  bool _hasScanned = false;
  String? _successHint;
  Timer? _successHintTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 连续录入：上一件保存成功后的页内提示，2.5s 自动消失（P1-6）
    _successHint = widget.successHint;
    if (_successHint != null) {
      _successHintTimer = Timer(
        const Duration(milliseconds: 2500),
        () {
          if (mounted) setState(() => _successHint = null);
        },
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _successHintTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_controller.value.hasCameraPermission) return;
    switch (state) {
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        _controller.stop();
        break;
      case AppLifecycleState.resumed:
        _controller.start();
        break;
      case AppLifecycleState.inactive:
        break;
    }
  }

  void _onBarcodeDetected(BarcodeCapture capture) {
    if (_isProcessing || _hasScanned) return;

    final barcode = capture.barcodes.firstOrNull;
    if (barcode == null || barcode.rawValue == null) return;

    _hasScanned = true;
    _controller.stop();

    _handleBarcode(barcode.rawValue!);
  }

  Future<void> _handleBarcode(String rawBarcode) async {
    setState(() => _isProcessing = true);

    // 简物二维码标签（tidy:// deep link）优先处理
    final deepLink = _parseTidyLink(rawBarcode);
    if (deepLink != null) {
      if (!widget.allowDeepLink) {
        _resumeScan('这是简物标签，请在「录入」页的扫码入口使用');
        return;
      }
      await _handleDeepLink(deepLink);
      return;
    }

    final settingsProvider = context.read<SettingsProvider>();
    final isbn = normalizeIsbn(rawBarcode);
    final looksIsbn13 = RegExp(r'^97[89][0-9]{10}$').hasMatch(isbn);

    // ISBN must be handled before isBarcodeConfigured: apizero is always
    // "configured", so falling through would silently send books to the
    // grocery product API.
    if (kUseBookService && looksIsbn13) {
      if (!isValidIsbn13(isbn)) {
        _resumeScan('不是有效的 ISBN-13，请重新扫描');
        return;
      }
      try {
        final book = await BooksApi(
          const BookMainTransport(),
          sourceConfig: settingsProvider.bookSourceConfig,
        ).lookup(isbn);
        if (!mounted) return;
        setState(() => _isProcessing = false);
        Navigator.pop(context, BarcodeScanResult(
          barcode: isbn,
          found: book?.found ?? false,
          name: (book?.title ?? '').isNotEmpty ? book!.title : isbn,
          authors: (book?.authors ?? []).isEmpty ? null : book!.authors.join('、'),
          publisher: (book?.publisher ?? '').isNotEmpty ? book!.publisher : null,
          category: '书籍',
          price: double.tryParse(book?.price ?? ''),
          description: (book?.intro ?? '').isNotEmpty ? _clip(book!.intro, 200) : null,
          coverUrl: book?.coverUrl,
          subcategory: (book?.subcategory ?? '').isNotEmpty ? book!.subcategory : null,
        ));
        return;
      } on BookSvcUnavailable catch (_) {
        if (!mounted) return;
        setState(() => _isProcessing = false);
        ScaffoldMessenger.of(context)
          ..removeCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text(kBookUnavailableMessage)));
        Navigator.pop(context, BarcodeScanResult(
          barcode: isbn,
          found: false,
          category: '书籍',
        ));
        return;
      } catch (_) {
        if (!mounted) return;
        setState(() => _isProcessing = false);
        Navigator.pop(context, BarcodeScanResult(
          barcode: isbn,
          found: false,
          category: '书籍',
        ));
        return;
      }
    }

    if (!settingsProvider.isBarcodeConfigured) {
      if (mounted) {
        setState(() => _isProcessing = false);
        Navigator.pop(context, BarcodeScanResult(barcode: rawBarcode, found: false));
      }
      return;
    }

    try {
      final result = await BarcodeService.queryBarcode(
        provider: settingsProvider.barcodeApiProvider,
        apiKey: settingsProvider.getBarcodeApiKey(settingsProvider.barcodeApiProvider),
        barcode: rawBarcode,
      );

      if (mounted) {
        setState(() => _isProcessing = false);
        Navigator.pop(context, BarcodeScanResult(
          barcode: result.barcode,
          found: result.found,
          name: result.name,
          brand: result.brand,
          manufacturer: result.manufacturer,
          spec: result.spec,
          price: result.price,
          category: result.category,
          description: result.description,
          imageUrl: result.imageUrl,
        ));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isProcessing = false);
        Navigator.pop(context, BarcodeScanResult(barcode: rawBarcode, found: false));
      }
    }
  }

  /// Reset BOTH guards. `_onBarcodeDetected` checks `_isProcessing || _hasScanned`,
  /// so resetting only one of them makes the camera stop reacting on the next scan.
  /// 解析 tidy://item/{id} / tidy://space/{id}；非本 App 标签返回 null。
  static _TidyLink? _parseTidyLink(String raw) {
    final match =
        RegExp(r'^tidy://(item|space)/([0-9a-fA-F-]{8,36})$').firstMatch(raw.trim());
    if (match == null) return null;
    return _TidyLink(kind: match.group(1)!, id: match.group(2)!);
  }

  Future<void> _handleDeepLink(_TidyLink link) async {
    try {
      if (link.kind == 'item') {
        final api = context.read<ServerSettingsProvider>().api;
        final item = await ItemsApi(api).get(link.id);
        if (!mounted) return;
        setState(() => _isProcessing = false);
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => ItemDetailPage(item: item)),
        );
        return;
      }
      // space：切到空间 Tab 并下钻到该空间
      final spaceProvider = context.read<SpaceProvider>();
      final ok = await spaceProvider.focusSpace(link.id);
      if (!mounted) return;
      if (!ok) {
        _resumeScan('未找到该空间，可能属于其他家庭或已删除');
        return;
      }
      setState(() => _isProcessing = false);
      Navigator.pop(context);
      AppNavigation.goToTab(1);
    } catch (_) {
      _resumeScan('标签对应的物品不存在或已删除');
    }
  }

  /// 保存成功页内提示（P1-6）：置顶不挡取景中心，相机页沿用黑底白字约定。
  Widget _buildSuccessHintBanner() {
    return Positioned(
      top: MediaQuery.paddingOf(context).top + 56,
      left: 16,
      right: 16,
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.check_circle_outline,
                  color: Colors.white, size: 18),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  _successHint!,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _resumeScan(String message) {
    if (!mounted) return;
    setState(() {
      _hasScanned = false;
      _isProcessing = false;
    });
    _controller.start();
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  static String _clip(String text, int max) =>
      text.length <= max ? text : text.substring(0, max);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onBarcodeDetected,
          ),
          _buildScanOverlay(),
          _buildCornerBrackets(),
          if (_isProcessing) _buildLoadingOverlay(),
          _buildTopBar(),
          if (_successHint != null) _buildSuccessHintBanner(),
          _buildBottomBar(),
        ],
      ),
    );
  }

  Widget _buildScanOverlay() {
    return ColorFiltered(
      colorFilter: ColorFilter.mode(
        Colors.black.withValues(alpha: 0.5),
        BlendMode.srcOut,
      ),
      child: Stack(
        children: [
          Container(
            decoration: const BoxDecoration(
              color: Colors.black,
              backgroundBlendMode: BlendMode.dstOut,
            ),
          ),
          Center(
            child: Container(
              width: 280,
              height: 160,
              decoration: BoxDecoration(
                // 说明：这是 srcOut 挖孔遮罩的形状，颜色本身不渲染（280x160 区域被
                // 打透显示相机画面）。改为白色避免误读为可见取景框；
                // 可见取景框是下方 _buildCornerBrackets 的 primary 角标。
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 可见取景框：四角 L 形角标，primary 色（原来只有挖孔遮罩，没有可见框）。
  Widget _buildCornerBrackets() {
    final color = Theme.of(context).colorScheme.primary;
    const size = 26.0;
    const stroke = 3.5;
    const radius = 12.0;
    Widget corner({required bool left, required bool top}) {
      return SizedBox(
        width: size,
        height: size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              top: top ? BorderSide(color: color, width: stroke) : BorderSide.none,
              bottom: !top ? BorderSide(color: color, width: stroke) : BorderSide.none,
              left: left ? BorderSide(color: color, width: stroke) : BorderSide.none,
              right: !left ? BorderSide(color: color, width: stroke) : BorderSide.none,
            ),
            borderRadius: BorderRadius.only(
              topLeft: left && top ? Radius.circular(radius) : Radius.zero,
              topRight: !left && top ? Radius.circular(radius) : Radius.zero,
              bottomLeft: left && !top ? Radius.circular(radius) : Radius.zero,
              bottomRight: !left && !top ? Radius.circular(radius) : Radius.zero,
            ),
          ),
        ),
      );
    }

    return IgnorePointer(
      child: Center(
        child: SizedBox(
          width: 280,
          height: 160,
          child: Stack(
            children: [
              Positioned(top: 0, left: 0, child: corner(left: true, top: true)),
              Positioned(top: 0, right: 0, child: corner(left: false, top: true)),
              Positioned(bottom: 0, left: 0, child: corner(left: true, top: false)),
              Positioned(bottom: 0, right: 0, child: corner(left: false, top: false)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        child: Row(
          children: [
            IconButton(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close_outlined, color: Colors.white, size: 28),
            ),
            const Expanded(
              child: Text(
                '扫描商品条码',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(width: 48),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomBar() {
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        child: Container(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const Text(
                '将条码放入框内，自动识别',
                style: TextStyle(color: Colors.white70, fontSize: 14),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _buildActionButton(
                    icon: Icons.flash_off_outlined,
                    activeIcon: Icons.flash_on_outlined,
                    label: '闪光灯',
                    isActive: false,
                    onTap: () => _controller.toggleTorch(),
                  ),
                  _buildActionButton(
                    icon: Icons.camera_rear_outlined,
                    activeIcon: Icons.camera_front_outlined,
                    label: '翻转',
                    isActive: false,
                    onTap: () => _controller.switchCamera(),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActionButton({
    required IconData icon,
    required IconData activeIcon,
    required String label,
    required bool isActive,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          children: [
            Icon(
              isActive ? activeIcon : icon,
              color: Colors.white,
              size: 28,
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadingOverlay() {
    return Container(
      color: Colors.black54,
      child: Center(
        child: Card(
          margin: const EdgeInsets.all(32),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                const Text(
                  '正在查询商品信息...',
                  style: TextStyle(fontSize: 16),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TidyLink {
  final String kind; // 'item' | 'space'
  final String id;
  const _TidyLink({required this.kind, required this.id});
}

class BarcodeScanResult {
  final String barcode;
  final bool found;
  final String? name;
  final String? brand;
  final String? manufacturer;
  final String? spec;
  final double? price;
  final String? category;
  final String? description;
  final String? imageUrl;
  // Book-only fields. Optional so all existing product call sites stay valid.
  final String? authors;
  final String? publisher;
  final String? coverUrl;
  final String? subcategory;

  BarcodeScanResult({
    required this.barcode,
    required this.found,
    this.name,
    this.brand,
    this.manufacturer,
    this.spec,
    this.price,
    this.category,
    this.description,
    this.imageUrl,
    this.authors,
    this.publisher,
    this.coverUrl,
    this.subcategory,
  });
}
