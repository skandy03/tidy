import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../api/api_client.dart';
import '../../api/codes_api.dart';
import '../../models/models.dart';
import '../../providers/house_provider.dart';
import '../../providers/space_provider.dart';
import '../../widgets/qr_label_card.dart';
import '../../widgets/thermal_label_card.dart';
import '../../widgets/thermal_pairing_sheet.dart';
import '../../services/thermal_printer_service.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_text.dart';
import '../../widgets/calibration_scale.dart';

/// 二维码标签页：物品码 / 空间码共用（v1.7.22 D-7 Y 重构）。
///
/// 入参改为对象引用（QrLabelPage.item / QrLabelPage.space），打开时自动绑短码
/// （无码则 POST bind-code 一次写操作），payload 统一 tidy://bind/{4位码}；
/// 绑码失败降级 UUID 深链（底部显示 payload 全串）。可渲染 PNG 分享/保存或直接打印。
class QrLabelPage extends StatefulWidget {
  final String title; // AppBar 标题，如「物品标签」
  final String payload; // tidy://bind/{code} 或降级 tidy://item|space/{id}
  final String name; // 物品名 / 空间名
  final String? subtitle; // 家庭名 · 位置 等说明行
  final String footer; // 扫码后的行为说明，如「扫码直达物品详情 · 2026-12-10」
  final String? shortCode; // 短码（绑码成功后填充）

  const QrLabelPage({
    super.key,
    required this.title,
    required this.payload,
    required this.name,
    required this.footer,
    this.subtitle,
    this.shortCode,
  });

  /// 物品标签：副标题 = `家庭名 · 位置：完整路径`；无空间降级 `家庭名 · 品牌 · 分类`。
  factory QrLabelPage.item(BuildContext context, Item item) {
    final houseName = houseNameOf(context, item.houseId);
    final subtitle = itemSubtitleOf(context, item, houseName);
    return QrLabelPage(
      title: '物品标签',
      payload: 'tidy://item/${item.id}',
      name: item.name,
      subtitle: subtitle,
      footer: '扫码直达物品详情 · ${todayStamp()}',
    );
  }

  /// 空间标签：副标题 = `家庭名 · 父链：客厅 / 电视柜`（根空间只显家庭名）。
  factory QrLabelPage.space(BuildContext context, Space space) {
    final houseName = houseNameOf(context, space.houseId);
    final parentPath = context
        .read<SpaceProvider>()
        .getSpacePath(space, includeSelf: false);
    final bits = <String>[
      if (houseName != null && houseName.isNotEmpty) houseName,
      if (parentPath.isNotEmpty) '父链：$parentPath',
    ];
    return QrLabelPage(
      title: '空间标签',
      payload: 'tidy://space/${space.id}',
      name: space.name,
      subtitle: bits.isEmpty ? null : bits.join(' · '),
      footer: '扫码直达该空间 · ${todayStamp()}',
    );
  }

  static String todayStamp() {
    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return '${now.year}-$m-$d';
  }

  static String? houseNameOf(BuildContext context, String houseId) {
    final houses = context.read<HouseProvider>().houses;
    for (final house in houses) {
      if (house.id == houseId) return house.name;
    }
    return null;
  }

  static String? itemSubtitleOf(BuildContext context, Item item, String? houseName) {
    final space = context
        .read<SpaceProvider>()
        .spaces
        .firstWhereOrNull((s) => s.id == item.spaceId);
    final String? location;
    if (space != null) {
      final path = context
          .read<SpaceProvider>()
          .getSpacePath(space, includeSelf: true);
      location = '位置：$path';
    } else {
      // 无空间降级：品牌/分类（保留现行为），家庭名前置
      final bits = <String>[
        if (item.brand != null && item.brand!.isNotEmpty) item.brand!,
        if (item.category != null && item.category!.isNotEmpty) item.category!,
      ];
      location = bits.isEmpty ? null : bits.join(' · ');
    }
    if (location == null) return houseName; // 家庭查不到时退回现行为
    return houseName == null ? location : '$houseName · $location';
  }

  @override
  State<QrLabelPage> createState() => _QrLabelPageState();
}

class _QrLabelPageState extends State<QrLabelPage> {
  final GlobalKey _labelKey = GlobalKey();
  final GlobalKey _thermalKey = GlobalKey(); // v1.12.2 热敏 1-bit 截图载体
  bool _isSharing = false;
  bool _isPrinting = false;
  bool _binding = false;
  bool _thermalExpanded = false; // v1.13.5：折叠次要入口
  late String _payload;
  String? _shortCode;

  @override
  void initState() {
    super.initState();
    _payload = widget.payload;
    _shortCode = widget.shortCode;
    _bindCodeIfNeeded();
  }

  /// D-7 Y：打开时对象无码则自动绑码（服务端随机发码）；失败降级 UUID 深链。
  Future<void> _bindCodeIfNeeded() async {
    if (_shortCode != null && _shortCode!.isNotEmpty) return;
    if (_binding) return;
    final payload = widget.payload;
    final isItem = payload.startsWith('tidy://item/');
    final isSpace = payload.startsWith('tidy://space/');
    if (!isItem && !isSpace) return; // 已是 bind 码或未知格式：不绑
    setState(() => _binding = true);
    try {
      final codesApi = CodesApi(ApiClient.instance);
      final objectId = payload.split('/').last;
      final code = isItem
          ? await codesApi.bindItemCode(objectId)
          : await codesApi.bindSpaceCode(objectId);
      if (!mounted) return;
      setState(() {
        _payload = 'tidy://bind/$code';
        _shortCode = code;
      });
    } catch (e) {
      // v1.7.25 P1-C/D-6：绑码失败降级 UUID 深链，但不再静默——
      // 告知用户可扫深链仍有效、短码未生成；原始异常进日志便于排查。
      debugPrint('单张标签绑码失败，降级 UUID 深链: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('短码生成失败，已用可扫的深链标签替代；可在详情页重新生成标签'),
            duration: Duration(seconds: 5),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _binding = false);
    }
  }

  /// v1.15.4 A2：绑码生成中禁止打印/分享/热敏（避免打出未绑码的降级标签）。
  void _showBindingSnack() {
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
          const SnackBar(content: Text('标签生成中，请稍候再打印或分享')));
  }

  Future<void> _shareLabel() async {
    if (_binding) {
      _showBindingSnack();
      return;
    }
    if (_isSharing) return;
    setState(() => _isSharing = true);
    try {
      final bytes = await _renderPng();
      if (bytes == null) return;
      final dir = await getTemporaryDirectory();
      final safeName = widget.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final file = File(
          '${dir.path}/tidy_label_${safeName}_${DateTime.now().millisecondsSinceEpoch}.png');
      await file.writeAsBytes(bytes);
      await SharePlus.instance.share(ShareParams(
        files: [XFile(file.path)],
        text: '${widget.name} — ${widget.footer}',
      ));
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

  /// 渲染标签为 PNG（分享 pixelRatio 3；打印 4 更清晰）。
  Future<Uint8List?> _renderPng({double pixelRatio = 3}) async {
    final boundary = _labelKey.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary) return null;
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) return null;
    return data.buffer.asUint8List();
  }

  /// 打印：单页 60×50mm 标签纸，位图嵌入保视觉一致。
  Future<void> _printLabel() async {
    if (_binding) {
      _showBindingSnack();
      return;
    }
    if (_isPrinting) return;
    setState(() => _isPrinting = true);
    try {
      final bytes = await _renderPng(pixelRatio: 4);
      if (bytes == null) return;
      final doc = pw.Document();
      doc.addPage(pw.Page(
        pageFormat: const PdfPageFormat(60 * PdfPageFormat.mm, 50 * PdfPageFormat.mm),
        build: (ctx) => pw.Center(
          child: pw.Image(pw.MemoryImage(bytes),
              width: 60 * PdfPageFormat.mm, height: 50 * PdfPageFormat.mm),
        ),
      ));
      await Printing.layoutPdf(onLayout: (_) => doc.save());
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..removeCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('打印失败，请重试')));
      }
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  /// v1.12.2：直印 58mm 热敏标签（未配对先弹配对面板；失败可切回系统打印）。
  Future<void> _printThermal() async {
    if (_binding) {
      _showBindingSnack();
      return;
    }
    if (_isPrinting) return;
    final service = ThermalPrinterService.instance;
    await service.init();
    if (!mounted) return;
    if (!await service.ensureConnected()) {
      if (!mounted) return;
      await showThermalPairingSheet(context);
      if (!mounted) return;
      if (!await service.ensureConnected()) return;
    }
    setState(() => _isPrinting = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      final bitmap = await ThermalLabelRenderer.renderBitmap(_thermalKey);
      await service.printBitmaps([bitmap]);
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..removeCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('热敏标签已直印')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..removeCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('热敏直印失败，请检查连接或改用系统打印')));
      }
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          IconButton(
            icon: _isPrinting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.print_outlined),
            tooltip: _binding ? '标签生成中' : '打印标签',
            onPressed: (_isPrinting || _binding) ? null : _printLabel,
          ),
          IconButton(
            icon: _isSharing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.ios_share_outlined),
            tooltip: _binding ? '标签生成中' : '分享标签图',
            onPressed: (_isSharing || _binding) ? null : _shareLabel,
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          children: [
            // v1.15.4 A2：绑码生成中提示（此时打印/分享/热敏均禁用）
            if (_binding)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text('标签生成中，生成后可打印或分享',
                          style: AppText.bodySmall(context)),
                    ),
                  ],
                ),
              ),
            // v1.8.2 G4：浅色下白纸加淡边框区分页面（对齐打印中心 P3-V11 方案，
            // 边框在 RepaintBoundary 外层，不进截图像素）；E：预览补读屏语义
            Semantics(
              container: true,
              label: '${widget.name} 的标签预览，含二维码与短码',
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant),
                  borderRadius: BorderRadius.circular(AppRadius.xs),
                ),
                child: RepaintBoundary(
                  key: _labelKey,
                  child: QrLabelCard(
                    name: widget.name,
                    payload: _payload,
                    subtitle: widget.subtitle,
                    footer: widget.footer,
                    shortCode: _shortCode,
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            // v1.15.3 C3：实物尺寸标注 + 20mm 校准方块（屏显专用，不进打印像素）
            const CalibrationScale(label: '系统打印实物 60×50mm'),
            const SizedBox(height: AppSpacing.xl),
            // v1.12.2：58mm 热敏紧凑版式预览（Transform 在 RepaintBoundary 外层，不影响 1-bit 截图）
            Text('58mm 热敏直印预览', style: AppText.bodySmall(context)),
            const SizedBox(height: AppSpacing.sm),
            Center(
              child: ClipRect(
                child: SizedBox(
                  width: 192,
                  height: 170,
                  child: Transform.scale(
                    scale: 0.5,
                    alignment: Alignment.topLeft,
                    child: ThermalLabelCard(
                      spec: ThermalLabelSpec(
                        name: widget.name,
                        payload: _payload,
                        subtitle: widget.subtitle ?? '',
                        footer: shortThermalFooter(widget.footer),
                        shortCode: _shortCode ?? '',
                      ),
                      boundaryKey: _thermalKey,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed:
                        (_isPrinting || _binding) ? null : _printLabel,
                    // v1.11.8 N9：触达高度补齐 48dp（读屏/大字号下点击区达标）。
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                    icon: const Icon(Icons.print_outlined),
                    label: const Text('打印'),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed:
                        (_isSharing || _binding) ? null : _shareLabel,
                    // v1.11.8 N9：同上 48dp；分享文案放开到 2 行（原来 maxLines:1 +
                    // ellipsis，1.3× 字号下可能截断），textAlign 居中保持按钮内对齐。
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                    icon: const Icon(Icons.ios_share_outlined),
                    label: const Text(
                      '分享 / 保存',
                      maxLines: 2,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            _buildThermalFold(),
            const SizedBox(height: AppSpacing.sm),
            Text(
              _shortCode == null
                  ? '打印后贴在实物或收纳箱外侧，App 内扫码即可直达'
                  : '短码 $_shortCode 可手动输入查找；重打标签会沿用同一短码',
              style: AppText.bodySmall(context).copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildThermalFold() {
    return Semantics(
      button: true,
      expanded: _thermalExpanded,
      label: '标签机直印（尚未真机验证）',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            leading: const Icon(Icons.chevron_right_outlined),
            title: Text('标签机直印（尚未真机验证）',
                style: AppText.bodySmall(context)),
            trailing: Icon(_thermalExpanded
                ? Icons.expand_more_outlined
                : Icons.chevron_right_outlined),
            onTap: () => setState(() => _thermalExpanded = !_thermalExpanded),
          ),
          if (_thermalExpanded) ...[
            const SizedBox(height: AppSpacing.xs),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              child: Text(
                '尚未完成真机联调，失败请改用系统打印',
                style: AppText.bodySmall(context).copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Center(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 48),
                ),
                onPressed: (_isPrinting || _binding) ? null : _printThermal,
                icon: const Icon(Icons.print_outlined),
                label: const Text('直印热敏（58mm）'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
