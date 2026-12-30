import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../api/api_client.dart';
import '../../models/models.dart';
import '../../providers/house_provider.dart';
import '../../providers/item_provider.dart';
import '../../providers/space_provider.dart';
import '../../providers/category_provider.dart';
import '../../providers/tag_provider.dart';
import '../../providers/attribute_provider.dart';
// v1.9.3 G2：导入设置后必须重载 AI 内存态（页面显示与防旧内存覆盖）
import '../../providers/ai_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/server_settings_provider.dart';
import '../../services/import_export_service.dart';
import '../../services/backup_reminder_service.dart';
import '../../services/settings_backup_service.dart';
import '../../services/snapshot_report_service.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/error_state_view.dart';
import 'backup_guide_page.dart';
import '../../widgets/app_section_title.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_text.dart';
import '../../theme/data_palette.dart';
import '../../theme/app_icon_size.dart';

/// 备份与恢复（v1.7.20 P7：页内分「服务器数据 / 物品数据 / 本机设置」三块）：
/// - 服务器数据：服务器备份指引（数据库+图片打包）
/// - 物品数据：JSON/CSV 导出导入
/// - 本机设置：扫码/AI 配置导出导入 JSON
/// 备份提醒卡已迁「提醒设置」页（v1.7.20 P7f）；含图 ZIP 入口已删（服务端能力保留）。
class BackupTransferPage extends StatefulWidget {
  const BackupTransferPage({super.key});

  @override
  State<BackupTransferPage> createState() => _BackupTransferPageState();
}

class _BackupTransferPageState extends State<BackupTransferPage> {
  bool _isProcessing = false;
  String _statusMessage = '';
  // v1.8.2 B5：结构化成功判定，不再依赖「成功」文案前缀
  bool _statusIsSuccess = false;
  double _progress = 0;

  // 本地设置备份（迁自 BackupSettingsPage）
  bool _isExportingSettings = false;
  // v1.15.0 R24④：只读快照导出态（防抖 + 按钮进度）
  bool _isExportingSnapshot = false;
  // v1.15.0 R24⑪：最近一次导入的跳过行明细（供「查看全部 N 条」）
  List<String> _importErrors = [];
  bool _isImportingSettings = false;

  @override
  Widget build(BuildContext context) {
    // v6 5.4：服务端数据导出/导入仅屋主可见（成员与查看角色隐藏入口，
    // 服务端 export/import 仍 owner-only 裁决）；本机设置备份对全员开放。
    final houseProvider = context.watch<HouseProvider>();
    final isOwner = houseProvider.isOwner;
    // v1.13.9 第 7 项：零家庭用户也要能看到「从备份恢复」入口——v1.13.8 服务端已放行
    // 零家庭导入，但客户端 isOwner 是 fail-closed，整段隐藏会让恢复场景在 App 内没有入口；
    // 导出等写侧仍仅屋主可见（见下方内层 if (isOwner)）。
    final canRestore = houseProvider.canRestoreEntry;
    return Scaffold(
      appBar: AppBar(
        title: const Text('备份与恢复'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          if (canRestore) ...[
            const AppSectionTitle('服务器数据', first: true),
            _buildBackupHint(context),
            const SizedBox(height: AppSpacing.xl),
            const AppSectionTitle('物品数据'),
            if (isOwner) ...[
              _buildExportSection(context),
              const SizedBox(height: AppSpacing.lg),
            ],
            _buildImportSection(context),
            const SizedBox(height: AppSpacing.lg),
            // v1.14.0 F3-B2.2：全量恢复独立危险分区 + danger 确认
            _buildDangerRestoreSection(context),
            const SizedBox(height: AppSpacing.xl),
          ],
          // v1.13.14 第 2 项：非屋主不再「点了没反应也不解释」——明确说明原因与替代
          if (!canRestore) _buildOwnerOnlyNotice(context),
          // v1.12.0 改动 2：只读清单快照对所有成员开放（不受上方 owner-only 闸限制）
          AppSectionTitle('只读快照', first: !canRestore),
          Card(
            child: ListTile(
              leading: _tintedIcon(Icons.description_outlined,
                  Theme.of(context).colorScheme.primary),
              title: const Text('导出只读快照'),
              subtitle: const Text('全家庭物品清单（文本 / PDF，不含附件，非实时）'),
              // v1.15.0 R24④：导出中禁点（防抖）+ 进度指示
              onTap: _isExportingSnapshot ? null : _shareSnapshotDialog,
              trailing: _isExportingSnapshot
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : null,
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          const AppSectionTitle('本机设置'),
          _buildSettingsBackupSection(context),
          if (_isProcessing) ...[
            const SizedBox(height: AppSpacing.xl),
            _buildProgressIndicator(),
          ],
          if (_statusMessage.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.lg),
            _buildStatusMessage(),
          ],
        ],
      ),
    );
  }

  /// v1.7.20 P7d：区块标题（titleMedium，与扫码设置页/系统设置页同款视觉）。
  /// v1.9.3 G3：淡色圆底图标（F7/F8 `_tintedIcon` 同款规格，34dp 圆底 alpha 0.15）。
  Widget _tintedIcon(IconData icon, Color color) {
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: AppIconSize.md, color: color),
    );
  }

  /// v1.13.14 第 2 项：非屋主看到的解释卡（服务器备份/恢复仅屋主可操作）。
  Widget _buildOwnerOnlyNotice(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.surfaceContainerLow,
      child: ListTile(
        leading: _tintedIcon(Icons.lock_outline, scheme.outline),
        title: const Text('服务器备份与恢复仅屋主可操作'),
        subtitle: const Text(
            '家人可用下方「只读快照」导出清单；需要备份/恢复请让屋主操作，\n'
            '或在「家庭管理 → 成员」转让屋主身份'),
      ),
    );
  }

  /// v1.9.3 G3：提示卡收敛为单 ListTile——图标圆底、文案一句、点击直达指引。
  Widget _buildBackupHint(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.primaryContainer,
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: _tintedIcon(Icons.cloud_sync_outlined, scheme.primary),
        title: const Text('大量图片怎么备份？'),
        subtitle: Text(
          '照片存放在服务器，较多时推荐直接备份服务器数据目录（一次打包数据库 + 图片）。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        trailing: Icon(Icons.chevron_right_outlined, color: scheme.onPrimaryContainer),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const BackupGuidePage()),
        ),
      ),
    );
  }

  Widget _buildExportSection(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // v1.9.3 G3：卡头与 tile 统一节奏（图标圆底 + 副标题，间距收紧）
          ListTile(
            leading: _tintedIcon(Icons.upload_file_outlined, AppDataPalette.functionIcon['share']!),
            title: Text('导出物品数据',
                style: Theme.of(context).textTheme.titleMedium),
            subtitle: Text(
              '推荐用 JSON 做日常备份；图片由服务器自身负责',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const Divider(height: 1),
          ListTile(
            leading: _tintedIcon(Icons.code_outlined, scheme.primary),
            title: const Text('导出为 JSON（推荐）'),
            subtitle: const Text('完整数据，不含图片，适合日常备份'),
            trailing: const Icon(Icons.chevron_right_outlined),
            onTap: _isProcessing ? null : () => _handleExport('json'),
          ),
          ListTile(
            leading: _tintedIcon(Icons.table_chart_outlined, scheme.primary),
            title: const Text('导出为 CSV'),
            subtitle: const Text('物品列表，可用 Excel 打开查看'),
            trailing: const Icon(Icons.chevron_right_outlined),
            onTap: _isProcessing ? null : () => _handleExport('csv'),
          ),
        ],
      ),
    );
  }

  Widget _buildImportSection(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            leading: _tintedIcon(Icons.download_outlined, AppDataPalette.functionIcon['import']!),
            title: Text('导入物品数据',
                style: Theme.of(context).textTheme.titleMedium),
            subtitle: Text(
              'JSON 为全量恢复（含所有家庭）；CSV 在当前家庭下新增物品',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const Divider(height: 1),
          ListTile(
            leading: _tintedIcon(Icons.table_chart_outlined, scheme.primary),
            title: const Text('导入 CSV'),
            subtitle: const Text('在当前家庭下新增物品（单事务，失败自动回滚不留半截数据）'),
            trailing: const Icon(Icons.chevron_right_outlined),
            onTap: _isProcessing ? null : () => _handleImport('csv'),
          ),
        ],
      ),
    );
  }

  /// v1.14.0 F3-B2.2：全量恢复独立危险分区（与 CSV 新增物品分离，避免误点）。
  Widget _buildDangerRestoreSection(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: _tintedIcon(Icons.warning_amber_outlined, scheme.error),
        title: Text('全量恢复（JSON）',
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(color: scheme.error)),
        subtitle: const Text(
            '危险操作：按文件内容重建所有家庭/空间/物品，与当前所选家庭无关；'
            '已存在记录按 id 复用，执行前请务必先导出当前备份'),
        trailing: const Icon(Icons.chevron_right_outlined),
        onTap: _isProcessing ? null : () => _handleImport('json'),
      ),
    );
  }

  /// 本地设置备份（迁自 BackupSettingsPage）：仅扫码/AI 配置，不含物品数据。
  /// v1.9.3 G3：图标圆底化、说明精简两行、两个按钮等宽排布。
  Widget _buildSettingsBackupSection(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _tintedIcon(Icons.settings_backup_restore, AppDataPalette.functionIcon['backup']!),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('本机设置 · 备份与恢复',
                          style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        '仅扫码 API（商品/图书）与 AI 提供商/模型配置，不含物品数据',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed:
                        _isExportingSettings ? null : _exportSettings,
                    icon: _isExportingSettings
                        ? const SizedBox(
                            width: AppSpacing.lg,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.upload_file_outlined, size: AppIconSize.sm),
                    label: const Text('导出设置'),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed:
                        _isImportingSettings ? null : _importSettings,
                    icon: _isImportingSettings
                        ? const SizedBox(
                            width: AppSpacing.lg,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download_outlined, size: AppIconSize.sm),
                    label: const Text('恢复设置'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ---------- 本地设置导入导出（迁自 BackupSettingsPage） ----------

  Future<void> _exportSettings() async {
    // v1.14.0 F3-B2.3：明文 Key 警告前置到分享/生成文件之前
    final warned = await showActionConfirmDialog(
      context: context,
      title: '导出含明文密钥的设置备份',
      message: '导出文件将包含本机扫码 / AI 服务商的明文 API Key 与服务器地址。'
          '任何拿到该文件的人都能直接使用这些密钥，请确认仅分享给可信对象并妥善保管。',
      confirmLabel: '仍要导出',
      danger: true,
      dangerNote: '文件含明文密钥，泄露需立即轮换对应 API Key',
    );
    if (warned != true) return;
    setState(() => _isExportingSettings = true);
    try {
      final service = SettingsBackupService();
      final jsonStr = await service.exportSettings();

      final tempDir = await Directory.systemTemp.createTemp('tidy');
      final file = File(
          '${tempDir.path}/tidy_settings_${DateTime.now().millisecondsSinceEpoch}.json');
      try {
        await file.writeAsString(jsonStr);

        if (!mounted) return;
        // v1.13.8 第 9 项 9.3：设置备份含本机扫码/AI 明文 Key，明确提示并分享后清理临时文件
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(file.path)],
            subject: '简物设置备份',
            text: '简物本机设置备份（含扫码/AI 明文 Key，请妥善保管，勿发给他人）',
          ),
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('备份含本机明文 Key，请妥善保管')),
          );
        }
      } finally {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('导出失败，请稍后重试')),
        );
      }
    } finally {
      if (mounted) setState(() => _isExportingSettings = false);
    }
  }

  Future<void> _importSettings() async {
    setState(() => _isImportingSettings = true);
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          XTypeGroup(label: 'JSON', extensions: ['json']),
        ],
      );
      if (file == null) return;

      final content = await file.readAsString();
      final service = SettingsBackupService();
      final (success, message, providerCount, modelCount) =
          await service.importSettings(content);

      if (!mounted) return;
      if (success) {
        // v1.9.3 G2：导入只写了 SharedPreferences，AI 设置页读的是内存态——
        // 不重载则界面纹丝不动；且之后 AI 页任何一次保存会把旧内存态整包
        // 写回，覆盖抹掉刚导入的配置。init() 重读 prefs 并 notifyListeners。
        await context.read<AiProviderProvider>().init();
        if (!mounted) return;
        // v1.13.12 第 8 项（F7）：提醒/显示/模块/热敏等设置与服务器档案同样
        // 只改了 prefs，必须重载内存态；单段失败不阻塞其余重载。
        try {
          await context.read<SettingsProvider>().init();
        } catch (e) {
          debugPrint('导入后重载设置失败: $e');
        }
        if (!mounted) return;
        try {
          await context.read<ServerSettingsProvider>().init();
        } catch (e) {
          debugPrint('导入后重载服务器档案失败: $e');
        }
        if (!mounted) return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), backgroundColor: success ? null : Theme.of(context).colorScheme.error),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('导入失败，请稍后重试')),
        );
      }
    } finally {
      if (mounted) setState(() => _isImportingSettings = false);
    }
  }

  // ---------- 物品数据导入导出（原逻辑不变） ----------

  Widget _buildProgressIndicator() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          children: [
            LinearProgressIndicator(value: _progress > 0 ? _progress : null),
            const SizedBox(height: AppSpacing.md),
            Text(
              _isProcessing ? '正在处理...' : '处理完成',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusMessage() {
    final isSuccess = _statusIsSuccess;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Row(
          children: [
            Icon(
              isSuccess ? Icons.check_circle_outline : Icons.error_outline,
              color: isSuccess ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.error,
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _statusMessage,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  // v1.15.0 R24⑪：导入后不再只看前 5 条——给完整清单入口
                  if (_importErrors.length > 5) ...[
                    const SizedBox(height: AppSpacing.xs),
                    TextButton(
                      onPressed: () =>
                          _showImportErrors('被跳过的行', _importErrors),
                      child: Text('查看全部 ${_importErrors.length} 条'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// v1.15.0 R24⑪：跳过行清单（每页 20 条），确认前与导入后共用。
  Future<void> _showImportErrors(String title, List<String> lines) async {
    if (lines.isEmpty) return;
    const pageSize = 20;
    var page = 0;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final totalPages = ((lines.length - 1) ~/ pageSize) + 1;
          final start = page * pageSize;
          final end =
              (start + pageSize) > lines.length ? lines.length : start + pageSize;
          return AlertDialog(
            title: Text('$title（共 ${lines.length} 条）'),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final l in lines.sublist(start, end))
                            Padding(
                              padding:
                                  const EdgeInsets.only(bottom: AppSpacing.xs),
                              child: Text(l, style: AppText.bodySmall(ctx)),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (totalPages > 1) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Text('第 ${page + 1} / $totalPages 页',
                            style: AppText.bodySmall(ctx)),
                        IconButton(
                          tooltip: '上一页',
                          onPressed: page == 0
                              ? null
                              : () => setDialogState(() => page--),
                          icon: const Icon(Icons.chevron_left),
                        ),
                        IconButton(
                          tooltip: '下一页',
                          onPressed: page >= totalPages - 1
                              ? null
                              : () => setDialogState(() => page++),
                          icon: const Icon(Icons.chevron_right),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('知道了'),
              ),
            ],
          );
        },
      ),
    );
  }

  /// v1.15.0 R24⑪：CSV 有跳过行时的确认前提示——可直接查看行号明细再决定。
  Future<bool?> _showCsvSkipPreview(List<String> lines) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('有 ${lines.length} 行将被跳过'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('名称为空、数量或单价无法识别的行不会导入，可先核对再继续。'),
            const SizedBox(height: AppSpacing.sm),
            for (final l in lines.take(3))
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                child: Text('· $l', style: AppText.bodySmall(ctx)),
              ),
            if (lines.length > 3)
              Text('… 其余 ${lines.length - 3} 行',
                  style: AppText.bodySmall(ctx)),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => _showImportErrors('将被跳过的行', lines),
                child: Text('查看 ${lines.length} 条错误'),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('继续导入'),
          ),
        ],
      ),
    );
  }

  Future<void> _handleExport(String format) async {
    final apiClient = context.read<ApiClient>();
    final houseProvider = context.read<HouseProvider>();
    final house = houseProvider.currentHouse;
    if (house == null) {
      _showMessage('请先选择一个家庭');
      return;
    }

    // v1.7.18 P8：CSV 支持勾选多个家庭一起导出（JSON 本就是服务端全量）。
    List<House>? pickedHouses;
    if (format == 'csv') {
      pickedHouses = await _showCsvFamilyDialog();
      if (pickedHouses == null) return;
    } else {
      final confirmed = await _showConfirmDialog(
        '确认导出',
        // JSON 走 /api/export 全量导出，并非只导当前家庭
        '将导出服务器全部数据（包含所有家庭）为 JSON 格式？',
      );
      if (confirmed != true) return;
    }

    setState(() {
      _isProcessing = true;
      _progress = 0;
      _statusMessage = '';
    });

    try {
      final service = ImportExportService(apiClient);
      String filePath;

      setState(() => _progress = 0.3);

      switch (format) {
        case 'json':
          filePath = await service.exportToJson(house.id);
          break;
        case 'csv':
          filePath = await service.exportToCsv(pickedHouses!);
          break;
        default:
          throw Exception('不支持的格式');
      }

      setState(() => _progress = 1.0);

      final file = File(filePath);
      final exists = await file.exists();
      if (exists) {
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(filePath)],
            subject: '简物数据导出',
          ),
        );
      }

      // CSV 只含物品列表，不算有效备份；JSON 计入。
      if (format != 'csv') {
        await BackupReminderService().markBackedUp();
      }
      setState(() {
        _statusMessage = '成功导出 ${format.toUpperCase()} 文件';
        _statusIsSuccess = true;
      });
    } catch (e) {
      debugPrint('导出失败: $e');
      setState(() {
        _statusMessage = '导出失败，请重试；若持续失败请检查存储权限';
        _statusIsSuccess = false;
      });
    } finally {
      setState(() => _isProcessing = false);
    }
  }

  /// v1.7.18 P8：CSV 导出家庭复选对话框。
  /// 默认勾选当前家庭，至少勾 1 个才能导出；取消返回 null。
  Future<List<House>?> _showCsvFamilyDialog() async {
    final houseProvider = context.read<HouseProvider>();
    final houses = houseProvider.houses;
    final current = houseProvider.currentHouse;
    if (houses.isEmpty || current == null) {
      _showMessage('请先选择一个家庭');
      return null;
    }
    final selected = <String>{current.id};
    return showDialog<List<House>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: const Text('选择导出家庭'),
          content: SizedBox(
            width: double.maxFinite,
            // v1.13.14 第 6 项：家庭列表改懒加载（此前一次性构造全部家庭行）
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: houses.length,
              itemBuilder: (context, index) {
                final h = houses[index];
                return CheckboxListTile(
                  key: ValueKey('export-house-${h.id}'),
                  value: selected.contains(h.id),
                  onChanged: (checked) => setDialog(() {
                    checked == true
                        ? selected.add(h.id)
                        : selected.remove(h.id);
                  }),
                  title: Text(
                    h.id == current.id ? '${h.name}（当前）' : h.name,
                  ),
                  dense: true,
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(
                      ctx, houses.where((h) => selected.contains(h.id)).toList()),
              child: const Text('导出'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleImport(String format) async {
    List<String> allowedExtensions;
    switch (format) {
      case 'json':
        allowedExtensions = ['json'];
        break;
      case 'csv':
        allowedExtensions = ['csv'];
        break;
      default:
        return;
    }

    final picked = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(label: format.toUpperCase(), extensions: allowedExtensions),
      ],
    );

    if (picked == null) return;
    final filePath = picked.path;

    if (!mounted) return;
    final houseProvider = context.read<HouseProvider>();
    final house = houseProvider.currentHouse;
    if (house == null) {
      _showMessage('请先选择一个家庭');
      return;
    }

    // 第一步：预检（服务端 dry_run / CSV 客户端统计），不写任何数据
    setState(() {
      _isProcessing = true;
      _progress = 0.1;
      _statusMessage = '正在预检…';
      _statusIsSuccess = false;
    });
    ImportPreview preview;
    try {
      final service = ImportExportService(context.read<ApiClient>());
      preview = format == 'csv'
          ? await service.previewCsv(filePath, houseId: house.id)
          : await service.previewImportFile(filePath);
    } catch (e) {
      if (!mounted) return;
      debugPrint('导入预检失败: $e');
      setState(() {
        _isProcessing = false;
        _statusMessage = '预检失败：文件可能不完整或已损坏';
        _statusIsSuccess = false;
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _isProcessing = false;
      _statusMessage = '';
    });

    // v1.7.18 P8：CSV 含「家庭」列且多家庭时，确认弹窗明示归属不保留。
    final csvFamilyWarning = preview.familyCount > 1
        ? '\n⚠️ 该文件含 ${preview.familyCount} 个家庭的数据，'
            '将全部导入当前家庭「${house.name}」，家庭归属不保留。\n'
        : '';
    // v1.13.9 第 9 项：命中公式转义的单元格提示（导入时会还原为原文）
    final csvFormulaNote = preview.escapedCells > 0
        ? '\nℹ️ 文件中有 ${preview.escapedCells} 个单元格带公式转义前缀（\'= 等），'
            '导入时还原为原文。\n'
        : '';
    final confirmMessage = format == 'csv'
        ? '将 CSV 文件导入到「${house.name}」？\n\n'
            '新增 ${preview.createdItems} 件 · 复用 ${preview.reusedItems} 件 · '
            '跳过 ${preview.skippedItems} 件\n'
            '$csvFamilyWarning'
            '$csvFormulaNote'
            'CSV 按 ID / 短码复用已有物品，重复导入不会翻倍；'
            '位置/分类/属性不存在时自动创建；名称为空、数量或单价无法识别的行会跳过，'
            '并报出具体行号。'
            '整个导入为单事务，失败自动回滚，不会留下半截数据。'
        : '导入 ${format.toUpperCase()} 文件？\n\n'
            '新增 ${preview.createdItems} 件 · 复用 ${preview.reusedItems} 件 · '
            '跳过 ${preview.skippedItems} 件 · 图片 ${preview.images} 张\n\n'
            '注意：JSON 是全量恢复——按文件内容重建所有家庭/空间/物品，'
            '与当前所选家庭无关；已存在的记录按 id 复用，不会重复创建。'
            '预检不修改数据，以实际导入结果为准。';
    // v1.15.0 R24⑪：CSV 有跳过行时，先给「查看 N 条错误」入口（确认前可见）
    if (format == 'csv' && preview.errorLines.isNotEmpty) {
      final proceed = await _showCsvSkipPreview(preview.errorLines);
      if (proceed != true) return;
      if (!mounted) return;
    }
    // v1.14.0 F3-B2.2：JSON 全量恢复用 danger 确认，与 CSV 新增物品区分危险等级
    final confirmed = await _showConfirmDialog(
      '确认导入', confirmMessage, danger: format == 'json',
    );
    if (confirmed != true) return;
    if (!mounted) return;

    setState(() {
      _isProcessing = true;
      _progress = 0;
      _statusMessage = '';
      // v1.15.0 R24⑪：新一轮导入清掉上一轮的跳过行清单
      _importErrors = [];
    });

    try {
      final service = ImportExportService(context.read<ApiClient>());
      ImportResult importResult;

      setState(() => _progress = 0.3);

      switch (format) {
        case 'json':
          importResult = await service.importFromJson(filePath, house.id);
          break;
        case 'csv':
          importResult = await service.importFromCsv(filePath, house.id);
          break;
        default:
          throw Exception('不支持的格式');
      }

      setState(() => _progress = 0.8);

      await _refreshAllProviders();

      setState(() {
        _progress = 1.0;
        // v1.15.0 R24⑪：完整清单存起来，状态卡里给「查看全部 N 条」
        _importErrors = importResult.errors.map((e) => e.toString()).toList();
        _statusMessage = importResult.errors.isEmpty
            ? importResult.message
            : '${importResult.message}\n\n'
                '${importResult.errors.take(5).map((e) => e.toString()).join('\n')}'
                '${importResult.errors.length > 5 ? '\n…共 ${importResult.errors.length} 行被跳过' : ''}';
        _statusIsSuccess = importResult.success;
      });
    } catch (e) {
      debugPrint('导入失败: $e');
      setState(() {
        _statusMessage = '导入失败：数据已回滚，请重试';
        _statusIsSuccess = false;
      });
    } finally {
      setState(() => _isProcessing = false);
    }
  }

  Future<void> _refreshAllProviders() async {
    final houseProvider = context.read<HouseProvider>();
    await houseProvider.init();
    if (!mounted) return;

    final house = houseProvider.currentHouse;
    if (house != null) {
      final houseId = house.id;
      await Future.wait([
        context.read<SpaceProvider>().loadSpaces(houseId),
        context.read<ItemProvider>().loadItems(houseId),
        context.read<CategoryProvider>().loadCategories(),
        context.read<TagProvider>().loadTags(),
        context.read<AttributeProvider>().loadAttributes(),
      ]);
    }
  }

  Future<bool?> _showConfirmDialog(String title, String message,
      {bool danger = false}) {
    // 收敛到统一确认组件（§4.8）：样式/焦点/语义标签全站一致
    return showActionConfirmDialog(
      context: context,
      title: title,
      message: message,
      confirmLabel: '确认',
      danger: danger,
    );
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  /// v1.12.0 改动 2：全家庭只读快照，所有成员可用，不读 PII / 附件。
  Future<void> _shareSnapshotDialog() async {
    // v1.15.0 R24④：导出进行中重复点击直接忽略（防抖）
    if (_isExportingSnapshot) return;
    final house = context.read<HouseProvider>().currentHouse;
    if (house == null) {
      _showMessage('请先选择家庭');
      return;
    }
    final pdf = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导出只读快照'),
        content: const Text('选择快照格式（仅含物品名称/分类/位置/数量/估值/备注，不含附件与账户信息）：'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('纯文本')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('PDF')),
        ],
      ),
    );
    if (pdf == null) return;
    if (!mounted) return;
    setState(() => _isExportingSnapshot = true);
    try {
      final spaces = context.read<SpaceProvider>().spaces
          .where((s) => s.houseId == house.id)
          .toList();
      final ip = context.read<ItemProvider>();
      if (ip.allItems.isEmpty || ip.allItems.first.houseId != house.id) {
        await ip.loadItems(house.id);
      }
      final items = ip.allItems.where((e) => e.houseId == house.id).toList();
      // v1.15.0 R24④：空范围不再生成一份空快照
      if (items.isEmpty) {
        _showMessage('该家庭还没有物品，暂无可导出的快照');
        return;
      }
      await shareSnapshot(
        pdf: pdf,
        scopeLabel: '全家庭「${house.name}」',
        spaces: spaces,
        items: items,
      );
    } catch (e) {
      _showMessage('导出快照失败：${friendlyActionDetail(e.toString())}');
    } finally {
      if (mounted) setState(() => _isExportingSnapshot = false);
    }
  }
}
