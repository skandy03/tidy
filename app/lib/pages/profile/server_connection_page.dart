import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/server_settings_provider.dart';

/// 服务器设置页（原「服务器与备份」瘦身，F 项 / v1.7.14）：
/// - 只管连接：服务器信息展示、测试连接、退出登录
/// - 数据备份与设置备份已归并至「备份与迁移」页（backup_transfer_page）
/// - 物品数据保存在服务器，多端登录自动同步（无需页内说明）
class ServerConnectionPage extends StatefulWidget {
  const ServerConnectionPage({super.key});

  @override
  State<ServerConnectionPage> createState() => _ServerConnectionPageState();
}

class _ServerConnectionPageState extends State<ServerConnectionPage> {
  bool _isTesting = false;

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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('服务器设置'),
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
