import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../api/api_client.dart';
import '../api/documents_api.dart';
import '../models/models.dart';
import '../theme/app_spacing.dart';
import '../theme/app_text.dart';
import 'danger_confirm_dialog.dart';
import 'empty_state_view.dart';
import 'error_state_view.dart';
import '../theme/app_icon_size.dart';

/// v1.12.0 物品文档附件区（原样直存，不压缩、不重编码）。
///
/// - 选文件用已在 pubspec 的 `file_selector`，不新增依赖；
/// - 上传走 ApiClient.uploadFile multipart，展示名可自定义；
/// - 旧服务端（404/无此端点）静默隐藏整块，避免旧 NAS 处处报错。
class ItemDocumentsSection extends StatefulWidget {
  final String itemId;
  final bool canEdit;

  /// v1.13.2：附件数变化回调（成功 = docs.length；404/405 旧服务端 = 0；
  /// 其余加载失败不回调，避免抖动把头部胶囊闪没）。
  final ValueChanged<int>? onCountChanged;

  const ItemDocumentsSection({
    super.key,
    required this.itemId,
    required this.canEdit,
    this.onCountChanged,
  });

  @override
  State<ItemDocumentsSection> createState() => _ItemDocumentsSectionState();
}

class _ItemDocumentsSectionState extends State<ItemDocumentsSection> {
  final _api = DocumentsApi(ApiClient.instance);
  List<ItemDocument> _docs = [];
  bool _loading = true;
  bool _busy = false;
  bool _hidden = false;

  static const int _maxBytes = 20 * 1024 * 1024;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final docs = await _api.list(widget.itemId);
      if (!mounted) return;
      setState(() {
        _docs = docs;
        _loading = false;
        _hidden = false;
      });
      widget.onCountChanged?.call(docs.length);
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.statusCode == 404 || e.statusCode == 405) {
        setState(() {
          _hidden = true;
          _loading = false;
        });
        widget.onCountChanged?.call(0);
        return;
      }
      setState(() => _loading = false);
      _toast('加载附件失败：${e.message}');
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
      _toast('加载附件失败，请检查网络');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _pickAndUpload() async {
    if (_busy) return;
    if (_docs.length >= 3) {
      _toast('每件物品最多 3 个附件');
      return;
    }
    final XFile? picked;
    try {
      picked = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(label: '附件（图片/PDF）', extensions: ['jpg', 'jpeg', 'png', 'webp', 'pdf']),
        ],
      );
    } catch (e) {
      _toast('无法打开文件选择器：${friendlyActionDetail(e.toString())}');
      return;
    }
    if (picked == null) return;
    final bytes = await picked.readAsBytes();
    if (bytes.length > _maxBytes) {
      _toast('附件超过 20MB，请压缩或拆分后再上传');
      return;
    }
    if (bytes.isEmpty) {
      _toast('文件为空');
      return;
    }
    final original = picked.name.isEmpty ? '未命名' : picked.name;
    final baseName = p.basenameWithoutExtension(original);
    final controller = TextEditingController(text: baseName);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('附件名称'),
        content: TextField(
          controller: controller,
          maxLength: 100,
          decoration: const InputDecoration(
            labelText: '展示名称（可自定义）',
            helperText: '留空则回落原文件名',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('上传')),
        ],
      ),
    );
    if (name == null) return;

    final ext = p.extension(original).toLowerCase();
    final tmp = File('${Directory.systemTemp.path}/doc_${DateTime.now().microsecondsSinceEpoch}$ext');
    setState(() => _busy = true);
    try {
      await tmp.writeAsBytes(bytes);
      await _api.upload(widget.itemId, tmp, displayName: name.trim().isEmpty ? null : name.trim());
      await _load();
      if (mounted) _toast('附件已上传（原样保存）');
    } on ApiException catch (e) {
      _toast('上传失败：${e.message}');
    } catch (e) {
      _toast('上传失败：${friendlyActionDetail(e.toString())}');
    } finally {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rename(ItemDocument doc) async {
    final controller = TextEditingController(text: doc.displayName ?? '');
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重命名附件'),
        content: TextField(
          controller: controller,
          maxLength: 100,
          decoration: const InputDecoration(
            labelText: '展示名称',
            helperText: '留空则恢复原文件名，不影响磁盘文件',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('保存')),
        ],
      ),
    );
    if (name == null) return;
    setState(() => _busy = true);
    try {
      await _api.rename(doc.id, name.trim().isEmpty ? null : name.trim());
      await _load();
    } on ApiException catch (e) {
      _toast('重命名失败：${e.message}');
    } catch (e) {
      _toast('重命名失败：${friendlyActionDetail(e.toString())}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(ItemDocument doc) async {
    final ok = await showActionConfirmDialog(
      context: context,
      title: '删除附件',
      message: '确定删除「${doc.shownName}」？此操作不可恢复。',
      confirmLabel: '删除',
      danger: true,
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await _api.delete(doc.id);
      await _load();
    } on ApiException catch (e) {
      _toast('删除失败：${e.message}');
    } catch (e) {
      _toast('删除失败：${friendlyActionDetail(e.toString())}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _view(ItemDocument doc) async {
    setState(() => _busy = true);
    File? tmp;
    try {
      final bytes = await _api.downloadBytes(doc.id);
      final ext = p.extension(doc.originalName).toLowerCase();
      final safeName = doc.shownName.replaceAll(RegExp(r'[/\\:*?"<>|\x00-\x1f]'), '_');
      tmp = File('${Directory.systemTemp.path}/doc_view_${DateTime.now().microsecondsSinceEpoch}_$safeName$ext');
      await tmp.writeAsBytes(bytes);
      await SharePlus.instance.share(ShareParams(files: [XFile(tmp.path)]));
    } on ApiException catch (e) {
      _toast('查看失败：${e.message}');
    } catch (e) {
      _toast('查看失败：${friendlyActionDetail(e.toString())}');
    } finally {
      // v1.13.0 E：分享临时文件用完即删（系统级 tmp 不能只留到进程结束）
      if (tmp != null) {
        try {
          if (await tmp.exists()) await tmp.delete();
        } catch (_) {}
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_hidden) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.attach_file_outlined, size: AppIconSize.md, color: cs.primary),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text('附件（${_docs.length}/3）', style: AppText.titleMedium(context)),
                ),
                if (widget.canEdit && !_busy)
                  TextButton.icon(
                    onPressed: _pickAndUpload,
                    icon: const Icon(Icons.add, size: AppIconSize.sm),
                    label: const Text('添加'),
                  ),
              ],
            ),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else if (_docs.isEmpty)
              EmptyStateView(
                expand: false,
                compact: true,
                icon: Icons.attach_file_outlined,
                title: '暂无附件',
                message: '支持 JPG/PNG/WebP/PDF，单文件 ≤20MB，原样保存',
              )
            else ...[
              const SizedBox(height: AppSpacing.xs),
              for (final doc in _docs) ...[
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    doc.mime == 'application/pdf'
                        ? Icons.picture_as_pdf_outlined
                        : Icons.image_outlined,
                    color: cs.primary,
                  ),
                  title: Text(doc.shownName, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${doc.sizeLabel} · ${doc.mime}',
                      style: AppText.bodySmall(context).copyWith(color: cs.onSurfaceVariant)),
                  trailing: widget.canEdit
                      ? PopupMenuButton<String>(
                          onSelected: (action) {
                            if (action == 'view') _view(doc);
                            if (action == 'rename') _rename(doc);
                            if (action == 'delete') _delete(doc);
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'view', child: Text('查看')),
                            PopupMenuItem(value: 'rename', child: Text('重命名')),
                            PopupMenuItem(value: 'delete', child: Text('删除')),
                          ],
                        )
                      : IconButton(
                          icon: const Icon(Icons.open_in_new_outlined, size: AppIconSize.md),
                          tooltip: '查看',
                          onPressed: () => _view(doc),
                        ),
                  onTap: _busy ? null : () => _view(doc),
                ),
                const Divider(height: 1),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
