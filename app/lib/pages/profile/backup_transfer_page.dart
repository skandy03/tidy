import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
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
import '../../services/import_export_service.dart';
import '../../services/backup_reminder_service.dart';
import '../../services/settings_backup_service.dart';
import '../../widgets/danger_confirm_dialog.dart';
import 'backup_guide_page.dart';

/// 备份与迁移（原「导入导出」页升级，F 项 / v1.7.14）：
/// - 物品数据：JSON/CSV 导出导入、含图片 ZIP 高级选项
/// - 备份提醒：上次完整备份时间 + 提醒间隔（自「服务器与备份」页迁入）
/// - 本机设置备份与恢复：扫码/AI 配置导出导入 JSON（自「服务器与备份」页迁入）
/// 按用户心智「带走一切的操作在一页看全」归并。
class BackupTransferPage extends StatefulWidget {
  const BackupTransferPage({super.key});

  @override
  State<BackupTransferPage> createState() => _BackupTransferPageState();
}

class _BackupTransferPageState extends State<BackupTransferPage> {
  bool _isProcessing = false;
  String _statusMessage = '';
  double _progress = 0;

  // 本地设置备份（迁自 BackupSettingsPage）
  bool _isExportingSettings = false;
  bool _isImportingSettings = false;

  // 备份提醒（迁自 BackupSettingsPage）
  int _reminderDays = 30;
  DateTime? _lastBackupAt;

  @override
  void initState() {
    super.initState();
    _loadBackupInfo();
  }

  Future<void> _loadBackupInfo() async {
    final service = BackupReminderService();
    final days = await service.getIntervalDays();
    final last = await service.lastBackupAt();
    if (!mounted) return;
    setState(() {
      _reminderDays = days;
      _lastBackupAt = last;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('备份与迁移'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildBackupHint(context),
          const SizedBox(height: 16),
          _buildExportSection(context),
          const SizedBox(height: 24),
          _buildImportSection(context),
          const SizedBox(height: 16),
          _buildAdvancedZipSection(context),
          const SizedBox(height: 24),
          _buildSettingsBackupSection(context),
          const SizedBox(height: 24),
          _buildBackupReminderSection(context),
          if (_isProcessing) ...[
            const SizedBox(height: 24),
            _buildProgressIndicator(),
          ],
          if (_statusMessage.isNotEmpty) ...[
            const SizedBox(height: 16),
            _buildStatusMessage(),
          ],
        ],
      ),
    );
  }

  Widget _buildBackupHint(BuildContext context) {
    return Card(
      color: Theme.of(context).colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.info_outline,
                    color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  '大量图片怎么备份？',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '照片都存放在服务器上。照片较多时，推荐直接备份服务器数据目录'
              '（一次打包数据库 + 图片，不受 200MB 限制），而不是用下方的 ZIP 导出。',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => const BackupGuidePage()),
              ),
              icon: const Icon(Icons.menu_book_outlined),
              label: const Text('查看服务器备份指引'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildExportSection(BuildContext context) {
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(Icons.upload_file_outlined,
                    color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('导出物品数据',
                          style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(
                        '推荐用 JSON 做日常备份；图片由服务器自身负责',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.code_outlined),
            title: const Text('导出为 JSON（推荐）'),
            subtitle: const Text('完整数据，不含图片，适合日常备份'),
            trailing: const Icon(Icons.chevron_right_outlined),
            onTap: _isProcessing ? null : () => _handleExport('json'),
          ),
          ListTile(
            leading: const Icon(Icons.table_chart_outlined),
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
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(Icons.download_outlined,
                    color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('导入物品数据',
                          style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(
                        'JSON/ZIP 为全量恢复（含所有家庭）；CSV 在当前家庭下新增物品',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.code_outlined),
            title: const Text('导入 JSON'),
            subtitle: const Text('全量恢复：按文件内容重建所有家庭/空间/物品，已存在的按 id 复用'),
            trailing: const Icon(Icons.chevron_right_outlined),
            onTap: _isProcessing ? null : () => _handleImport('json'),
          ),
          ListTile(
            leading: const Icon(Icons.table_chart_outlined),
            title: const Text('导入 CSV'),
            subtitle: const Text('在当前家庭下新增物品（单事务，失败自动回滚不留半截数据）'),
            trailing: const Icon(Icons.chevron_right_outlined),
            onTap: _isProcessing ? null : () => _handleImport('csv'),
          ),
        ],
      ),
    );
  }

  Widget _buildAdvancedZipSection(BuildContext context) {
    return Card(
      child: ExpansionTile(
        leading: const Icon(Icons.folder_zip_outlined),
        title: const Text('高级：含图片 ZIP 备份 / 恢复'),
        subtitle: const Text('少量图片、换设备迁移用；图片多请用服务器备份'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '适合少量图片的完整迁移：换手机、换服务器时整体搬迁。'
                  '照片较多时请改用服务器备份——本方式受 200MB 上限和 20 秒超时限制，'
                  '图片多容易失败。',
                ),
                const SizedBox(height: 4),
                TextButton.icon(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const BackupGuidePage()),
                  ),
                  icon: const Icon(Icons.menu_book_outlined, size: 18),
                  label: const Text('查看服务器备份指引'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.upload_file_outlined),
            title: const Text('导出 ZIP（含图片）'),
            subtitle: const Text('打包数据库 + 原图，导出前会提示风险'),
            onTap: _isProcessing ? null : () => _handleExport('zip'),
          ),
          ListTile(
            leading: const Icon(Icons.download_outlined),
            title: const Text('导入 ZIP（含图片）'),
            subtitle: const Text('从 ZIP 恢复数据及图片'),
            onTap: _isProcessing ? null : () => _handleImport('zip'),
          ),
        ],
      ),
    );
  }

  /// 备份提醒（迁自 BackupSettingsPage）：上次完整备份时间 + 间隔设置。
  Widget _buildBackupReminderSection(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('备份提醒', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            Text(
              '上次完整备份：${_lastBackupAt == null ? '从未' : DateFormat('yyyy-MM-dd HH:mm').format(_lastBackupAt!)}',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 6),
            Text(
              '提醒针对全量数据：所有家庭/空间/物品的 JSON 导出，或含图片的'
              ' ZIP 导出，都计入完整备份；CSV 只导物品、不算。'
              '本机设置（扫码/AI 配置）体量小、可随时重配，不纳入此提醒。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Text('提醒间隔',
                    style: Theme.of(context).textTheme.bodyMedium),
                const SizedBox(width: 16),
                DropdownButton<int>(
                  value: _reminderDays,
                  items: const [
                    DropdownMenuItem(value: 0, child: Text('关闭')),
                    DropdownMenuItem(value: 7, child: Text('7 天')),
                    DropdownMenuItem(value: 30, child: Text('30 天')),
                    DropdownMenuItem(value: 90, child: Text('90 天')),
                  ],
                  onChanged: (value) async {
                    if (value == null) return;
                    await BackupReminderService().setIntervalDays(value);
                    await _loadBackupInfo();
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 本地设置备份（迁自 BackupSettingsPage）：仅扫码/AI 配置，不含物品数据。
  Widget _buildSettingsBackupSection(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('本机设置备份与恢复',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              '仅导出/恢复本机设置：扫码 API 配置、AI 提供商与模型配置。'
              '不含物品数据（物品数据请用上方「导出」或服务器备份）。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                FilledButton.icon(
                  onPressed:
                      _isExportingSettings ? null : _exportSettings,
                  icon: _isExportingSettings
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.upload_file_outlined, size: 18),
                  label: const Text('导出设置'),
                ),
                const SizedBox(width: 12),
                OutlinedButton.icon(
                  onPressed:
                      _isImportingSettings ? null : _importSettings,
                  icon: _isImportingSettings
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download_outlined, size: 18),
                  label: const Text('恢复设置'),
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
    setState(() => _isExportingSettings = true);
    try {
      final service = SettingsBackupService();
      final jsonStr = await service.exportSettings();

      final tempDir = await Directory.systemTemp.createTemp('tidy');
      final file = File(
          '${tempDir.path}/tidy_settings_${DateTime.now().millisecondsSinceEpoch}.json');
      await file.writeAsString(jsonStr);

      if (!mounted) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          subject: '简物设置备份',
          text: '简物本机设置备份（扫码/AI 配置）',
        ),
      );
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
      final (success, message) = await service.importSettings(content);

      if (!mounted) return;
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
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            LinearProgressIndicator(value: _progress > 0 ? _progress : null),
            const SizedBox(height: 12),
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
    final isSuccess = _statusMessage.startsWith('成功');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(
              isSuccess ? Icons.check_circle : Icons.error,
              color: isSuccess ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.error,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _statusMessage,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          ],
        ),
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

    // 含图片的大包先做风险告知；用户可以直接改用 JSON。
    // v1.7.18 P8：CSV 支持勾选多个家庭一起导出（JSON/ZIP 本就是服务端全量）。
    List<House>? pickedHouses;
    String targetFormat = format;
    if (format == 'zip') {
      final choice = await _showZipRiskDialog();
      if (choice == null) return;
      if (choice == 'json') targetFormat = 'json';
    } else if (format == 'csv') {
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

      switch (targetFormat) {
        case 'json':
          filePath = await service.exportToJson(house.id);
          break;
        case 'csv':
          filePath = await service.exportToCsv(pickedHouses!);
          break;
        case 'zip':
          filePath = await service.exportToZip(house.id);
          break;
        default:
          throw Exception('不支持的格式');
      }

      setState(() => _progress = 1.0);

      final file = File(filePath);
      final exists = await file.exists();
      final oversized = targetFormat == 'zip' &&
          exists &&
          await file.length() > 200 * 1024 * 1024;
      if (exists) {
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(filePath)],
            subject: '简物数据导出',
          ),
        );
      }

      // CSV 只含物品列表；超 200MB 的 ZIP 导不回去，两者都不算有效备份。
      if (targetFormat != 'csv' && !oversized) {
        await BackupReminderService().markBackedUp();
      }
      setState(() {
        _statusMessage = oversized
            ? '成功导出 ZIP，但文件超过 200MB，可能无法导入恢复。'
                '建议改用 JSON 备份数据，图片由服务器自身备份。'
            : '成功导出 ${targetFormat.toUpperCase()} 文件';
      });
    } catch (e) {
      debugPrint('导出失败: ' + e.toString());
      setState(() {
        _statusMessage = '导出失败，请重试；若持续失败请检查存储权限';
      });
    } finally {
      setState(() => _isProcessing = false);
    }
  }

  /// 含图 ZIP 的风险告知。返回 null=取消，'json'=改用 JSON，'zip'=仍要导出。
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
            child: ListView(
              shrinkWrap: true,
              children: houses
                  .map(
                    (h) => CheckboxListTile(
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
                    ),
                  )
                  .toList(),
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

  Future<String?> _showZipRiskDialog() {
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('含图片导出提醒'),
        content: SingleChildScrollView(
          child: Text(
            '将服务器全部数据（包含所有家庭）导出为含图 ZIP：\n\n'
            'ZIP 会把原图、中图、缩略图全部打包，体积约为照片原件的 1.3～1.5 倍。\n\n'
            '• 超过 200MB 的文件无法导入恢复\n'
            '• 下载需在 20 秒内完成，图片多时容易超时失败\n'
            '• 图片已存在服务器磁盘上，日常备份用 JSON 即可\n\n'
            '建议改用 JSON（不含图片）。仍要导出含图 ZIP 吗？',
          ),
        ),
        actions: [
          // v1.7.16 C3：风险弹窗主次对调——安全项（改用 JSON）做主按钮，
          // 风险动作降为文字按钮；取消设默认焦点，回车/确认键先落安全侧。
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'zip'),
            child: const Text('仍要导出 ZIP'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, 'json'),
            child: const Text('改用 JSON'),
          ),
        ],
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
      case 'zip':
        allowedExtensions = ['zip'];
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
    });
    ImportPreview preview;
    try {
      final service = ImportExportService(context.read<ApiClient>());
      preview = format == 'csv'
          ? await service.previewCsv(filePath)
          : await service.previewImportFile(filePath);
    } catch (e) {
      if (!mounted) return;
      debugPrint('导入预检失败: ' + e.toString());
      setState(() {
        _isProcessing = false;
        _statusMessage = '预检失败：文件可能不完整或已损坏';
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
    final confirmMessage = format == 'csv'
        ? '将 CSV 文件导入到「${house.name}」？\n\n'
            '新增 ${preview.createdItems} 件 · 复用 ${preview.reusedItems} 件 · '
            '跳过 ${preview.skippedItems} 件\n'
            '$csvFamilyWarning'
            'CSV 按行新增，不做去重；位置/分类/属性不存在时自动创建。'
            '整个导入为单事务，失败自动回滚，不会留下半截数据。'
        : '导入 ${format.toUpperCase()} 文件？\n\n'
            '新增 ${preview.createdItems} 件 · 复用 ${preview.reusedItems} 件 · '
            '跳过 ${preview.skippedItems} 件 · 图片 ${preview.images} 张\n\n'
            '注意：JSON/ZIP 是全量恢复——按文件内容重建所有家庭/空间/物品，'
            '与当前所选家庭无关；已存在的记录按 id 复用，不会重复创建。'
            '预检不修改数据，以实际导入结果为准。';
    final confirmed = await _showConfirmDialog('确认导入', confirmMessage);
    if (confirmed != true) return;

    setState(() {
      _isProcessing = true;
      _progress = 0;
      _statusMessage = '';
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
        case 'zip':
          importResult = await service.importFromZip(filePath, house.id);
          break;
        default:
          throw Exception('不支持的格式');
      }

      setState(() => _progress = 0.8);

      await _refreshAllProviders();

      setState(() {
        _progress = 1.0;
        _statusMessage = importResult.message;
      });
    } catch (e) {
      debugPrint('导入失败: ' + e.toString());
      setState(() {
        _statusMessage = '导入失败：数据已回滚，请重试';
      });
    } finally {
      setState(() => _isProcessing = false);
    }
  }

  Future<void> _refreshAllProviders() async {
    final houseProvider = context.read<HouseProvider>();
    await houseProvider.init();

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

  Future<bool?> _showConfirmDialog(String title, String message) {
    // 收敛到统一确认组件（§4.8）：样式/焦点/语义标签全站一致
    return showActionConfirmDialog(
      context: context,
      title: title,
      message: message,
      confirmLabel: '确认',
    );
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }
}
