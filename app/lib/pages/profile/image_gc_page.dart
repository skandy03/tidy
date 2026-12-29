import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/api_client.dart';
import '../../api/maintenance_api.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_text.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/filter_chip.dart';
import '../../widgets/photo_preview.dart';
import '../../widgets/remote_image.dart';
import '../../theme/app_icon_size.dart';

/// 孤儿图片清理：先预览（不删），确认后才执行；24h 宽限期由服务端强制。
/// v1.9.7：全量列出 + 搜索/类型筛选 + 真缩略图 + 点开看大图（owner-only 端点）。
class ImageGcPage extends StatefulWidget {
  const ImageGcPage({super.key});

  @override
  State<ImageGcPage> createState() => _ImageGcPageState();
}

class _ImageGcPageState extends State<ImageGcPage> {
  Map<String, dynamic>? _report;
  String? _error;
  bool _busy = false;

  /// v1.9.7 N1：文件名搜索（大小写不敏感）与类型筛选。
  String _query = '';
  String _kindFilter = 'all'; // all / images / medium / thumbs / documents

  static const _kindLabels = {
    'images': '原图',
    'medium': '详情',
    'thumbs': '缩略图',
    'documents': '文档',
    // v1.13.14 第 10 项：发布中断临时目录与四目录 .tmp 残留
    'images_tmpdir': '临时目录',
    'images_tmp': '原图临时文件',
    'medium_tmp': '详情临时文件',
    'thumbs_tmp': '缩略图临时文件',
    'documents_tmp': '文档临时文件',
  };

  @override
  void initState() {
    super.initState();
    _preview();
  }

  Future<void> _preview() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final api = MaintenanceApi(context.read<ApiClient>());
      final report = await api.previewImageGc();
      if (!mounted) return;
      setState(() {
        _report = report;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ApiException ? e.message : e.toString();
        _busy = false;
      });
    }
  }

  Future<void> _run() async {
    // v1.8.2 D：收敛共享危险确认
    final confirmed = await showActionConfirmDialog(
      context: context,
      title: '确认清理孤儿图片',
      message: '将删除 24 小时前生成、且数据库中没有任何引用的文件（原图/详情/缩略图/文档附件）。'
          '删除不可撤销，建议先确认服务器磁盘已另行备份（JSON 备份只含数据，不含图片）。确定继续？',
      confirmLabel: '确认清理',
      danger: true,
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final api = MaintenanceApi(context.read<ApiClient>());
      final result = await api.runImageGc();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已清理 ${result['deleted_count'] ?? 0} 个文件，'
              '释放 ${_formatBytes(result['deleted_bytes'] ?? 0)}'),
        ),
      );
      // 清理后过滤态重置为全部
      setState(() {
        _query = '';
        _kindFilter = 'all';
      });
      await _preview();
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e is ApiException ? '清理失败：${e.message}' : '清理失败，请稍后重试')),
      );
    }
  }

  static String _formatBytes(Object? value) {
    final bytes = (value is num) ? value.toInt() : 0;
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  /// N5：孤儿图走 O 组 owner-only 端点。ImageTier.medium 由 showPhotoPreview 传入
  /// （respectDataSaver:false 不会降级），映射为 tier=medium；其余 thumb。
  String Function(String, ImageTier) _orphanUrlBuilder(MaintenanceApi api) {
    return (name, tier) => api.orphanImageUrl(name, tier == ImageTier.medium ? 'medium' : 'thumb');
  }

  Widget _buildChip(String value, String label) {
    return AppFilterChip(
      label: label,
      selected: _kindFilter == value,
      onTap: () => setState(() => _kindFilter = value),
    );
  }

  Widget _buildTile(Map<String, dynamic> map, MaintenanceApi api) {
    final name = map['name']?.toString() ?? '';
    final kind = map['kind']?.toString() ?? '';
    final kindLabel = _kindLabels[kind] ?? kind;
    // v10 documents 孤儿不请求图片预览端点（tier 只收 thumb|medium，pdf 无预览）；
    // v1.13.14 第 10 项：.tmp 与 tidy-img-* 临时目录同样不是可预览图片。
    final isDocument = kind == 'documents';
    final isTmp = kind == 'images_tmpdir' || kind.endsWith('_tmp');
    final noPreview = isDocument || isTmp;
    return ListTile(
      dense: true,
      leading: noPreview
          ? Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
              child: Icon(Icons.description_outlined, size: AppIconSize.md),
            )
          : RemoteImage(
              imageFile: name,
              tier: ImageTier.thumb,
              width: 48,
              height: 48,
              borderRadius: BorderRadius.circular(AppRadius.sm),
              urlBuilder: _orphanUrlBuilder(api),
              placeholder: Container(
                width: 48,
                height: 48,
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                child: Icon(Icons.image_outlined, size: AppIconSize.sm),
              ),
            ),
      title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('$kindLabel · ${_formatBytes(map['bytes'])}'),
      onTap: noPreview
          ? null
          : () => showPhotoPreview(context, name, urlBuilder: _orphanUrlBuilder(api)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    final count = (report?['orphan_count'] as num?)?.toInt() ?? 0;
    final bytes = report?['orphan_bytes'];
    final orphans = (report?['orphans'] as List?) ?? const [];

    // N1：先按 kind 过滤，再按文件名模糊匹配（大小写不敏感）；统计卡用全量不受影响。
    final q = _query.trim().toLowerCase();
    final filtered = orphans.where((entry) {
      final map = Map<String, dynamic>.from(entry as Map);
      if (_kindFilter != 'all' && map['kind']?.toString() != _kindFilter) return false;
      if (q.isEmpty) return true;
      return map['name']?.toString().toLowerCase().contains(q) ?? false;
    }).toList();

    final api = MaintenanceApi(context.read<ApiClient>());
    final isFiltering = _query.trim().isNotEmpty || _kindFilter != 'all';

    return Scaffold(
      appBar: AppBar(title: const Text('图片清理')),
      body: _busy && report == null
          ? const Center(child: CircularProgressIndicator())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 头部：统计卡 + 搜索 + 类型筛选（不随列表滚动）
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      AppSpacing.gutter, AppSpacing.lg, AppSpacing.gutter, 0),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('孤儿图片',
                              style: AppText.titleMedium(context)
                                  .copyWith(fontWeight: FontWeight.w600)),
                          const SizedBox(height: AppSpacing.sm),
                          Text(_error != null
                              ? '预检失败：$_error'
                              : '检测到 $count 个无引用文件，共 ${_formatBytes(bytes)}（24 小时宽限期）'),
                          const SizedBox(height: AppSpacing.sm),
                          Text(
                            '仅删除超过 24 小时、且未被任何物品或空间引用的图片。'
                            '定时扫描默认关闭，本页可随时手动清理。',
                            style: AppText.bodySmall(context).copyWith(
                                color: Theme.of(context).colorScheme.onSurfaceVariant),
                          ),
                          const SizedBox(height: AppSpacing.md),
                          FilledButton.icon(
                            onPressed: (count == 0 || _busy || _error != null) ? null : _run,
                            icon: const Icon(Icons.cleaning_services_outlined),
                            label: Text(_busy ? '处理中…' : '立即清理'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                // N2 搜索框
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      AppSpacing.gutter, AppSpacing.md, AppSpacing.gutter, 0),
                  child: TextField(
                    decoration: InputDecoration(
                      hintText: '搜索文件名…',
                      prefixIcon: const Icon(Icons.search_outlined, size: AppIconSize.md),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                      ),
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
                      isDense: true,
                    ),
                    onChanged: (value) => setState(() => _query = value),
                  ),
                ),
                // N2 类型筛选 chip
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.gutter),
                  child: Wrap(
                    spacing: AppSpacing.sm,
                    children: [
                      _buildChip('all', '全部'),
                      _buildChip('images', '原图'),
                      _buildChip('medium', '详情'),
                      _buildChip('thumbs', '缩略图'),
                      _buildChip('documents', '文档'),
                    ],
                  ),
                ),
                // N3 标题：动态条数 + 已筛选标记
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      AppSpacing.gutter, AppSpacing.md, AppSpacing.gutter, AppSpacing.xs),
                  child: Text(
                    isFiltering
                        ? '孤儿图片清单（筛选出 ${filtered.length} / $count 条）'
                        : '孤儿图片清单（显示 ${filtered.length} / $count 条）',
                    style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                // N3/N4 全量列表 + 空态
                Expanded(
                  child: filtered.isEmpty
                      ? count == 0
                          ? const SizedBox.shrink()
                          : Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.search_off_outlined,
                                      size: AppIconSize.notice, color: Theme.of(context).colorScheme.outline),
                                  const SizedBox(height: AppSpacing.sm),
                                  Text('没有匹配的图片，试试清空搜索或切换类型',
                                      style: AppText.bodyMedium(context)),
                                  const SizedBox(height: AppSpacing.xs),
                                  TextButton(
                                    onPressed: () => setState(() {
                                      _query = '';
                                      _kindFilter = 'all';
                                    }),
                                    child: const Text('清空筛选'),
                                  ),
                                ],
                              ),
                            )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(
                              AppSpacing.gutter, 0, AppSpacing.gutter, AppSpacing.lg),
                          itemCount: filtered.length,
                          itemBuilder: (context, index) =>
                              _buildTile(Map<String, dynamic>.from(filtered[index] as Map), api),
                        ),
                ),
              ],
            ),
    );
  }
}
