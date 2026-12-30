import 'dart:convert';
import 'dart:io';

import 'package:csv/csv.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../../providers/ai_provider.dart';
import '../../providers/family_ai_provider.dart';
import '../../providers/house_provider.dart';
import '../../services/ai_candidate_chain.dart';
import '../../services/order_extract_service.dart';
import '../../services/xlsx_reader.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_text.dart';
import '../profile/ai_settings_page.dart';
import 'order_batch_preview_page.dart';
import 'order_csv_mapping_page.dart';
import '../../theme/app_icon_size.dart';

/// 订单导入主页（v1.7.15 E2）：双通道入口 + 使用指引。
///
/// 定稿决策（计划文档 §E / 决策记录 8~10 条）：
/// - 全通用、零平台预设：页面不出现任何电商/购物平台名称；
/// - 教程从不自动弹：仅底部「使用指引」手动入口；
/// - 双通道：截图 AI 提取（E3）/ CSV·Excel 通用列映射（E4），
///   两通道汇合到批量预览确认页（E5），AI/文件输出永远是草稿，人确认才入库。
class OrderImportPage extends StatefulWidget {
  const OrderImportPage({super.key});

  @override
  State<OrderImportPage> createState() => _OrderImportPageState();
}

class _OrderImportPageState extends State<OrderImportPage> {
  /// 通道 1 批量提取进行中（多选截图逐张跑 AI，进度条 + 状态文案）
  bool _extracting = false;
  String _extractProgress = '';
  // v1.9.9 A1：用户主动取消批量提取——循环逐张检查此标志后 break。
  bool _cancelled = false;

  @override
  Widget build(BuildContext context) {
    // 页内彩色 ≤3 契约：截图通道 tertiary（AI 同源），文件通道 primary。
    final tertiary = Theme.of(context).colorScheme.tertiary;
    final primary = Theme.of(context).colorScheme.primary;

    return Scaffold(
      appBar: AppBar(title: const Text('订单导入')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          children: [
            Text(
              '从订单截图或导出文件批量生成物品草稿，确认后才入库',
              style: AppText.bodyMedium(context).copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            if (_extracting) _buildExtractingCard(),
            if (_extracting) const SizedBox(height: AppSpacing.lg),
            _buildChannelCard(
              icon: Icons.photo_outlined,
              title: '截图 AI 提取',
              description: '选订单截图，AI 读出品名、数量、价格、日期',
              accentColor: tertiary,
              onTap: _pickScreenshots,
            ),
            const SizedBox(height: AppSpacing.md),
            _buildChannelCard(
              icon: Icons.table_view_outlined,
              title: '导入 CSV / Excel',
              description: '导出文件手动映射列，同格式下次自动映射',
              accentColor: primary,
              onTap: _pickCsv,
            ),
            const SizedBox(height: AppSpacing.xl),
            // 使用指引：唯一入口，从不自动弹（决策记录第 10 条）。
            Center(
              child: TextButton.icon(
                onPressed: _showGuideSheet,
                icon: const Icon(Icons.help_outline, size: AppIconSize.sm),
                label: const Text('使用指引'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 通道卡：与添加页入口卡同款视觉（身份色图标块 + 标题/描述 + 右箭头），
  /// 直接按 E1 收紧后的规格（lg 内边距 + 56px 图标块）。
  /// v1.11.8 N5：包 Semantics(button:true) 补可点语义（读屏才能定位「可点」）。
  Widget _buildChannelCard({
    required IconData icon,
    required String title,
    required String description,
    required Color accentColor,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      child: InkWell(
      onTap: onTap,
      borderRadius: const BorderRadius.all(Radius.circular(16)),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.all(Radius.circular(16)),
          color: Theme.of(context).colorScheme.surface,
        ),
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Row(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                // v1.7.16 C4：中性底承托身份色图标（彩色只留 icon 本体，
                // 面积收敛，页内彩色 ≤3 契约更稳），不再手写 12% alpha 派生
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: const BorderRadius.all(Radius.circular(16)),
              ),
              child: Icon(icon, size: AppIconSize.action, color: accentColor),
            ),
            const SizedBox(width: AppSpacing.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppText.titleMedium(context)),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    description,
                    // 真机反馈：说明小字单行省略截掉了关键信息，放开到两行完整展示。
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.bodyMedium(context).copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.arrow_forward_ios_outlined,
              size: AppIconSize.sm,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
      ),
    );
  }

  /// 通道 1 提取进度卡。
  Widget _buildExtractingCard() {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        color: scheme.surface,
      ),
      child: Row(
        children: [
          const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Text(
              _extractProgress.isEmpty ? 'AI 提取中...' : _extractProgress,
              style: AppText.bodyMedium(context),
            ),
          ),
          // v1.9.9 A1：提取中给明确取消入口，点后置 _cancelled，循环下一张 break
          TextButton(
            onPressed: () => setState(() => _cancelled = true),
            child: const Text('取消'),
          ),
        ],
      ),
    );
  }

  /// 通道 1：多选截图 → 逐张压缩 + AI 提取（进度逐张刷新）→ 批量预览页。
  /// 定稿决策：支持多选批量；单张失败不中断整批，只计失败数；
  /// 全部失败时留在本页提示，有草稿就进预览页人工确认。
  Future<void> _pickScreenshots() async {
    // v1.9.9 A1：提取中重复点通道，给明确提示而非静默 return
    if (_extracting) {
      _showBusySnack();
      return;
    }

    final aiProvider = context.read<AiProviderProvider>();
    final familyAi = context.read<FamilyAiProvider>();
    // v1.11.1：候选链为空才拦（旧口径只看 effectiveVisionModelId 太窄，
    // 无法表达「家庭线路可用但本机没 Key」；改由 AiCandidateChain.emptyReason 提示）。
    if (AiCandidateChain.build(
          task: AiCandidateTask.vision,
          aiProvider: aiProvider,
          family: familyAi,
        ).isEmpty) {
      _showNeedAiConfigSnack(
        AiCandidateChain.emptyReason(
          task: AiCandidateTask.vision,
          ai: aiProvider,
          family: familyAi,
        ),
      );
      return;
    }

    final picked = await ImagePicker()
        .pickMultiImage(maxWidth: 2400, maxHeight: 2400);
    if (picked.isEmpty || !mounted) return;

    setState(() {
      _extracting = true;
      _cancelled = false;
      _extractProgress = '正在压缩图片...';
    });

    final service = OrderExtractService();
    final houseId = context.read<HouseProvider>().currentHouse?.id;
    final appDir = await getApplicationDocumentsDirectory();
    final drafts = <OrderDraftItem>[];
    var failed = 0;
    // v1.13.14 第 8 项：解析失败被跳过的行（“第N张第M行”）
    final droppedRows = <String>[];
    var processed = 0; // v1.9.9 A1：已处理张数（取消汇总口径）

    try {
      for (var i = 0; i < picked.length; i++) {
        // v1.9.9 A1：用户取消——停止后续张，不再发 AI 请求
        if (_cancelled) break;
        if (!mounted) return;
        processed = i + 1;
        setState(() => _extractProgress = 'AI 提取中 ${i + 1}/${picked.length}...');

        final targetPath =
            '${appDir.path}/order_${DateTime.now().millisecondsSinceEpoch}_$i.jpg';
        final compressed = await _compressImage(picked[i].path, targetPath);
        try {
          final result = await service.extractFromImage(
            imageFile: File(compressed),
            aiProvider: aiProvider,
            family: familyAi,
            houseId: houseId,
          );
          drafts.addAll(result.items);
          for (final row in result.droppedRows) {
            droppedRows.add('第${i + 1}张第${row + 1}行');
          }
        } on OrderExtractException {
          failed++;
        } catch (_) {
          failed++;
        } finally {
          // 压缩产物删掉；原图是相册临时文件，交给 image_picker 生命周期管理
          if (compressed != picked[i].path) {
            final f = File(compressed);
            if (await f.exists()) {
              try {
                await f.delete();
              } catch (_) {}
            }
          }
        }
      }
    } finally {
      // E 批：单次导入共用一个提取服务实例，走完循环即关，避免 http.Client 泄漏
      service.close();
      if (mounted) {
        setState(() {
          _extracting = false;
          _extractProgress = '';
        });
      }
    }

    if (!mounted) return;
    // v1.9.9 A1：取消后不再进预览页，明确汇总已处理张数与草稿去向
    if (_cancelled) {
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text('已处理 $processed/${picked.length} 张后取消，本次草稿未采纳'),
        ));
      return;
    }
    if (drafts.isEmpty) {
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(failed > 0
              ? '$failed 张截图均未提取到条目，可换清晰截图重试'
              : '没有提取到商品条目'),
        ));
      return;
    }
    final summary = <String>[];
    if (failed > 0) summary.add('$failed 张截图提取失败');
    if (droppedRows.isNotEmpty) {
      final shown = droppedRows.take(3).join('、');
      final more = droppedRows.length > 3 ? ' 等' : '';
      summary.add('${droppedRows.length} 行未解析成功（$shown$more）已跳过');
    }
    if (summary.isNotEmpty) {
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text('${summary.join('；')}，其余已进入确认页'),
          duration: const Duration(seconds: 5),
        ));
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => OrderBatchPreviewPage(drafts: drafts),
      ),
    );
  }

  /// 压缩失败时回退原图（路径返回 sourcePath，调用方据此决定清理对象）。
  Future<String> _compressImage(String sourcePath, String targetPath) async {
    try {
      final result = await FlutterImageCompress.compressAndGetFile(
        sourcePath,
        targetPath,
        quality: 70,
        minWidth: 1200,
        minHeight: 1200,
        format: CompressFormat.jpeg,
      );
      if (result != null) return result.path;
    } catch (_) {}
    return sourcePath;
  }

  /// v1.9.9 A1：提取进行中重复点通道时的明确提示（替代原静默 return）。
  void _showBusySnack() {
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(const SnackBar(
          content: Text('正在提取中，可点进度卡右侧的「取消」停止后再试')));
  }

  void _showNeedAiConfigSnack(String message) {
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 4),
          action: SnackBarAction(
            label: '去设置',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const AiSettingsPage(),
                ),
              );
            },
          ),
        ),
      );
  }

  /// 通道 2：选文件（csv / xlsx）→ 解析行矩阵 → 通用列映射页 → 批量预览页。
  /// 全通用：不做任何平台预设，列头千差万别由手动映射 + 记忆机制兜底。
  Future<void> _pickCsv() async {
    // v1.9.9 A1：提取中重复点通道，给明确提示而非静默 return
    if (_extracting) {
      _showBusySnack();
      return;
    }

    final picked = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(label: '订单文件', extensions: ['csv', 'xlsx']),
      ],
    );
    if (picked == null || !mounted) return;

    setState(() {
      _extracting = true;
      _extractProgress = '正在解析文件...';
    });

    try {
      final bytes = await picked.readAsBytes();
      final ext = picked.name.split('.').last.toLowerCase();
      final List<List<String>> table;
      if (ext == 'xlsx') {
        table = XlsxReader.read(File(picked.path));
      } else {
        table = _parseCsvBytes(bytes);
      }
      if (table.isEmpty) {
        throw FormatException('文件为空');
      }
      final header = table.first.map((e) => e.trim()).toList();
      final rows = table.skip(1).toList();
      final hasData = rows.any((r) => r.any((c) => c.trim().isNotEmpty));
      if (!hasData) {
        throw FormatException('文件没有数据行');
      }
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) =>
              OrderCsvMappingPage(header: header, rows: rows),
        ),
      );
    } catch (e) {
      debugPrint('订单文件解析失败: $e');
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..removeCurrentSnackBar()
          ..showSnackBar(const SnackBar(
              content: Text('文件无法解析，请确认是有效的 CSV / Excel 导出文件')));
      }
    } finally {
      if (mounted) {
        setState(() {
          _extracting = false;
          _extractProgress = '';
        });
      }
    }
  }

  /// CSV 字节 → 行矩阵：BOM 剥离 + utf8 容错解码 + csv 包解析（与现有
  /// CSV 导入同款转换器配置）。行内单元格统一转字符串。
  List<List<String>> _parseCsvBytes(List<int> bytes) {
    var content = utf8.decode(bytes, allowMalformed: true);
    if (content.startsWith('\ufeff')) {
      content = content.substring(1);
    }
    final rows = const CsvToListConverter(shouldParseNumbers: false)
        .convert(content);
    return [
      for (final row in rows)
        [for (final cell in row) cell?.toString() ?? ''],
    ];
  }

  /// 使用指引底部弹层：两段通用指引，不点名任何平台。
  void _showGuideSheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        final body = AppText.bodyMedium(sheetContext);
        final hint = AppText.bodyMedium(sheetContext).copyWith(
          color: Theme.of(sheetContext).colorScheme.onSurfaceVariant,
        );
        final title = AppText.titleMedium(sheetContext);
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.lg,
            ),
            children: [
              Text('订单文件哪里来', style: title),
              const SizedBox(height: AppSpacing.sm),
              Text(
                '各电商 / 购物 App 或网页端的个人中心一般有「订单导出」'
                '「个人信息导出」功能，导出得到 CSV 或 Excel 文件后，'
                '回到本页选「导入 CSV / Excel」。有的平台不支持自助导出，'
                '可联系客服申请。订单量大、想一次性迁几十上百条记录时走这条路。',
                style: body,
              ),
              const SizedBox(height: AppSpacing.lg),
              Text('截图怎么截', style: title),
              const SizedBox(height: AppSpacing.sm),
              Text(
                '打开任意购物 App 的订单列表页，把页面截图（一页一图，'
                '长图也可以）。回到本页选「截图 AI 提取」，AI 会读出截图里的'
                '品名、数量、价格、日期，生成物品草稿。只有几条订单、'
                '懒得导出文件时走这条路最快。',
                style: body,
              ),
              const SizedBox(height: AppSpacing.md),
              Text('两个通道的结果都只是草稿，逐行确认后才写入库存。', style: hint),
            ],
          ),
        );
      },
    );
  }
}
