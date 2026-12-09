import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:intl/intl.dart';

import '../../providers/server_settings_provider.dart';
import '../../services/settings_backup_service.dart';
import '../../services/backup_reminder_service.dart';
import 'backup_guide_page.dart';

/// 服务器与备份页：
/// - 显示服务器连接信息，可测试连接 / 退出登录
/// - 业务数据（家庭/空间/物品/图片）由自托管服务器统一管理，
///   可通过"数据导出/导入"页面从服务器导出备份
/// - 本地设置（扫码、AI 配置）支持导出 JSON 文件备份与恢复
class BackupSettingsPage extends StatefulWidget {
  const BackupSettingsPage({super.key});

  @override
  State<BackupSettingsPage> createState() => _BackupSettingsPageState();
}

class _BackupSettingsPageState extends State<BackupSettingsPage> {
  bool _isTesting = false;
  bool _isExportingSettings = false;
  bool _isImportingSettings = false;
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

  Future<void> _testConnection() async {
    setState(() => _isTesting = true);
    try {
      final server = context.read<ServerSettingsProvider>();
      final ok = await server.testConnection();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ok ? '连接成功' : '连接失败，请检查服务器地址与网络')),
      );
    } finally {
      if (mounted) setState(() => _isTesting = false);
    }
  }

  Future<void> _logout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退出登录'),
        content: const Text('将清除本机的登录凭证，业务数据仍保留在服务器上。确定退出？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final server = context.read<ServerSettingsProvider>();
    await server.logout();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已退出登录')),
    );
  }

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
          text: '简物本地设置备份（扫码/AI 配置）',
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('服务器与备份'),
      ),
      body: Consumer<ServerSettingsProvider>(
        builder: (context, server, _) {
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _sectionTitle('服务器'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _infoRow(Icons.dns_outlined, '服务器地址', server.serverUrl),
                      const SizedBox(height: 8),
                      _infoRow(Icons.person_outline, '当前用户', server.username),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          OutlinedButton.icon(
                            onPressed: _isTesting ? null : _testConnection,
                            icon: _isTesting
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.wifi_tethering, size: 18),
                            label: const Text('测试连接'),
                          ),
                          const SizedBox(width: 12),
                          OutlinedButton.icon(
                            onPressed: _logout,
                            icon: const Icon(Icons.logout_outlined, size: 18),
                            label: const Text('退出登录'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
              _sectionTitle('数据备份'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.info_outline,
                              size: 18, color: Theme.of(context).colorScheme.primary),
                          const SizedBox(width: 8),
                          Text('业务数据由服务器统一管理',
                              style: Theme.of(context).textTheme.titleSmall),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '家庭、空间、物品与图片全部保存在你的自托管服务器上，'
                        '无需本地备份。多端登录同一账号即可看到相同数据。\n\n'
                        '如需离线备份，可在"我的 → 数据导出/导入"页面导出 JSON'
                        '（推荐，不含图片）；含图片的 ZIP 属于高级选项，'
                        '图片多时可能超时或超过 200MB 导入上限。CSV 仅含物品表格。\n\n'
                        '照片较多时推荐直接备份服务器数据目录，详见下方指引。',
                        style: Theme.of(context).textTheme.bodySmall,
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
              ),
              const SizedBox(height: 24),
              _sectionTitle('备份提醒'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '上次完整备份：${_lastBackupAt == null ? '从未' : DateFormat('yyyy-MM-dd HH:mm').format(_lastBackupAt!)}',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '仅 JSON 或未超限的 ZIP 完整导出计入；CSV 不算完整备份。',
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
                              await BackupReminderService()
                                  .setIntervalDays(value);
                              await _loadBackupInfo();
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
              _sectionTitle('本地设置备份'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '仅备份本机设置：扫码 API 配置、AI 提供商与模型配置。'
                        '不含物品数据。',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          FilledButton.icon(
                            onPressed: _isExportingSettings ? null : _exportSettings,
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
                            onPressed: _isImportingSettings ? null : _importSettings,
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
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _sectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, left: 4),
      child: Text(title, style: Theme.of(context).textTheme.titleMedium),
    );
  }

  Widget _infoRow(IconData icon, String label, String value) {
    return Row(
      children: [
        Icon(icon, size: 18, color: Theme.of(context).colorScheme.outline),
        const SizedBox(width: 8),
        Text('$label：', style: Theme.of(context).textTheme.bodyMedium),
        Expanded(
          child: Text(
            value.isEmpty ? '未配置' : value,
            style: Theme.of(context).textTheme.bodyMedium,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
