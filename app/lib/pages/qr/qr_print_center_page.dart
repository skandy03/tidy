import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';

import '../../api/api_client.dart';
import '../../api/codes_api.dart';
import '../../models/models.dart';
import '../../providers/house_provider.dart';
import '../../providers/item_provider.dart';
import '../../providers/space_provider.dart';
import '../home/shopping_scope.dart';
import '../../theme/app_text.dart';
import '../../widgets/calibration_scale.dart';
import '../../widgets/batch_progress.dart';
import '../../widgets/filter_chip.dart';
import '../../widgets/qr_label_card.dart';
import '../../widgets/thermal_label_card.dart';
import '../../widgets/thermal_pairing_sheet.dart';
import '../../services/thermal_printer_service.dart';
import 'qr_label_page.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_shape.dart';
import '../../theme/app_icon_size.dart';
import '../../theme/app_colors.dart';

/// 标签打印中心（v1.7.22 B3）：范围（全家庭/空间子树/多选）× 标签类型
/// （空间/物品/全部）筛选，纸张四档排版，逐张绑码渲染出 PDF 打印。
class QrPrintCenterPage extends StatefulWidget {
  final String? initialHouseId; // 层级页进来预选全家庭
  final Set<String>? initialSelection; // 首页多选带 s:/i: 前缀集合，自动切多选档
  // v1.15.0 R24⑨：入口预设纸张档（搬家箱打印箱号标签 → '60x50'）
  final String? initialPaper;

  const QrPrintCenterPage({
    super.key,
    this.initialHouseId,
    this.initialSelection,
    this.initialPaper,
  });

  @override
  State<QrPrintCenterPage> createState() => _QrPrintCenterPageState();
}

enum _RangeMode { all, subtree, multi }

enum _TagType { spacesOnly, itemsOnly, all }

/// 一张待打印标签的完整描述。
class _LabelSpec {
  final String name;
  final String payload;
  final String? subtitle;
  final String footer;
  final String? shortCode;

  const _LabelSpec({
    required this.name,
    required this.payload,
    required this.footer,
    this.subtitle,
    this.shortCode,
  });
}

class _QrPrintCenterPageState extends State<QrPrintCenterPage> {
  _RangeMode _range = _RangeMode.all;
  _TagType _tagType = _TagType.all;
  String? _subtreeRootId; // 空间子树档选中的根空间
  final Set<String> _multiSelected = {}; // s:/i: 前缀
  String _paper = 'A4'; // A4 / 60x50 / 50x30 / 58mm / custom
  final _customWController = TextEditingController(text: '60');
  final _customHController = TextEditingController(text: '50');
  final GlobalKey _previewKey = GlobalKey();
  final GlobalKey _thermalPreviewKey = GlobalKey(); // v1.12.2 热敏 1-bit 截图载体
  _LabelSpec? _previewSpec; // 预览/生成期间当前渲染的标签
  bool _isPrinting = false;
  bool _thermalExpanded = false; // v1.13.5：58mm 折叠区展开态

  @override
  void initState() {
    super.initState();
    ThermalPrinterService.instance.init();
    // v1.15.0 R24⑨：入口预设纸张档（如搬家箱打印箱号预设标签纸）
    if (widget.initialPaper != null && widget.initialPaper!.isNotEmpty) {
      _paper = widget.initialPaper!;
    }
    if (widget.initialHouseId != null) {
      _range = _RangeMode.all;
    }
    if (widget.initialSelection != null && widget.initialSelection!.isNotEmpty) {
      _multiSelected.addAll(widget.initialSelection!);
      _range = _RangeMode.multi;
    }
  }

  @override
  void dispose() {
    _customWController.dispose();
    _customHController.dispose();
    super.dispose();
  }

  // ---------- 数据收集 ----------

  String? get _currentHouseId => context.read<HouseProvider>().currentHouse?.id;

  List<Space> get _nonSpecialSpaces {
    final houseId = _currentHouseId;
    if (houseId == null) return const [];
    return context.read<SpaceProvider>().getAllSpacesExceptSpecial(houseId);
  }

  List<Item> get _houseItems {
    final houseId = _currentHouseId;
    if (houseId == null) return const [];
    final spaces = context.read<SpaceProvider>().spaces;
    // v1.14.2 G3：与购物清单/今日待办共用一份特殊空间名单（打印排除 pending）
    final specialIds = spaces
        .where((s) => ShoppingScope.specialSpaceTypes.contains(s.type))
        .map((s) => s.id)
        .toSet();
    return context
        .read<ItemProvider>()
        .allItems
        .where((it) => it.houseId == houseId && !specialIds.contains(it.spaceId))
        .toList();
  }

  Set<String> _descendantIds(String rootId) {
    final spaces = context.read<SpaceProvider>().spaces;
    final result = <String>{rootId};
    var grew = true;
    while (grew) {
      grew = false;
      for (final s in spaces) {
        if (s.parentId != null && result.contains(s.parentId) && !result.contains(s.id)) {
          result.add(s.id);
          grew = true;
        }
      }
    }
    return result;
  }

  /// 当前选择对应的待打印对象（空间 id 集 / 物品集）。
  (Set<String>, List<Item>) get _targets {
    final spaces = _nonSpecialSpaces;
    final items = _houseItems;
    switch (_range) {
      case _RangeMode.all:
        return (_tagType == _TagType.itemsOnly ? <String>{} : spaces.map((s) => s.id).toSet(),
            _tagType == _TagType.spacesOnly ? <Item>[] : items);
      case _RangeMode.subtree:
        final ids = _subtreeRootId == null ? <String>{} : _descendantIds(_subtreeRootId!);
        return (
          _tagType == _TagType.itemsOnly
              ? <String>{}
              : spaces.where((s) => ids.contains(s.id)).map((s) => s.id).toSet(),
          _tagType == _TagType.spacesOnly
              ? <Item>[]
              : items.where((it) => ids.contains(it.spaceId)).toList(),
        );
      case _RangeMode.multi:
        final spaceIds = _multiSelected.where((e) => e.startsWith('s:')).map((e) => e.substring(2)).toSet();
        final itemIds = _multiSelected.where((e) => e.startsWith('i:')).map((e) => e.substring(2)).toSet();
        return (
          spaces.where((s) => spaceIds.contains(s.id)).map((s) => s.id).toSet(),
          items.where((it) => itemIds.contains(it.id)).toList(),
        );
    }
  }

  // ---------- 标签构造（与 QrLabelPage 同口径） ----------

  List<_LabelSpec> _buildSpecs() {
    final spaceProv = context.read<SpaceProvider>();
    final spaceById = {for (final s in spaceProv.spaces) s.id: s};
    final (spaceIds, items) = _targets;
    final today = QrLabelPage.todayStamp();
    final specs = <_LabelSpec>[];

    for (final id in spaceIds) {
      final space = spaceById[id];
      if (space == null) continue;
      final houseName = QrLabelPage.houseNameOf(context, space.houseId);
      final parentPath = spaceProv.getSpacePath(space, includeSelf: false);
      final bits = <String>[
        // v1.12.0 D：搬家箱号印在名称下方（四档模板共用 subtitle，不动尺寸布局）
        if (space.isBox && space.boxNo != null && space.boxNo!.isNotEmpty)
          '箱号：${space.boxNo}',
        if (houseName != null && houseName.isNotEmpty) houseName,
        if (parentPath.isNotEmpty) '父链：$parentPath',
      ];
      specs.add(_LabelSpec(
        name: space.name,
        payload: 'tidy://space/${space.id}',
        subtitle: bits.isEmpty ? null : bits.join(' · '),
        footer: '扫码直达该空间 · $today',
        shortCode: space.shortCode,
      ));
    }
    for (final item in items) {
      final houseName = QrLabelPage.houseNameOf(context, item.houseId);
      final subtitle = QrLabelPage.itemSubtitleOf(context, item, houseName);
      specs.add(_LabelSpec(
        name: item.name,
        payload: 'tidy://item/${item.id}',
        subtitle: subtitle,
        footer: '扫码直达物品详情 · $today',
        shortCode: item.shortCode,
      ));
    }
    return specs;
  }

  // ---------- 打印主流程 ----------

  /// 打印：逐张确保短码（未绑则服务端发码）→ 预览区渲染 → 位图 → PDF。
  Future<void> _print() async {
    if (_isPrinting) return;
    var specs = _buildSpecs();
    if (specs.isEmpty) {
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('请先选择要打印的对象')));
      return;
    }
    // v1.12.2：热敏直印档需先配对；未配对给出明确提示，可切回系统打印
    if (_paper == '58mm') {
      final connected = await ThermalPrinterService.instance.ensureConnected();
      if (!mounted) return;
      if (!connected) {
        ScaffoldMessenger.of(context)
          ..removeCurrentSnackBar()
          ..showSnackBar(const SnackBar(
              content: Text('未配对热敏打印机，请先配对，或切换为系统打印')));
        return;
      }
    }
    setState(() => _isPrinting = true);
    final messenger = ScaffoldMessenger.of(context);
    final progress = showBatchProgress(context, label: '打印标签', total: specs.length);
    try {
      final codesApi = CodesApi(ApiClient.instance);
      final rendered = <Uint8List>[];
      var degraded = 0; // v1.7.25 D-6：绑码失败降级计数，不再静默
      var processed = 0; // v1.7.25 P2-4：实际成功生成张数（取消汇总用）
      var renderFailed = 0; // v1.9.0 L2：预览渲染失败张数（不计入已生成）
      var cancelled = false;
      for (var i = 0; i < specs.length; i++) {
        if (progress.isCancelled) {
          cancelled = true;
          break;
        }
        var spec = specs[i];
        // T4：未绑码对象先发码绑定（打印即绑定）
        if (spec.shortCode == null || spec.shortCode!.isEmpty) {
          final isItem = spec.payload.startsWith('tidy://item/');
          final objectId = spec.payload.split('/').last;
          try {
            final code = isItem
                ? await codesApi.bindItemCode(objectId)
                : await codesApi.bindSpaceCode(objectId);
            spec = _LabelSpec(
              name: spec.name,
              payload: 'tidy://bind/$code',
              subtitle: spec.subtitle,
              footer: spec.footer,
              shortCode: code,
            );
          } catch (e) {
            // v1.7.25 D-6：绑码失败降级为可扫深链，但必须告知用户 + 留日志
            degraded++;
            debugPrint('打印标签绑码失败，降级 UUID 深链: $e');
          }
        }
        specs[i] = spec;
        // 预览区渲染当前标签 → 截位图
        setState(() => _previewSpec = spec);
        await WidgetsBinding.instance.endOfFrame;
        final bytes = await _capturePreview();
        if (bytes != null) {
          rendered.add(bytes);
          processed++;
        } else {
          // v1.9.0 L2：预览渲染失败不计入已生成张数
          renderFailed++;
        }
        progress.update(i + 1);
      }
      // v1.7.25 P2-4（D-4 A）：取消即停，不再用部分结果生成 PDF
      if (cancelled) {
        progress.dismiss();
        final hint = degraded > 0 ? '；其中 $degraded 张未能生成短码' : '';
        final failHint = renderFailed > 0 ? '；$renderFailed 张预览渲染失败' : '';
        messenger.showSnackBar(SnackBar(content: Text('已生成 $processed 张后取消，未继续打印$hint$failHint')));
        return;
      }
      if (rendered.isEmpty) {
        progress.dismiss();
        messenger.showSnackBar(const SnackBar(content: Text('没有生成任何标签')));
        return;
      }
      // v1.12.2：58mm 热敏档走 BLE 直印（rendered 为 1-bit 点阵，非 PNG）；
      // 绑码/取消/降级/汇总口径完全复用，仅输出通道替换。
      // v1.13.0 F：打印阶段保留进度句柄以支持中途取消，并汇总 failed/cancelled。
      if (_paper == '58mm') {
        // v1.15.0 R19：打印阶段独立进度（「正在打印 i/N」），逐张回调推进
        if (!mounted) return;
        progress.dismiss();
        final printProgress = showBatchProgress(
            context, label: '正在打印', total: rendered.length);
        final (printed, failed, printCancelled) = await ThermalPrinterService
            .instance
            .printBitmaps(
              rendered,
              isCancelled: () => printProgress.isCancelled,
              onProgress: printProgress.update,
            );
        printProgress.dismiss();
        final parts = <String>['热敏直印完成：$printed 张'];
        if (printCancelled) parts.add('已取消，剩余标签未打印');
        if (failed > 0) parts.add('$failed 张打印失败，请检查打印机连接');
        if (degraded > 0) parts.add('$degraded 张未能生成短码，已用可扫深链替代');
        if (renderFailed > 0) parts.add('$renderFailed 张预览渲染失败');
        messenger.showSnackBar(SnackBar(
          content: Text(parts.join('；')),
          duration: const Duration(seconds: 6),
        ));
        return;
      }
      progress.dismiss();
      final doc = await _buildPdf(rendered);
      await Printing.layoutPdf(onLayout: (_) => doc.save());
      // v1.7.25 D-6：打印完成后汇总降级情况
      if (degraded > 0 || renderFailed > 0) {
        final parts = <String>['已生成 $processed 张标签'];
        if (degraded > 0) parts.add('$degraded 张未能生成短码，已用可扫深链替代，可在详情页重新生成标签');
        if (renderFailed > 0) parts.add('$renderFailed 张预览渲染失败，未计入已生成');
        messenger.showSnackBar(SnackBar(
          content: Text(parts.join('；')),
          duration: const Duration(seconds: 6),
        ));
      }
    } catch (_) {
      progress.dismiss();
      messenger.showSnackBar(const SnackBar(content: Text('打印失败，请重试')));
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  String get _pairedLabel {
    final mac = ThermalPrinterService.instance.pairedMac ?? '';
    if (mac.isEmpty) return '配对打印机';
    return '已配对 ${mac.length >= 4 ? mac.substring(mac.length - 4) : mac} · 重配';
  }

  ThermalLabelSpec _toThermalSpec(_LabelSpec s) => ThermalLabelSpec(
        name: s.name,
        payload: s.payload,
        subtitle: s.subtitle ?? '',
        // v1.15.3 C3：热敏 footer 缩文案，字号 11 不溢出 344 dots
        footer: shortThermalFooter(s.footer),
        shortCode: s.shortCode ?? '',
      );

  Future<Uint8List?> _capturePreview() async {
    // v1.12.2：热敏档截 1-bit 点阵（0=黑/255=白），其他档仍截 PNG 供 PDF 排版
    if (_paper == '58mm') {
      if (_thermalPreviewKey.currentContext == null) return null;
      return ThermalLabelRenderer.renderBitmap(_thermalPreviewKey);
    }
    final boundary = _previewKey.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary) return null;
    final image = await boundary.toImage(pixelRatio: 4);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  }

  (double, double) get _paperSizeMm {
    switch (_paper) {
      case 'A4':
        return (210, 297);
      case '60x50':
        return (60, 50);
      case '50x30':
        return (50, 30);
      default:
        final w = double.tryParse(_customWController.text) ?? 60;
        final h = double.tryParse(_customHController.text) ?? 50;
        return (w, h);
    }
  }

  /// A4：60×50 标签网格 + 四周 5mm 边距；其他纸张：单张铺满（gap=0 共享裁剪线）。
  Future<pw.Document> _buildPdf(List<Uint8List> images) async {
    final (paperW, paperH) = _paperSizeMm;
    final doc = pw.Document();
    if (_paper == 'A4') {
      const margin = 5.0;
      const labelW = 60.0;
      const labelH = 50.0;
      final cols = ((paperW - 2 * margin) / labelW).floor();
      final rows = ((paperH - 2 * margin) / labelH).floor();
      final perPage = (cols * rows).clamp(1, images.length + 1);
      for (var start = 0; start < images.length; start += perPage) {
        final chunk = images.sublist(start, (start + perPage).clamp(0, images.length));
        doc.addPage(pw.Page(
          pageFormat: PdfPageFormat(paperW * PdfPageFormat.mm, paperH * PdfPageFormat.mm),
          margin: pw.EdgeInsets.all(margin * PdfPageFormat.mm),
          build: (ctx) => pw.Stack(
            children: [
              pw.Wrap(
                spacing: 0,
                runSpacing: 0,
                children: [
                  for (final bytes in chunk)
                    pw.Image(pw.MemoryImage(bytes),
                        width: labelW * PdfPageFormat.mm, height: labelH * PdfPageFormat.mm),
                ],
              ),
              // v1.15.3 C3：A4 拼版右下空白列 20mm 实心校准方块（打印后用尺量 20±1mm）。
              pw.Positioned(
                right: 0,
                bottom: 0,
                child: pw.Container(
                  width: 20 * PdfPageFormat.mm,
                  height: 20 * PdfPageFormat.mm,
                  color: PdfColors.black,
                ),
              ),
            ],
          ),
        ));
      }
    } else {
      for (final bytes in images) {
        doc.addPage(pw.Page(
          pageFormat: PdfPageFormat(paperW * PdfPageFormat.mm, paperH * PdfPageFormat.mm),
          build: (ctx) => pw.Center(
            child: pw.Image(pw.MemoryImage(bytes),
                width: paperW * PdfPageFormat.mm, height: paperH * PdfPageFormat.mm),
          ),
        ));
      }
    }
    return doc;
  }

  // ---------- UI ----------

  @override
  Widget build(BuildContext context) {
    final (spaceIds, items) = _targets;
    final count = spaceIds.length + items.length;
    // v1.14.2 G9：查看角色保留只读预览，隐藏会触发绑码写操作的打印/配对入口
    final canEdit = context.watch<HouseProvider>().canEdit;
    return Scaffold(
      appBar: AppBar(
        title: const Text('打印标签'),
        actions: [
          if (canEdit) ...[
          // v1.7.25 P2-2：补 button 语义，读屏能听出主操作
          Semantics(
            button: true,
            label: _isPrinting ? '正在打印标签' : '打印标签',
            // v1.13.3：AppBar actions 统一 IconButton（48dp 命中 + 24dp 图标），
            // 去掉深绿实心胶囊，标题「打印标签」回归视觉重心。
            child: IconButton(
              tooltip: _isPrinting ? '正在打印标签' : '打印',
              onPressed: _isPrinting ? null : _print,
              icon: _isPrinting
                  ? const SizedBox(
                      width: AppIconSize.lg,
                      height: AppIconSize.lg,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.print_outlined, size: AppIconSize.lg),
            ),
          ),
          ],
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // F7：组标题——chip 竖排修复后补层次感（与「纸张」行同款灰字）
            Text('范围', style: AppText.bodySmall(context)),
            const SizedBox(height: AppSpacing.sm),
            _buildRangeRow(),
            if (_range != _RangeMode.multi) ...[
              const SizedBox(height: AppSpacing.lg),
              Text('标签类型', style: AppText.bodySmall(context)),
              const SizedBox(height: AppSpacing.sm),
              _buildTagTypeRow(),
            ],
            if (_range == _RangeMode.subtree) _buildSubtreePicker(),
            if (_range == _RangeMode.multi) _buildMultiList(),
            const SizedBox(height: AppSpacing.lg),
            _buildPaperRow(),
            const SizedBox(height: AppSpacing.sm),
            _buildThermalFold(canEdit),
            const SizedBox(height: AppSpacing.lg),
            Text('已选 $count 张', style: AppText.bodySmall(context)),
            const SizedBox(height: AppSpacing.lg),
            // 预览区：平时展示第一张标签，生成期间逐张翻（兼做截图载体）
            // v1.7.26 P3-V11：浅色下白纸加淡边框区分页面；边框在 RepaintBoundary
            // 外层，不进截图像素（QrLabelCard 印刷白底仍保持纯白）
            Center(
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                  borderRadius: BorderRadius.circular(AppRadius.xs),
                ),
                child: _paper == '58mm'
                    ? ThermalLabelCard(
                        spec: _previewSpec != null
                            ? _toThermalSpec(_previewSpec!)
                            : const ThermalLabelSpec(
                                name: '58mm 热敏预览',
                                payload: 'tidy://bind/DEMO',
                                subtitle: '',
                                footer: '',
                                shortCode: 'DEMO',
                              ),
                        boundaryKey: _thermalPreviewKey,
                      )
                    : RepaintBoundary(
                        key: _previewKey,
                        child: _previewSpec != null
                            ? QrLabelCard(
                                name: _previewSpec!.name,
                                payload: _previewSpec!.payload,
                                subtitle: _previewSpec!.subtitle,
                                footer: _previewSpec!.footer,
                                shortCode: _previewSpec!.shortCode,
                              )
                            : _buildInitialPreview(),
                      ),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            CalibrationScale(
              label: _paper == '58mm'
                  ? '58mm 热敏实物尺寸'
                  : '标签实物尺寸 $_paper',
              showCutGuides: true,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '打印后贴在实物或收纳箱外侧，App 内扫码即可直达',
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

  Widget _buildInitialPreview() {
    final specs = _buildSpecs();
    if (specs.isEmpty) {
      // v1.7.25 P1-B：深色白块（18.39:1）+ 裸字号修复，走主题 token；
      // 注意 QrLabelCard 打印物白底是有意设计，不在此改。
      final scheme = Theme.of(context).colorScheme;
      return Container(
        width: 260,
        height: 200,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Text('暂无标签',
            style: AppText.bodySmall(context).copyWith(color: scheme.onSurfaceVariant)),
      );
    }
    final s = specs.first;
    return QrLabelCard(
      name: s.name,
      payload: s.payload,
      subtitle: s.subtitle,
      footer: s.footer,
      shortCode: s.shortCode,
    );
  }

  Widget _buildRangeRow() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        AppFilterChip(
          label: '全家庭',
          selected: _range == _RangeMode.all,
          onTap: () => setState(() => _range = _RangeMode.all),
        ),
        AppFilterChip(
          label: '空间子树',
          selected: _range == _RangeMode.subtree,
          onTap: () => setState(() => _range = _RangeMode.subtree),
        ),
        AppFilterChip(
          label: '多选',
          selected: _range == _RangeMode.multi,
          onTap: () => setState(() => _range = _RangeMode.multi),
        ),
      ],
    );
  }

  Widget _buildTagTypeRow() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        AppFilterChip(
          label: '仅空间',
          selected: _tagType == _TagType.spacesOnly,
          onTap: () => setState(() => _tagType = _TagType.spacesOnly),
        ),
        AppFilterChip(
          label: '仅物品',
          selected: _tagType == _TagType.itemsOnly,
          onTap: () => setState(() => _tagType = _TagType.itemsOnly),
        ),
        AppFilterChip(
          label: '全部',
          selected: _tagType == _TagType.all,
          onTap: () => setState(() => _tagType = _TagType.all),
        ),
      ],
    );
  }

  Widget _buildSubtreePicker() {
    final spaces = _nonSpecialSpaces;
    final root = _subtreeRootId == null
        ? null
        : context.read<SpaceProvider>().getSpaceById(_subtreeRootId!);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      // v1.7.25 P2-2：子树选择器补 button 语义（含当前选中值）
      child: Semantics(
        button: true,
        label: '选择子树根空间，当前：${root?.name ?? '未选择'}',
        child: InkWell(
        onTap: () => _pickSubtreeRoot(spaces),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            // v1.8.2 G7：描边+淡填充（对齐 chip 未选态）
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          child: Row(
            children: [
              Icon(Icons.account_tree_outlined,
                  color: Theme.of(context).colorScheme.outline),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: Text(root?.name ?? '选择子树根空间')),
              Icon(Icons.arrow_drop_down_outlined,
                  color: Theme.of(context).colorScheme.outline),
            ],
          ),
        ),
        ),
      ),
    );
  }

  Future<void> _pickSubtreeRoot(List<Space> spaces) async {
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('选择子树根空间'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final s in spaces)
                ListTile(
                  title: Text(s.name),
                  leading: const Icon(Icons.folder_outlined),
                  onTap: () => Navigator.pop(ctx, s.id),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null) setState(() => _subtreeRootId = picked);
  }

  Widget _buildMultiList() {
    final spaces = _nonSpecialSpaces;
    final items = _houseItems;
    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      constraints: const BoxConstraints(maxHeight: 320),
      decoration: BoxDecoration(
        // v1.8.2 G7：描边+淡填充（对齐 chip 未选态）
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      // v1.13.14 第 6 项：空间 + 物品勾选清单改懒加载（此前一次性构造全部行）
      child: ListView.builder(
        shrinkWrap: true,
        itemCount: 2 + spaces.length + items.length,
        itemBuilder: (context, index) {
          if (index == 0) {
            return ListTile(
              title: Text('空间',
                  style: AppText.bodySmall(context).copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w500)),
            );
          }
          if (index <= spaces.length) {
            final s = spaces[index - 1];
            return CheckboxListTile(
              key: ValueKey('s-${s.id}'),
              dense: true,
              value: _multiSelected.contains('s:${s.id}'),
              onChanged: (v) => setState(() => v == true
                  ? _multiSelected.add('s:${s.id}')
                  : _multiSelected.remove('s:${s.id}')),
              title: Text(s.name),
            );
          }
          if (index == spaces.length + 1) {
            return ListTile(
              title: Text('物品',
                  style: AppText.bodySmall(context).copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w500)),
            );
          }
          final it = items[index - spaces.length - 2];
          return CheckboxListTile(
            key: ValueKey('i-${it.id}'),
            dense: true,
            value: _multiSelected.contains('i:${it.id}'),
            onChanged: (v) => setState(() => v == true
                ? _multiSelected.add('i:${it.id}')
                : _multiSelected.remove('i:${it.id}')),
            title: Text(it.name),
          );
        },
      ),
    );
  }

  Widget _buildPaperRow() {
    // v1.7.26 P3-V15：改 Wrap，窄屏时自定义宽高输入自动换行不溢出
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            Text('纸张', style: AppText.bodySmall(context)),
        // v1.13.1 批次 2：纸张档改形状 morph 选格（未选 md12 → 选中 pill，
        // 0.2s 走 AppMotion.curve），形状成为选中态第二线索；语义标签沿用。
        for (final entry in const <String, String>{
          'A4': 'A4',
          '60x50': '60×50',
          '50x30': '50×30',
          'custom': '自定义',
        }.entries)
          Semantics(
            button: true,
            selected: _paper == entry.key,
            label: '纸张规格：${entry.value}',
            child: InkWell(
              onTap: () => setState(() => _paper = entry.key),
              customBorder: AppShape.card(
                BorderRadius.circular(AppRadius.pill),
              ),
              child: AppShapeMorph(
                selected: _paper == entry.key,
                selectedColor: Theme.of(context).colorScheme.primaryContainer,
                unselectedColor: Theme.of(context).colorScheme.surfaceContainerLow,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md, vertical: AppSpacing.sm),
                  child: Text(
                    entry.value,
                    style: AppText.bodySmall(context).copyWith(
                      color: _paper == entry.key
                          ? Theme.of(context).colorScheme.onPrimaryContainer
                          : Theme.of(context).colorScheme.onSurfaceVariant,
                      fontWeight: _paper == entry.key
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (_paper == 'custom') ...[
          const SizedBox(width: AppSpacing.md),
          SizedBox(
            width: 64,
            child: TextField(
              controller: _customWController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '宽 mm'),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          SizedBox(
            width: 64,
            child: TextField(
              controller: _customHController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '高 mm'),
            ),
          ),
        ],
        if (_paper == '58mm') ...[
          const SizedBox(height: AppSpacing.sm),
          TextButton.icon(
            onPressed: () async {
              await showThermalPairingSheet(context);
              if (mounted) setState(() {});
            },
            icon: const Icon(Icons.bluetooth_outlined, size: AppIconSize.sm),
            label: Text(_pairedLabel),
          ),
        ],
          ],
        ),
      ],
    );
  }

  Widget _buildThermalFold(bool canEdit) {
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
                '58mm BLE 尚未完成真机联调，失败时请改用系统打印；配对信息只保存在本机',
                style: AppText.bodySmall(context).copyWith(
                  color: AppColors.of(context).warning,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            TextButton.icon(
              onPressed: canEdit
                  ? () async {
                      await showThermalPairingSheet(context);
                      if (mounted) setState(() {});
                    }
                  : null,
              icon: const Icon(Icons.bluetooth_outlined, size: AppIconSize.sm),
              label: Text(_pairedLabel),
            ),
            const SizedBox(height: AppSpacing.xs),
            SwitchListTile(
              title: const Text('启用 58mm 热敏直印'),
              value: _paper == '58mm',
              onChanged: canEdit
                  ? (v) => setState(() {
                _paper = v ? '58mm' : 'A4';
                _thermalExpanded = true;
              })
                  : null,
            ),
          ],
        ],
      ),
    );
  }
}
