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
import '../../services/import_export_service.dart';
import '../../services/backup_reminder_service.dart';
import '../../services/settings_backup_service.dart';
import '../../widgets/danger_confirm_dialog.dart';
import 'backup_guide_page.dart';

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
  bool _isImportingSettings = false;

  @override
  Widget build(BuildContext context) {
    // v6 5.4：服务端数据导出/导入仅屋主可见（成员与查看角色隐藏入口，
    // 服务端 export/import 仍 owner-only 裁决）；本机设置备份对全员开放。
    final isOwner = context.watch<HouseProvider>().isOwner;
    return Scaffold(
      appBar: AppBar(
        title: const Text('备份与恢复'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (isOwner) ...[
            _sectionTitle(context, '服务器数据'),
            _buildBackupHint(context),
            const SizedBox(height: 24),
            _sectionTitle(context, '物品数据'),
            _buildExportSection(context),
            const SizedBox(height: 16),
            _buildImportSection(context),
            const SizedBox(height: 24),
          ],
          _sectionTitle(context, '本机设置'),
          _buildSettingsBackupSection(context),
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

  /// v1.7.20 P7d：区块标题（titleMedium，与扫码设置页/系统设置页同款视觉）。
  Widget _sectionTitle(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, left: 4),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleMedium,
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
              '（一次打包数据库 + 图片，不受 200MB 限制）。',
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
                        'JSON 为全量恢复（含所有家庭）；CSV 在当前家庭下新增物品',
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

  /// 本地设置备份（迁自 BackupSettingsPage）：仅扫码/AI 配置，不含物品数据。
  /// v1.7.20 P7e：标题加分割号与功能图标；副标题明示商品/图书两类扫码配置。
  Widget _buildSettingsBackupSection(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.settings_backup_restore,
                    size: 20, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 8),
                Text('本机设置 · 备份与恢复',
                    style: Theme.of(context).textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '仅导出/恢复本机设置：扫码 API 配置（商品/图书）、AI 提供商与大模型配置。'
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
    final isSuccess = _statusIsSuccess;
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
      debugPrint('导出失败: ' + e.toString());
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
          ? await service.previewCsv(filePath)
          : await service.previewImportFile(filePath);
    } catch (e) {
      if (!mounted) return;
      debugPrint('导入预检失败: ' + e.toString());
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
            '注意：JSON 是全量恢复——按文件内容重建所有家庭/空间/物品，'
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
        default:
          throw Exception('不支持的格式');
      }

      setState(() => _progress = 0.8);

      await _refreshAllProviders();

      setState(() {
        _progress = 1.0;
        _statusMessage = importResult.message;
        _statusIsSuccess = importResult.success;
      });
    } catch (e) {
      debugPrint('导入失败: ' + e.toString());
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
