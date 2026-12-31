import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import '../../api/api_client.dart';
import '../../api/codes_api.dart';
import '../../providers/item_provider.dart';
import '../../providers/house_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/family_barcode_provider.dart';
import '../../providers/space_provider.dart';
import '../../providers/server_settings_provider.dart';
import '../../api/items_api.dart';
import '../../models/models.dart';
import '../../services/barcode_service.dart';
import '../../services/book_local_fallback.dart';
import '../../utils/app_navigation.dart';
import '../../widgets/space_target_selector.dart';
import '../../theme/app_text.dart';
import '../item/item_detail_page.dart';
import '../../api/books_api.dart';
import '../../api/book_transport.dart';
import '../../config/book_config.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_icon_size.dart';

/// 扫码模式（v1.7.22 C1）：查物（原商品查价/深链直达）与移库。
enum ScannerMode { lookup, move }

class BarcodeScannerPage extends StatefulWidget {
  /// 是否允许扫描 App 内二维码标签（tidy:// deep link）直达详情。
  /// 物品表单里的扫码框（填条码字段）应传 false，避免误触丢失表单状态。
  final bool allowDeepLink;

  /// 连续录入提示：上一件保存成功后重新打开相机时传入
  /// （如「已添加"XX"× 2」），在取景框顶部页内展示 2.5s，不遮挡取景中心。
  final String? successHint;

  /// 初始模式：默认查物；移库入口传 ScannerMode.move。
  /// allowDeepLink:false（表单录入）时强制 lookup，两能力互斥。
  final ScannerMode initialMode;

  const BarcodeScannerPage({
    super.key,
    this.allowDeepLink = true,
    this.successHint,
    this.initialMode = ScannerMode.lookup,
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
  late ScannerMode _mode = widget.allowDeepLink ? widget.initialMode : ScannerMode.lookup;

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
    // v1.15.4 W4：扫码成功轻触觉（与 quantity_actions 的 selectionClick 同口径）
    HapticFeedback.selectionClick();

    _handleBarcode(barcode.rawValue!);
  }

  Future<void> _handleBarcode(String rawBarcode) async {
    setState(() => _isProcessing = true);

    // 简物二维码标签（tidy:// deep link / bind 短码）优先处理，bind 最优先按模式分派
    final deepLink = _parseTidyLink(rawBarcode);
    if (deepLink != null) {
      if (!widget.allowDeepLink) {
        _resumeScan('这是简物标签，请在「录入」页的扫码入口使用');
        return;
      }
      if (deepLink.kind == 'bind') {
        if (_mode == ScannerMode.lookup) {
          await _handleBindLink(deepLink.id);
        } else {
          await _handleMoveBindLink(deepLink.id);
        }
        return;
      }
      if (_mode == ScannerMode.lookup) {
        await _handleDeepLink(deepLink);
        return;
      }
      // move 模式：物品深链 → 移库；空间深链 → D-5 提示（空间不支持扫码移库）
      await _handleMoveLink(deepLink);
      return;
    }

    // move 模式屏蔽商品查价/ISBN 分支（C2）
    if (_mode == ScannerMode.move) {
      _resumeScan('移库模式请扫描简物标签');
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
      // v1.12.2：仅主服务不可用/解析失败（BookSvcUnavailable 或 lookup 返回 null）
      // 才转本机免 Key 兜底；服务端 found=false 视为查无，不重复打豆瓣/OpenLibrary。
      final allowLocalFallback = settingsProvider.bookLocalFallback;
      Future<BookLookup?> tryLocalFallback() {
        if (!allowLocalFallback) return Future.value(null);
        final service = BookLocalFallbackService();
        return service.lookup(isbn).whenComplete(service.close);
      }
      void finishBookScan(BookLookup? book, {String? source}) {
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
          source: source,
        ));
      }
      try {
        final book = await BooksApi(
          const BookMainTransport(),
          sourceConfig: settingsProvider.bookSourceConfig,
        ).lookup(isbn);
        if (!mounted) return;
        if (book == null) {
          final fallback = await tryLocalFallback();
          if (!mounted) return;
          if (fallback != null) {
            finishBookScan(fallback, source: '本机兜底');
            return;
          }
        }
        finishBookScan(book);
        return;
      } on BookSvcUnavailable catch (_) {
        if (!mounted) return;
        final fallback = await tryLocalFallback();
        if (!mounted) return;
        if (fallback != null) {
          finishBookScan(fallback, source: '本机兜底');
          return;
        }
        setState(() => _isProcessing = false);
        ScaffoldMessenger.of(context)
          ..removeCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text(kBookUnavailableMessage)));
        Navigator.pop(context, BarcodeScanResult(
          barcode: isbn,
          found: false,
          category: '书籍',
          source: null,
        ));
        return;
      } catch (_) {
        if (!mounted) return;
        setState(() => _isProcessing = false);
        Navigator.pop(context, BarcodeScanResult(
          barcode: isbn,
          found: false,
          category: '书籍',
          source: null,
        ));
        return;
      }
    }

    // v1.12.0 C3：双路编排——本机线路与服务器线路各自独立开关。
    final familyBarcode = context.read<FamilyBarcodeProvider>();
    final houseId = context.read<HouseProvider>().currentHouse?.id;
    final useLocal = settingsProvider.barcodeUseLocal &&
        settingsProvider.isLocalBarcodeAvailable;
    final useServer = settingsProvider.barcodeUseServer &&
        familyBarcode.configured &&
        houseId != null &&
        houseId.isNotEmpty;
    if (!useLocal && !useServer) {
      if (mounted) {
        setState(() => _isProcessing = false);
        Navigator.pop(context, BarcodeScanResult(
          barcode: rawBarcode,
          found: false,
          source: null,
        ));
      }
      return;
    }

    try {
      final api = context.read<ApiClient>();
      final result = await BarcodeService.queryBarcodeDual(
        barcode: rawBarcode,
        useLocal: useLocal,
        useServer: useServer,
        provider: settingsProvider.barcodeApiProvider,
        backupProvider: settingsProvider.barcodeBackupProvider,
        apiKey: settingsProvider.getBarcodeApiKey(settingsProvider.barcodeApiProvider),
        backupApiKey: settingsProvider.getBarcodeApiKey(settingsProvider.barcodeBackupProvider),
        intlMasterEnabled: settingsProvider.barcodeIntlMasterEnabled,
        intlEnabled: settingsProvider.barcodeIntlFallbackEnabled,
        upcEnabled: settingsProvider.barcodeUpcitemdbEnabled,
        serverAvailable: useServer,
        proxyCall: (code) async => await api.post('/api/barcode/proxy', {
          'house_id': houseId,
          'barcode': code,
        }) as Map<String, dynamic>?,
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
          source: result.source,
        ));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isProcessing = false);
        Navigator.pop(context, BarcodeScanResult(
          barcode: rawBarcode,
          found: false,
          source: null,
        ));
      }
    }
  }

  /// Reset BOTH guards. `_onBarcodeDetected` checks `_isProcessing || _hasScanned`,
  /// so resetting only one of them makes the camera stop reacting on the next scan.
  /// 解析 tidy://item/{id} / tidy://space/{id} / tidy://bind/{4位短码}；非本 App 标签返回 null。
  static _TidyLink? _parseTidyLink(String raw) {
    final match =
        RegExp(r'^tidy://(item|space)/([0-9a-fA-F-]{8,36})$').firstMatch(raw.trim());
    if (match != null) {
      return _TidyLink(kind: match.group(1)!, id: match.group(2)!);
    }
    // v1.7.22 bind 短码：4 位 Crockford Base32（字符集不含 0/O/1/I/L/U）
    final bind =
        RegExp(r'^tidy://bind/([23456789A-HJKM-NP-TV-Z]{4})$').firstMatch(raw.trim());
    if (bind != null) {
      return _TidyLink(kind: 'bind', id: bind.group(1)!);
    }
    return null;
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

  /// C4 lookup 模式扫到 bind 短码：解析后直达（纯跳转，打印时已绑定无需确认）。
  Future<void> _handleBindLink(String code) async {
    try {
      final resolved = await CodesApi(ApiClient.instance).resolveCode(code);
      if (!mounted) return;
      if (!resolved.found) {
        _resumeScan('标签未绑定，请在物品/空间详情页重新生成标签');
        return;
      }
      if (resolved.type == 'item') {
        // D-1 归属校验（v1.7.25）：服务端 resolve 已按"我是成员的家庭"过滤
        // （`server/app/routers/codes.py` 的 `resolve_code`），跨家庭同码不会再返回别家；客户端仍比对
        // resolved.houseId 与当前家庭作兜底，防止打开别家物品详情。
        final currentHouseId = context.read<HouseProvider>().currentHouse?.id;
        final refuse = shortCodeOwnershipMessage(
          resolvedHouseId: resolved.houseId,
          currentHouseId: currentHouseId,
          action: '打开',
        );
        if (refuse != null) {
          _resumeScan(refuse);
          return;
        }
        final api = context.read<ServerSettingsProvider>().api;
        final item = await ItemsApi(api).get(resolved.id!);
        if (!mounted) return;
        setState(() => _isProcessing = false);
        ScaffoldMessenger.of(context)
          ..removeCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('标签已绑定，直达物品')));
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => ItemDetailPage(item: item)),
        );
        return;
      }
      // space（v1.8.1 U1：与 item 分支对称的归属校验——服务端 resolve 已按
      // "我是成员的家庭"过滤（`server/app/routers/codes.py` 的 `resolve_code`），跨家庭同码不再返回；
      // 客户端仍比对 resolved.houseId 作兜底，防止 focus 切到别家空间）
      final currentHouseId = context.read<HouseProvider>().currentHouse?.id;
      final refuse = shortCodeOwnershipMessage(
        resolvedHouseId: resolved.houseId,
        currentHouseId: currentHouseId,
        action: '打开',
      );
      if (refuse != null) {
        _resumeScan(refuse);
        return;
      }
      final spaceProvider = context.read<SpaceProvider>();
      final ok = await spaceProvider.focusSpace(resolved.id!);
      if (!mounted) return;
      if (!ok) {
        _resumeScan('未找到该空间，可能属于其他家庭或已删除');
        return;
      }
      setState(() => _isProcessing = false);
      Navigator.pop(context);
      AppNavigation.goToTab(1);
    } catch (_) {
      _resumeScan('标签解析失败，请重试');
    }
  }

  /// C2 move 模式扫到 bind 短码：先 resolve 再按类型分派（item 移库 / space D-5 提示）。
  Future<void> _handleMoveBindLink(String code) async {
    try {
      final resolved = await CodesApi(ApiClient.instance).resolveCode(code);
      if (!mounted) return;
      if (!resolved.found) {
        _resumeScan('标签未绑定，无法移库');
        return;
      }
      if (resolved.type == 'space') {
        _resumeScan('请扫描物品标签移库，空间移库请到层级页');
        return;
      }
      // D-1 归属校验（v1.7.25）：移库模式同样拒绝跨家庭物品标签。
      final currentHouseId = context.read<HouseProvider>().currentHouse?.id;
      final refuse = shortCodeOwnershipMessage(
        resolvedHouseId: resolved.houseId,
        currentHouseId: currentHouseId,
        action: '移库',
      );
      if (refuse != null) {
        _resumeScan(refuse);
        return;
      }
      final api = context.read<ServerSettingsProvider>().api;
      final item = await ItemsApi(api).get(resolved.id!);
      if (!mounted) return;
      await _moveItemToSpace(item);
    } catch (_) {
      _resumeScan('标签解析失败，请重试');
    }
  }

  /// C3 move 模式：UUID 深链（旧标签）同样支持移库；空间标签走 D-5 提示。
  Future<void> _handleMoveLink(_TidyLink link) async {
    if (link.kind == 'space') {
      _resumeScan('请扫描物品标签移库，空间移库请到层级页');
      return;
    }
    try {
      final api = context.read<ServerSettingsProvider>().api;
      final item = await ItemsApi(api).get(link.id);
      if (!mounted) return;
      await _moveItemToSpace(item);
    } catch (_) {
      _resumeScan('标签对应的物品不存在或已删除');
    }
  }

  /// 移库：跨家庭选位置弹层（D-6 A）→ moveItem（targetHouseId 已支持）→ 继续扫。
  Future<void> _moveItemToSpace(Item item) async {
    final spaceProvider = context.read<SpaceProvider>();
    final houseProvider = context.read<HouseProvider>();
    final itemProvider = context.read<ItemProvider>();
    final currentHouseId = houseProvider.currentHouse?.id ?? item.houseId;
    try {
      final selection = await SpaceTargetSelector.showWithHouse(
        context: context,
        spaceProvider: spaceProvider,
        houseProvider: houseProvider,
        houseId: currentHouseId,
        itemCount: 1,
      );
      if (!mounted) return;
      if (selection == null) {
        _resumeScan('已取消移库');
        return;
      }
      final crossHouse = selection.houseId != currentHouseId;
      await itemProvider.moveItem(
        item,
        selection.spaceId,
        targetHouseId: crossHouse ? selection.houseId : null,
      );
      if (!mounted) return;
      _resumeScan(crossHouse
          ? '已移出到「${selection.houseName} · ${selection.spaceName}」'
          : '已移出到「${selection.spaceName}」');
    } catch (_) {
      _resumeScan('移库失败，请重试');
    }
  }

  /// 保存成功页内提示（P1-6）：置顶不挡取景中心，相机页沿用黑底白字约定。
  Widget _buildSuccessHintBanner() {
    return Positioned(
      // 模式 toggle 显示时让位（顶栏列高 ≈ 56+8+32），无 toggle 维持原位
      top: MediaQuery.paddingOf(context).top + (widget.allowDeepLink ? 104 : 56),
      left: 16,
      right: 16,
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.72), // alpha: 相机覆盖层（豁免清单）
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.check_circle_outline,
                  color: Colors.white, size: AppIconSize.sm),
              const SizedBox(width: AppSpacing.sm),
              Flexible(
                child: Text(
                  _successHint!,
                  style: AppText.bodyMedium(context).copyWith(color: Colors.white),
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
        Colors.black.withValues(alpha: 0.5), // alpha: 相机覆盖层渐变（豁免清单）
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
                borderRadius: BorderRadius.circular(AppRadius.md),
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
        child: Column(
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_outlined, color: Colors.white, size: AppIconSize.action),
                ),
                Expanded(
                  child: Text(
                    _mode == ScannerMode.lookup ? '扫描商品条码' : '扫标签 → 移到新位置',
                    style: const TextStyle(
                      color: Colors.white,
                      // AppText 保留：扫描覆盖层 18sp 无对应 role，保留原值
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(width: 48),
              ],
            ),
            // C1 模式切换（allowDeepLink:false 的表单录入入口只有 lookup，不显示）
            if (widget.allowDeepLink) _buildModeToggle(),
          ],
        ),
      ),
    );
  }

  /// 模式切换 chip：32dp 高 + 水平 12 padding + pill（U4 口径）。
  /// 选中 = 白底 + 墨字（#1F2A25，沉浸层标签卡同款），未选 = 白 60% 透明底 + 白字。
  Widget _buildModeToggle() {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _buildModeChip(
            label: '查物',
            selected: _mode == ScannerMode.lookup,
            onTap: () => _switchMode(ScannerMode.lookup),
          ),
          const SizedBox(width: AppSpacing.sm),
          _buildModeChip(
            label: '移库',
            selected: _mode == ScannerMode.move,
            onTap: () => _switchMode(ScannerMode.move),
          ),
        ],
      ),
    );
  }

  Widget _buildModeChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    // v1.8.2 G2：相机覆盖层豁免（墨白 14.83:1 功能合理，不收色板），
    // 但字号走 AppText、命中区 48dp、补 button 语义
    return Semantics(
      button: true,
      selected: selected,
      label: '$label模式',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: Container(
            alignment: Alignment.center,
            constraints: const BoxConstraints(minHeight: 32),
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            decoration: BoxDecoration(
              color: selected
                  ? Colors.white
                  : Colors.white.withValues(alpha: 0.3), // alpha: 相机覆盖层（豁免清单）
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
            child: Text(
              label,
              style: AppText.bodyMedium(context).copyWith(
                color: selected ? const Color(0xFF1F2A25) : Colors.white,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 切换：停相机 → 复位守卫 → setState → 重启相机（C1）。
  Future<void> _switchMode(ScannerMode mode) async {
    if (mode == _mode) return;
    await _controller.stop();
    if (!mounted) return;
    setState(() {
      _mode = mode;
      _hasScanned = false;
      _isProcessing = false;
    });
    _controller.start();
  }

  Widget _buildBottomBar() {
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            children: [
              Text(
                _mode == ScannerMode.lookup
                    ? '将条码放入框内，自动识别'
                    : '对准简物标签二维码，自动识别',
                style: AppText.bodyMedium(context).copyWith(color: Colors.white70),
              ),
              const SizedBox(height: AppSpacing.lg),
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
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: AppSpacing.md),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.15), // alpha: 相机覆盖层（豁免清单）
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: Column(
          children: [
            Icon(
              isActive ? activeIcon : icon,
              color: Colors.white,
              size: AppIconSize.action,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              label,
              style: AppText.bodySmall(context).copyWith(color: Colors.white70),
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
          margin: const EdgeInsets.all(AppSpacing.xxl),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: AppSpacing.lg),
                Text(
                  '查询中（依次尝试主源 / 备用源 / 国际源）',
                  style: AppText.bodyLarge(context),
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
  final String kind; // 'item' | 'space' | 'bind'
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
  // v1.11.3：来源标识（local:apizero / local:off / local:upcitemdb ...），
  // 商品表单据此显示「来源角标」；书籍分支与异常/未命中保持 null（不显示角标）。
  final String? source;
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
    this.source,
    this.authors,
    this.publisher,
    this.coverUrl,
    this.subcategory,
  });
}
