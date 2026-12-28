import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:shared_preferences/shared_preferences.dart';

import '../../services/order_extract_service.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_text.dart';
import 'order_batch_preview_page.dart';

/// CSV/XLSX 通用列映射页（v1.7.15 E4）。
///
/// 任何来源的导出文件：列出列头 + 真实示例值，用户手动指定哪列是
/// 品名/数量/单价/购买日期；映射按列头组合记忆（SharedPreferences），
/// 下次同格式自动映射零操作（定稿：记忆机制）。
class OrderCsvMappingPage extends StatefulWidget {
  const OrderCsvMappingPage({
    super.key,
    required this.header,
    required this.rows,
  });

  /// 列头（已 trim）。
  final List<String> header;

  /// 数据行（不含表头）。
  final List<List<String>> rows;

  @override
  State<OrderCsvMappingPage> createState() => _OrderCsvMappingPageState();
}

enum _FieldRole { name, quantity, price, date, ignore }

class _OrderCsvMappingPageState extends State<OrderCsvMappingPage> {
  late List<_FieldRole> _roles;
  bool _remembered = false;
  // v1.11.8 N4：生成前校验错误改字段级 inline（原来只飘 SnackBar，定位不到映射问题）。
  String? _generateError;

  @override
  void initState() {
    super.initState();
    _roles = [
      for (final h in widget.header) _guessRole(h),
    ];
    _loadRememberedMapping();
  }

  /// 记忆 key：列头组合原样拼接（跨会话稳定，不依赖 hashCode）。
  static String _memoryKey(List<String> header) =>
      'order_import_colmap_${header.join('\u241F')}';

  /// 列头启发式默认映射（不点名任何平台，纯通用词匹配）。
  static _FieldRole _guessRole(String h) {
    final s = h.trim().toLowerCase();
    if (s.contains('品名') ||
        s.contains('商品名') ||
        s.contains('货品') ||
        s.contains('物品') ||
        s.contains('名称')) {
      return _FieldRole.name;
    }
    if (s.contains('数量') || s.contains('件数') || s.contains('个数')) {
      return _FieldRole.quantity;
    }
    if (s.contains('单价') || s.contains('价格')) {
      return _FieldRole.price;
    }
    if (s.contains('日期') || s.contains('时间')) {
      return _FieldRole.date;
    }
    return _FieldRole.ignore;
  }

  Future<void> _loadRememberedMapping() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_memoryKey(widget.header));
    if (raw == null || !mounted) return;
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      if (list.length != widget.header.length) return;
      final roles = <_FieldRole>[];
      for (final v in list) {
        final idx = (v as num).toInt();
        if (idx < 0 || idx >= _FieldRole.values.length) return;
        roles.add(_FieldRole.values[idx]);
      }
      setState(() {
        _roles = roles;
        _remembered = true;
      });
    } catch (_) {
      // 记忆损坏直接忽略，走启发式默认
    }
  }

  Future<void> _saveMapping() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _memoryKey(widget.header),
      jsonEncode([for (final r in _roles) r.index]),
    );
  }

  /// 角色列保持唯一：选新列时同角色旧列自动改为忽略。
  /// v1.13.14 第 8 项：此前只对「品名」去重，数量/单价/日期可多列同角色，
  /// 生成时 indexOf 只取第一列，用户改了也没反应。
  void _setRole(int col, _FieldRole role) {
    setState(() {
      _generateError = null; // v1.11.8 N4：调整映射即清错
      if (role != _FieldRole.ignore) {
        for (var i = 0; i < _roles.length; i++) {
          if (i != col && _roles[i] == role) {
            _roles[i] = _FieldRole.ignore;
          }
        }
      }
      _roles[col] = role;
    });
  }

  String _sampleCell(int col) {
    for (final row in widget.rows) {
      if (col < row.length && row[col].trim().isNotEmpty) {
        final v = row[col].trim();
        return v.length > 24 ? '${v.substring(0, 24)}…' : v;
      }
    }
    return '';
  }

  List<OrderDraftItem> _buildDrafts() {
    final nameIdx = _roles.indexOf(_FieldRole.name);
    if (nameIdx < 0) return const [];
    final qtyIdx = _roles.indexOf(_FieldRole.quantity);
    final priceIdx = _roles.indexOf(_FieldRole.price);
    final dateIdx = _roles.indexOf(_FieldRole.date);

    String? cell(List<String> row, int idx) =>
        idx >= 0 && idx < row.length ? row[idx].trim() : null;

    final drafts = <OrderDraftItem>[];
    for (final row in widget.rows) {
      final name = cell(row, nameIdx) ?? '';
      if (name.isEmpty) continue;
      drafts.add(OrderDraftItem(
        name: name,
        quantity: qtyIdx >= 0
            ? OrderExtractService.parseInt(cell(row, qtyIdx))
            : null,
        price: priceIdx >= 0
            ? OrderExtractService.parseDouble(cell(row, priceIdx))
            : null,
        purchaseDate: dateIdx >= 0
            ? OrderExtractService.normalizeDate(cell(row, dateIdx))
            : null,
      ));
    }
    return drafts;
  }

  Future<void> _generate() async {
    final nameIdx = _roles.indexOf(_FieldRole.name);
    if (nameIdx < 0) {
      // v1.11.8 N4：SnackBar → 字段级 inline（显示在「生成草稿」按钮上方）。
      setState(() => _generateError = '请先指定哪一列是品名');
      return;
    }
    final drafts = _buildDrafts();
    if (drafts.isEmpty) {
      setState(() => _generateError = '没有有效数据行（品名列全空）');
      return;
    }
    setState(() => _generateError = null);
    // 保存映射记忆（即使本次已自动命中，也续期覆盖）
    await _saveMapping();
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        // v1.9.9 A1：标记来源，入库成功后预览页 pop×3 落到添加 Tab
        builder: (context) =>
            OrderBatchPreviewPage(drafts: drafts, fromCsv: true),
      ),
    );
    // v1.9.9 A1：确认入库成功时预览页连 pop 三级（预览+本页+订单导入页）回到添加 Tab；
    // 预览页放弃草稿返回时留在本页，方便调整映射后重新生成。
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final roleLabels = const {
      _FieldRole.name: '品名',
      _FieldRole.quantity: '数量',
      _FieldRole.price: '单价',
      _FieldRole.date: '购买日期',
      _FieldRole.ignore: '忽略',
    };

    return Scaffold(
      appBar: AppBar(title: const Text('列映射')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg, AppSpacing.md, AppSpacing.lg, 0,
            ),
            child: Text(
              _remembered
                  ? '已记住该格式，已自动映射——确认无误可直接生成草稿'
                  : '为每列指定含义，同列头组合会记住映射，下次自动填好',
              style: AppText.bodySmall(context)
                  .copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(AppSpacing.lg),
              itemCount: widget.header.length,
              itemBuilder: (context, i) => _buildColumnRow(context, i, roleLabels),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // v1.11.8 N4：inline 校验错误（原来只有 SnackBar，定位不到映射问题）。
                  if (_generateError != null) ...[
                    Text(
                      _generateError!,
                      style: AppText.bodySmall(context)
                          .copyWith(color: Theme.of(context).colorScheme.error),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: AppSpacing.sm),
                  ],
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _generate,
                      icon: const Icon(Icons.dynamic_feed_outlined),
                      label: Text('生成草稿（${widget.rows.length} 行）'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildColumnRow(
    BuildContext context,
    int i,
    Map<_FieldRole, String> roleLabels,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        color: scheme.surface,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.header[i].isEmpty ? '（空列名）' : widget.header[i],
                  style: AppText.titleMedium(context),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (_sampleCell(i).isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    '示例：${_sampleCell(i)}',
                    style: AppText.bodySmall(context)
                        .copyWith(color: scheme.onSurfaceVariant),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          DropdownButtonFormField<_FieldRole>(
            initialValue: _roles[i],
            isDense: true,
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: AppSpacing.sm),
              // v1.11.8 N4：缺品名列错误时描红提示——原来 SnackBar 飘完就没了，
              // 用户不知道「哪一列算品名、该改哪个下拉」。
              errorText: _generateError != null &&
                      _roles[i] == _FieldRole.ignore &&
                      _roles.indexOf(_FieldRole.name) < 0
                  ? '未指定品名'
                  : null,
            ),
            items: [
              for (final role in _FieldRole.values)
                DropdownMenuItem(
                  value: role,
                  child: Text(roleLabels[role]!),
                ),
            ],
            onChanged: (v) {
              if (v != null) _setRole(i, v);
            },
          ),
        ],
      ),
    );
  }
}
