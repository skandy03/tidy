import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../providers/server_settings_provider.dart';
import '../../providers/settings_provider.dart';
import '../../widgets/danger_confirm_dialog.dart';
import 'image_gc_page.dart';
import 'server_settings_page.dart';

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
    // v1.8.2 D：收敛共享确认（退出可重登录，danger=false 但样式统一）
    final confirmed = await showActionConfirmDialog(
      context: context,
      title: '退出登录',
      message: '将清除本机的登录凭证，业务数据仍保留在服务器上。确定退出？',
      confirmLabel: '退出',
    );
    if (confirmed != true) return;
    final server = context.read<ServerSettingsProvider>();
    await server.logout();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已退出登录')),
    );
  }

  /// v1.7.18 P7：退出登录后的重新登录明路。
  /// push 登录表单页，登录成功（onConfigured）后 pop 回本页；
  /// provider 为全局同实例，login() 内部已 notifyListeners，本页自动刷新。
  Future<void> _relogin() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ServerSettingsPage(
          onConfigured: () {
            if (Navigator.of(context).canPop()) Navigator.pop(context);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        // v1.7.19 P3：服务器设置 → 系统设置（收编省流量/图片清理）。
        title: const Text('系统设置'),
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
                      // v1.9.2 F7：卡顶连接状态行——绿点已连接 / 灰点未连接
                      _connectionStatus(server.isConfigured),
                      const SizedBox(height: 10),
                      _infoRow(Icons.dns_outlined, '服务器地址', server.serverUrl,
                          copyable: true),
                      const SizedBox(height: 10),
                      _infoRow(Icons.person_outline, '当前用户',
                          server.username.isEmpty ? '' : server.username),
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
                          // v1.7.18 P7：退出登录后（未配置态）出现「重新登录」明路，
                          // 隐藏「退出登录」；已登录态维持原状。
                          if (server.isConfigured)
                            // v1.9.2 F7：退出登录改 error 色描边，与「测试连接」视觉区分示警危险
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor:
                                    Theme.of(context).colorScheme.error,
                                side: BorderSide(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .error
                                      .withValues(alpha: 0.5),
                                ),
                              ),
                              onPressed: _logout,
                              icon: const Icon(Icons.logout_outlined, size: 18),
                              label: const Text('退出登录'),
                            )
                          else
                            FilledButton.icon(
                              onPressed: _relogin,
                              icon: const Icon(Icons.login_outlined, size: 18),
                              label: const Text('重新登录'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              // v1.7.19 P3：「通用」区块——省流量/图片清理自「我的」页收编于此。
              _sectionTitle('通用'),
              Card(
                child: Column(
                  children: [
                    Consumer<SettingsProvider>(
                      builder: (context, settingsProvider, _) {
                        return SwitchListTile(
                          secondary: _tintedIcon(
                              Icons.data_saver_on_outlined,
                              Theme.of(context).colorScheme.primary),
                          title: const Text('省流量模式'),
                          subtitle: const Text('详情页只加载缩略图，节省流量'),
                          value: settingsProvider.dataSaverMode,
                          onChanged: (value) =>
                              settingsProvider.toggleDataSaverMode(value),
                        );
                      },
                    ),
                    const Divider(height: 1),
                    // v1.9.1 D：EXIF 保留开关（默认关闭，开启前隐私确认）
                    Consumer<SettingsProvider>(
                      builder: (context, settingsProvider, _) {
                        return SwitchListTile(
                          secondary: _tintedIcon(
                              Icons.photo_camera_back_outlined,
                              Theme.of(context).colorScheme.primary),
                          // v1.9.2 F7：标题收敛单行、副标题精简
                          title: const Text('保留拍摄信息（EXIF）'),
                          subtitle: const Text('开启后上传原图保留 EXIF（默认关）'),
                          value: settingsProvider.preserveExif,
                          onChanged: (value) async {
                            if (!value) {
                              await settingsProvider.togglePreserveExif(false);
                              return;
                            }
                            final ok = await showActionConfirmDialog(
                              context: context,
                              title: '保留照片拍摄信息？',
                              message: '开启后上传的图片原图会保留 GPS 位置与设备信息，对能看到原图的家庭成员可见。详情图与缩略图仍会剥离。确定开启？',
                              confirmLabel: '开启',
                              danger: true,
                              dangerNote: '原图将携带 GPS 与设备信息',
                            );
                            if (ok == true) {
                              await settingsProvider.togglePreserveExif(true);
                            }
                          },
                        );
                      },
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: _tintedIcon(
                          Icons.cleaning_services_outlined,
                          Theme.of(context).colorScheme.primary),
                      title: const Text('图片清理'),
                      // v1.9.2 F7：语义明确——清的是服务器孤儿图，不含 App 本地缓存
                      subtitle: const Text('预览并清理服务器上无引用的孤儿图片'),
                      trailing: const Icon(Icons.chevron_right_outlined),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const ImageGcPage()),
                      ),
                    ),
                  ],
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

  /// v1.9.2 F7：卡顶连接状态行（绿点已连接 / 灰点未连接）。
  Widget _connectionStatus(bool connected) {
    final color = connected ? const Color(0xFF4CAF50) : Colors.grey;
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          connected ? '已连接' : '未连接',
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(fontWeight: FontWeight.w600, color: color),
        ),
      ],
    );
  }

  /// v1.9.2 F7：通用 tile 图标淡色圆底（与属性/标签管理页同规格）。
  Widget _tintedIcon(IconData icon, Color color) {
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: 20, color: color),
    );
  }

  /// 信息行。v1.9.2 F7：改两行式——标签灰小字在上、值在下；
  /// copyable：值改等宽字体小一号 + 点击复制完整内容 + 超长省略截断
  /// （IPv6 长地址不再与标签挤一行折三行；完整地址点击复制可得）。
  Widget _infoRow(IconData icon, String label, String value,
      {bool copyable = false}) {
    final shown = value.isEmpty ? '未配置' : value;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 18, color: Theme.of(context).colorScheme.outline),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: Theme.of(context).colorScheme.outline),
              ),
              const SizedBox(height: 2),
              if (copyable && value.isNotEmpty)
                InkWell(
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: value));
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已复制完整地址')),
                    );
                  },
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          shown,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                fontFamily: 'monospace',
                              ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(Icons.copy_outlined,
                          size: 14, color: Theme.of(context).colorScheme.outline),
                    ],
                  ),
                )
              else
                Text(
                  shown,
                  style: Theme.of(context).textTheme.bodyMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ),
        ),
      ],
    );
  }
}
