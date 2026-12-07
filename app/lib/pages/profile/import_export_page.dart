import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../api/api_client.dart';
import '../../providers/house_provider.dart';
import '../../providers/item_provider.dart';
import '../../providers/space_provider.dart';
import '../../providers/category_provider.dart';
import '../../providers/tag_provider.dart';
import '../../providers/attribute_provider.dart';
import '../../services/import_export_service.dart';
import '../../services/backup_reminder_service.dart';

class ImportExportPage extends StatefulWidget {
  const ImportExportPage({super.key});

  @override
  State<ImportExportPage> createState() => _ImportExportPageState();
}

class _ImportExportPageState extends State<ImportExportPage> {
  bool _isProcessing = false;
  String _statusMessage = '';
  double _progress = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('导入导出'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildExportSection(context),
          const SizedBox(height: 24),
          _buildImportSection(context),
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

  Widget _buildExportSection(BuildContext context) {
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(Icons.upload_file,
                    color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('导出数据',
                          style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(
                        '将当前家庭的数据导出为文件',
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
            leading: const Icon(Icons.code),
            title: const Text('导出为 JSON'),
            subtitle: const Text('完整物品数据'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _isProcessing ? null : () => _handleExport('json'),
          ),
          ListTile(
            leading: const Icon(Icons.table_chart),
            title: const Text('导出为 CSV'),
            subtitle: const Text('物品列表，可用 Excel 打开查看'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _isProcessing ? null : () => _handleExport('csv'),
          ),
          ListTile(
            leading: const Icon(Icons.folder_zip),
            title: const Text('导出为 ZIP'),
            subtitle: const Text('完整数据和图片，适合备份迁移'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _isProcessing ? null : () => _handleExport('zip'),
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
                Icon(Icons.download,
                    color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('导入数据',
                          style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(
                        '从文件恢复数据到当前家庭',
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
            leading: const Icon(Icons.code),
            title: const Text('导入 JSON'),
            subtitle: const Text('从 JSON 文件恢复完整数据'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _isProcessing ? null : () => _handleImport('json'),
          ),
          ListTile(
            leading: const Icon(Icons.table_chart),
            title: const Text('导入 CSV'),
            subtitle: const Text('从 CSV 文件导入添加物品'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _isProcessing ? null : () => _handleImport('csv'),
          ),
          ListTile(
            leading: const Icon(Icons.folder_zip),
            title: const Text('导入 ZIP'),
            subtitle: const Text('从 ZIP 文件恢复数据及图片'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _isProcessing ? null : () => _handleImport('zip'),
          ),

        ],
      ),
    );
  }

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
              color: isSuccess ? Colors.green : Colors.red,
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
    final houseProvider = context.read<HouseProvider>();
    final house = houseProvider.currentHouse;
    if (house == null) {
      _showMessage('请先选择一个家庭');
      return;
    }

    final confirmed = await _showConfirmDialog(
      '确认导出',
      '将「${house.name}」的数据导出为 ${format.toUpperCase()} 格式？',
    );
    if (confirmed != true) return;

    setState(() {
      _isProcessing = true;
      _progress = 0;
      _statusMessage = '';
    });

    try {
      final service = ImportExportService(context.read<ApiClient>());
      String filePath;

      setState(() => _progress = 0.3);

      switch (format) {
        case 'json':
          filePath = await service.exportToJson(house.id);
          break;
        case 'csv':
          filePath = await service.exportToCsv(house.id);
          break;
        case 'zip':
          filePath = await service.exportToZip(house.id);
          break;
        default:
          throw Exception('不支持的格式');
      }

      setState(() => _progress = 1.0);

      final file = File(filePath);
      if (await file.exists()) {
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(filePath)],
            subject: '简物数据导出',
          ),
        );
      }

      // CSV 只含物品列表，不算完整备份；JSON/ZIP 成功后重置提醒计时。
      if (format != 'csv') {
        await BackupReminderService().markBackedUp();
      }
      setState(() {
        _statusMessage = '成功导出 ${format.toUpperCase()} 文件';
      });
    } catch (e) {
      setState(() {
        _statusMessage = '导出失败：$e';
      });
    } finally {
      setState(() => _isProcessing = false);
    }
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
      setState(() {
        _isProcessing = false;
        _statusMessage = '预检失败：$e';
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _isProcessing = false;
      _statusMessage = '';
    });

    final confirmMessage = '将 ${format.toUpperCase()} 文件导入到「${house.name}」？\n\n'
        '新增 ${preview.createdItems} 件 · 复用 ${preview.reusedItems} 件 · '
        '跳过 ${preview.skippedItems} 件 · 图片 ${preview.images} 张\n\n'
        '${format == 'csv' ? 'CSV 按行新增，不做去重。' : '预检不修改数据，以实际导入结果为准。'}';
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
      setState(() {
        _statusMessage = '导入失败：$e';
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
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }
}
