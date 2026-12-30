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
import 'section_card_header.dart';

/// v1.15.0 V5：附件上传状态机阶段（处理中 → 上传中 → 成功 / 失败可重试）。
enum DocUploadPhase { processing, uploading, failed }

/// v1.15.0 V5：一次待上传（失败可重试，不阻断物品其他字段保存）。
class _PendingDocUpload {
  final List<int> bytes;
  final String originalName;
  final String displayName;
  final String? replaceDocId;
  final String? replaceName;
  DocUploadPhase phase;
  String? error;

  _PendingDocUpload({
    required this.bytes,
    required this.originalName,
    required this.displayName,
    this.replaceDocId,
    this.replaceName,
  }) : phase = DocUploadPhase.processing;
}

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
  // v1.15.0 R24①：加载失败态（原来失败后静默落到「暂无附件」，用户以为真没附件）
  String? _loadError;
  // v1.15.0 V5：当前待上传项（null = 空闲）
  _PendingDocUpload? _pending;

  static const int _maxBytes = 20 * 1024 * 1024;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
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
      // v1.15.0 R24①：失败进错误态（带重试），不再落到空态
      setState(() {
        _loading = false;
        _loadError = '加载附件失败：${e.message}';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = '加载附件失败，请检查网络';
      });
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// v1.15.0 V5：选文件并校验大小（上传与替换共用）。
  Future<XFile?> _pickFile() async {
    try {
      return await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(label: '附件（图片/PDF）', extensions: ['jpg', 'jpeg', 'png', 'webp', 'pdf']),
        ],
      );
    } catch (e) {
      _toast('无法打开文件选择器：${friendlyActionDetail(e.toString())}');
      return null;
    }
  }

  /// v1.15.0 V5：附件展示名输入（默认填原文件名 / 当前名称）。
  Future<String?> _askDocName(String initial) async {
    final controller = TextEditingController(text: initial);
    return showDialog<String>(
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
  }

  Future<void> _pickAndUpload() async {
    if (_busy || _pending != null) return;
    if (_docs.length >= 3) {
      _toast('每件物品最多 3 个附件');
      return;
    }
    final picked = await _pickFile();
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
    final name = await _askDocName(p.basenameWithoutExtension(original));
    if (name == null) return;
    // v1.15.0 V5：进入上传状态机（处理中 → 上传中 → 成功 / 失败重试）
    setState(() {
      _pending = _PendingDocUpload(
        bytes: bytes,
        originalName: original,
        displayName: name.trim(),
      );
    });
    await _runUpload();
  }

  /// v1.15.0 V5：替换附件文件——先确认再上传，新文件上传成功后删除原附件；
  /// 上传失败则原附件保留、可在待上传行重试。
  Future<void> _replace(ItemDocument doc) async {
    if (_busy || _pending != null) return;
    final picked = await _pickFile();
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
    final name = await _askDocName(doc.shownName);
    if (name == null) return;
    if (!mounted) return;
    final ok = await showActionConfirmDialog(
      context: context,
      title: '替换附件',
      message: '将用新文件替换「${doc.shownName}」。\n新文件上传成功后原附件会被删除且不可恢复。',
      confirmLabel: '替换',
      danger: true,
    );
    if (ok != true) return;
    setState(() {
      _pending = _PendingDocUpload(
        bytes: bytes,
        originalName: picked.name.isEmpty ? '未命名' : picked.name,
        displayName: name.trim(),
        replaceDocId: doc.id,
        replaceName: doc.shownName,
      );
    });
    await _runUpload();
  }

  /// v1.15.0 V5：执行一次上传（失败可重试；失败不阻断物品其他字段保存）。
  Future<void> _runUpload() async {
    final pending = _pending;
    if (pending == null) return;
    setState(() {
      _busy = true;
      pending.phase = DocUploadPhase.processing;
      pending.error = null;
    });
    File? tmp;
    try {
      final ext = p.extension(pending.originalName).toLowerCase();
      tmp = File('${Directory.systemTemp.path}/doc_${DateTime.now().microsecondsSinceEpoch}$ext');
      // 处理中：写临时文件（大文件写盘要时间）
      await tmp.writeAsBytes(pending.bytes);
      if (!mounted) return;
      setState(() => pending.phase = DocUploadPhase.uploading);
      await _api.upload(widget.itemId, tmp,
          displayName: pending.displayName.isEmpty ? null : pending.displayName);
      if (pending.replaceDocId != null) {
        try {
          await _api.delete(pending.replaceDocId!);
          if (mounted) _toast('已替换「${pending.replaceName}」');
        } catch (_) {
          if (mounted) _toast('新文件已上传，但原附件删除失败，请手动删除');
        }
      } else if (mounted) {
        _toast('附件已上传（原样保存）');
      }
      if (mounted) setState(() => _pending = null);
      await _load();
    } on ApiException catch (e) {
      _failUpload(pending, '上传失败：${e.message}');
    } catch (e) {
      _failUpload(pending, '上传失败：${friendlyActionDetail(e.toString())}');
    } finally {
      if (tmp != null) {
        try {
          if (await tmp.exists()) await tmp.delete();
        } catch (_) {}
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  void _failUpload(_PendingDocUpload pending, String message) {
    if (!mounted) return;
    setState(() {
      pending.phase = DocUploadPhase.failed;
      pending.error = message;
    });
  }

  void _removePending() {
    setState(() => _pending = null);
  }

  /// v1.15.0 V5：附件类型图标——图片 / PDF / 其他。
  IconData _docIcon(String mime) {
    if (mime == 'application/pdf') return Icons.picture_as_pdf_outlined;
    if (mime.startsWith('image/')) return Icons.image_outlined;
    return Icons.insert_drive_file_outlined;
  }

  /// v1.15.0 V5：待上传行（处理中 / 上传中 / 失败重试 / 移除）。
  Widget _buildPendingRow(BuildContext context, ColorScheme cs) {
    final pending = _pending!;
    final failed = pending.phase == DocUploadPhase.failed;
    final title = pending.displayName.isEmpty
        ? pending.originalName
        : pending.displayName;
    final caption = failed
        ? '${pending.error ?? '上传失败'}（不影响其他字段保存）'
        : (pending.phase == DocUploadPhase.processing ? '处理中…' : '上传中…');
    return Column(
      children: [
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: failed
              ? Icon(Icons.error_outline, color: cs.error)
              : const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
          title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(caption,
              style: AppText.bodySmall(context).copyWith(
                  color: failed ? cs.error : cs.onSurfaceVariant)),
          trailing: failed
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(onPressed: _runUpload, child: const Text('重试')),
                    IconButton(
                      tooltip: '移除',
                      icon: const Icon(Icons.close_outlined, size: AppIconSize.md),
                      onPressed: _removePending,
                    ),
                  ],
                )
              : null,
        ),
        const Divider(height: 1),
      ],
    );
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
            SectionCardHeader(
              icon: Icons.attach_file_outlined,
              iconColor: cs.primary,
              title: '附件（${_docs.length}/3）',
              trailing: widget.canEdit && !_busy && _pending == null
                  ? TextButton.icon(
                      onPressed: _pickAndUpload,
                      icon: const Icon(Icons.add, size: AppIconSize.sm),
                      label: const Text('添加'),
                    )
                  : null,
            ),
            // v1.15.0 V5：待上传项（处理中 / 上传中 / 失败重试）
            if (_pending != null) _buildPendingRow(context, cs),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else if (_loadError != null)
              // v1.15.0 R24①：加载失败给错误态 + 重试（不再伪装成「暂无附件」）
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Row(
                  children: [
                    Icon(Icons.error_outline, size: AppIconSize.md, color: cs.error),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        _loadError!,
                        style: AppText.bodySmall(context)
                            .copyWith(color: cs.onSurfaceVariant),
                      ),
                    ),
                    TextButton(
                      onPressed: _busy ? null : _load,
                      child: const Text('重试'),
                    ),
                  ],
                ),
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
                  // v1.15.0 V5：按类型分图标（图片 / PDF / 其他）
                  leading: Icon(_docIcon(doc.mime), color: cs.primary),
                  title: Text(doc.shownName, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${doc.sizeLabel} · ${doc.mime}',
                      style: AppText.bodySmall(context).copyWith(color: cs.onSurfaceVariant)),
                  trailing: widget.canEdit
                      ? PopupMenuButton<String>(
                          // v1.15.0 R24①：操作进行中禁用菜单，避免并发触发查看/删除
                          enabled: !_busy,
                          onSelected: (action) {
                            if (action == 'view') _view(doc);
                            if (action == 'rename') _rename(doc);
                            // v1.15.0 V5：替换文件（二次确认，新文件上传成功才删原附件）
                            if (action == 'replace') _replace(doc);
                            if (action == 'delete') _delete(doc);
                          },
                          itemBuilder: (_) => const [
                            // v1.15.0 R24①：动作实际是「下载到临时文件后分享」，文案对齐行为
                            PopupMenuItem(value: 'view', child: Text('分享')),
                            PopupMenuItem(value: 'rename', child: Text('重命名')),
                            PopupMenuItem(value: 'replace', child: Text('替换文件')),
                            PopupMenuItem(value: 'delete', child: Text('删除')),
                          ],
                        )
                      : IconButton(
                          icon: const Icon(Icons.ios_share_outlined, size: AppIconSize.md),
                          tooltip: '分享',
                          onPressed: _busy ? null : () => _view(doc),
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
