import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/api_client.dart';
import '../../api/maintenance_api.dart';
import '../../theme/app_text.dart';

/// 孤儿图片清理：先预览（不删），确认后才执行；24h 宽限期由服务端强制。
class ImageGcPage extends StatefulWidget {
  const ImageGcPage({super.key});

  @override
  State<ImageGcPage> createState() => _ImageGcPageState();
}

class _ImageGcPageState extends State<ImageGcPage> {
  Map<String, dynamic>? _report;
  String? _error;
  bool _busy = false;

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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认清理孤儿图片'),
        content: const Text(
          '将删除 24 小时前生成、且数据库中没有任何引用的图片文件（原图/详情/缩略图）。'
          '删除不可撤销，建议先确认服务器磁盘已另行备份（JSON 备份只含数据，不含图片）。确定继续？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认清理'),
          ),
        ],
      ),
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

  @override
  Widget build(BuildContext context) {
    final report = _report;
    final count = (report?['orphan_count'] as num?)?.toInt() ?? 0;
    final bytes = report?['orphan_bytes'];
    final orphans = (report?['orphans'] as List?) ?? const [];
    final shown = orphans.length > 20 ? orphans.sublist(0, 20) : orphans;

    return Scaffold(
      appBar: AppBar(title: const Text('图片清理')),
      body: _busy && report == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('孤儿图片',
                            style: AppText.titleMedium(context).copyWith(fontWeight: FontWeight.bold)),
                        const SizedBox(height: 8),
                        Text(_error != null
                            ? '预检失败：$_error'
                            : '检测到 $count 个无引用文件，共 ${_formatBytes(bytes)}（24 小时宽限期）'),
                        const SizedBox(height: 8),
                        Text(
                          '仅删除超过 24 小时、且未被任何物品或空间引用的图片。'
                          '定时扫描默认关闭，本页可随时手动清理。',
                          style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: (count == 0 || _busy || _error != null) ? null : _run,
                          icon: const Icon(Icons.cleaning_services_outlined),
                          label: Text(_busy ? '处理中…' : '立即清理'),
                        ),
                      ],
                    ),
                  ),
                ),
                if (shown.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const Text('预计清理（前 20 条）',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  ...shown.map((entry) {
                    final map = Map<String, dynamic>.from(entry as Map);
                    return ListTile(
                      dense: true,
                      leading: const Icon(Icons.image_outlined, size: 18),
                      title: Text(map['name']?.toString() ?? '',
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text('${map['kind']} · ${_formatBytes(map['bytes'])}'),
                    );
                  }),
                ],
              ],
            ),
    );
  }
}
