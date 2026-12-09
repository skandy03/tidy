import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import '../../providers/house_provider.dart';
import '../../providers/category_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/ai_provider.dart';
import '../../providers/server_settings_provider.dart';
import '../../utils/app_info.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import 'attribute_manager_page.dart';
import 'category_manager_page.dart';
import 'tag_manager_page.dart';
import 'reminder_settings_page.dart';
import 'about_app_page.dart';
import 'house_manager_page.dart';
import 'barcode_settings_page.dart';
import 'backup_transfer_page.dart';
import 'image_gc_page.dart';
import 'server_connection_page.dart';
import 'ai_settings_page.dart';

/// 头像操作来源（null = 用户关闭弹层，不视为移除）
enum _AvatarAction { camera, gallery, remove }

class ProfileTab extends StatelessWidget {
  const ProfileTab({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('我的'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildUserCard(context),
          const SizedBox(height: 16),
          _buildHouseManagement(context),
          const SizedBox(height: 16),
          _buildItemManagement(context),
          const SizedBox(height: 16),
          _buildDataManagementSection(context),
          const SizedBox(height: 16),
          _buildAboutSection(context),
        ],
      ),
    );
  }

  Widget _buildUserCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Consumer<SettingsProvider>(
              builder: (context, settings, _) {
                final avatarPath = settings.avatarPath;
                final hasAvatar =
                    avatarPath != null && avatarPath.isNotEmpty && File(avatarPath).existsSync();
                // 点击头像更换 / 移除自定义图片
                return GestureDetector(
                  onTap: () => _changeAvatar(context),
                  child: Stack(
                    children: [
                      CircleAvatar(
                        radius: 32,
                        backgroundColor:
                            Theme.of(context).colorScheme.primaryContainer,
                        backgroundImage:
                            hasAvatar ? FileImage(File(avatarPath)) : null,
                        child: hasAvatar
                            ? null
                            : Icon(
                                Icons.person_outlined,
                                size: 32,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onPrimaryContainer,
                              ),
                      ),
                      // 右下角小相机角标，提示可点击更换
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.primary,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Theme.of(context).colorScheme.surface,
                              width: 2,
                            ),
                          ),
                          child: Icon(
                            Icons.photo_camera_outlined,
                            size: 12,
                            color: Theme.of(context).colorScheme.onPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Consumer<ServerSettingsProvider>(
                    builder: (context, serverProvider, _) {
                      final username = serverProvider.username;
                      return Text(
                        username.isNotEmpty ? username : '简物用户',
                        style: Theme.of(context).textTheme.titleLarge,
                      );
                    },
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '开始整理您的生活物品',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 更换 / 移除头像：底部弹层选择来源，选图后压缩并复制到应用文档目录。
  Future<void> _changeAvatar(BuildContext context) async {
    final settings = context.read<SettingsProvider>();
    final hasAvatar = settings.avatarPath != null;

    final action = await showModalBottomSheet<_AvatarAction>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('拍照'),
              onTap: () => Navigator.pop(sheetContext, _AvatarAction.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_outlined),
              title: const Text('从相册选择'),
              onTap: () => Navigator.pop(sheetContext, _AvatarAction.gallery),
            ),
            if (hasAvatar)
              ListTile(
                leading: Icon(Icons.delete_outline,
                    color: Theme.of(sheetContext).colorScheme.error),
                title: Text('移除头像',
                    style: TextStyle(
                        color: Theme.of(sheetContext).colorScheme.error)),
                onTap: () => Navigator.pop(sheetContext, _AvatarAction.remove),
              ),
          ],
        ),
      ),
    );
    if (action == null) return;

    if (action == _AvatarAction.remove) {
      final oldPath = settings.avatarPath;
      if (oldPath != null && File(oldPath).existsSync()) {
        try {
          await File(oldPath).delete();
        } catch (_) {}
      }
      await settings.setAvatarPath(null);
      return;
    }

    final source =
        action == _AvatarAction.camera ? ImageSource.camera : ImageSource.gallery;
    final picked = await ImagePicker().pickImage(
      source: source,
      maxWidth: 1024,
      maxHeight: 1024,
      imageQuality: 85,
    );
    if (picked == null) return;
    final dir = await getApplicationDocumentsDirectory();
    final saved = await File(picked.path)
        .copy('${dir.path}${Platform.pathSeparator}avatar.jpg');
    await settings.setAvatarPath(saved.path);
  }

  Widget _buildHouseManagement(BuildContext context) {
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              '家庭管理',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          Consumer<HouseProvider>(
            builder: (context, houseProvider, _) {
              return Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.home_outlined),
                    title: const Text('当前家庭'),
                    subtitle: Text(houseProvider.currentHouse?.name ?? '未选择'),
                    trailing: const Icon(Icons.chevron_right_outlined),
                    onTap: () => _showHouseManager(context),
                  ),
                  // 成员管理 / 邀请成员 / 加入家庭为 coming-soon 死胡同入口，
                  // 本次隐藏（不删除当前家庭等其它入口），避免误导用户。
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildItemManagement(BuildContext context) {
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              '物品管理',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          // G1 收窄：tagProvider 未在本区使用，移出监听（标签增删不再重建本卡）
          Consumer2<CategoryProvider, SettingsProvider>(
            builder: (context, categoryProvider, settingsProvider, _) {
              return Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.category_outlined),
                    title: const Text('分类管理'),
                    subtitle: Text('${categoryProvider.categories.length} 个分类'),
                    trailing: const Icon(Icons.chevron_right_outlined),
                    onTap: () => _showCategoryManager(context),
                  ),
                  ListTile(
                    leading: const Icon(Icons.tune_outlined),
                    title: const Text('属性管理'),
                    subtitle: const Text('管理动态扩展属性'),
                    trailing: const Icon(Icons.chevron_right_outlined),
                    onTap: () => _showAttributeManager(context),
                  ),
                  ListTile(
                    leading: const Icon(Icons.label_outlined),
                    title: const Text('标签管理'),
                    subtitle: const Text('管理物品标签'),
                    trailing: const Icon(Icons.chevron_right_outlined),
                    onTap: () => _showTagManager(context),
                  ),
                  ListTile(
                    leading: const Icon(Icons.notifications_outlined),
                    title: const Text('提醒设置'),
                    subtitle: Text('即将过期${settingsProvider.expiringThresholdDays}天'),
                    trailing: const Icon(Icons.chevron_right_outlined),
                    onTap: () => _showSettingsManager(context),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildDataManagementSection(BuildContext context) {
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              '数据管理',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          Column(
            children: [
              Consumer<ServerSettingsProvider>(
                builder: (context, serverProvider, _) {
                  return _buildSettingTile(
                    context,
                    icon: Icons.backup_outlined,
                    title: '服务器设置',
                    subtitle: '自托管服务器连接',
                    configured: serverProvider.isConfigured,
                    statusText: serverProvider.isConfigured ? '已配置' : null,
                    onTap: () => _showServerConnection(context),
                  );
                },
              ),
              Consumer2<SettingsProvider, AiProviderProvider>(
                builder: (context, settingsProvider, aiProvider, _) {
                  return _buildSettingTile(
                    context,
                    icon: Icons.smart_toy_outlined,
                    title: 'AI 设置',
                    subtitle: 'LLM API 配置',
                    configured: aiProvider.isAiConfigured,
                    statusText: aiProvider.isAiConfigured ? '已配置' : '未配置',
                    onTap: () => _showAiSettings(context),
                  );
                },
              ),
              Consumer<SettingsProvider>(
                builder: (context, settingsProvider, _) {
                  return _buildSettingTile(
                    context,
                    icon: Icons.qr_code_outlined,
                    title: '扫码设置',
                    subtitle: '商品 API 配置',
                    configured: settingsProvider.isBarcodeConfigured,
                    statusText: settingsProvider.isBarcodeConfigured
                        ? settingsProvider.barcodeApiProvider
                        : null,
                    onTap: () => _showBarcodeSettings(context),
                  );
                },
              ),
              Consumer<SettingsProvider>(
                builder: (context, settingsProvider, _) {
                  return SwitchListTile(
                    secondary: const Icon(Icons.data_saver_on_outlined),
                    title: const Text('省流量模式'),
                    subtitle: const Text('详情页只加载缩略图，节省流量'),
                    value: settingsProvider.dataSaverMode,
                    onChanged: (value) =>
                        settingsProvider.toggleDataSaverMode(value),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.import_export_outlined),
                title: const Text('备份与迁移'),
                subtitle: const Text('数据备份（JSON/CSV/ZIP）· AI/扫码配置备份'),
                trailing: const Icon(Icons.chevron_right_outlined),
                onTap: () => _showBackupTransfer(context),
              ),
              ListTile(
                leading: const Icon(Icons.cleaning_services_outlined),
                title: const Text('图片清理'),
                subtitle: const Text('预览并手动删除无引用的孤儿图片'),
                trailing: const Icon(Icons.chevron_right_outlined),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ImageGcPage()),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSettingTile(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    bool configured = false,
    String? statusText,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // §5 反例4：未配置态改 L2 底 + warning 提示点，去掉浅灰块
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: configured
                  ? Theme.of(context).colorScheme.primaryContainer
                  : Theme.of(context).colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!configured) ...[
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: AppColors.of(context).warning,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                ],
                Text(
                  statusText ?? (configured ? '已配置' : '未配置'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: configured
                            ? Theme.of(context).colorScheme.onPrimaryContainer
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          const Icon(Icons.chevron_right_outlined),
        ],
      ),
      onTap: onTap,
    );
  }

  Widget _buildAboutSection(BuildContext context) {
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              '关于',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('关于应用'),
            subtitle: Text('版本 ${AppInfo.version}'),
            trailing: const Icon(Icons.chevron_right_outlined),
            onTap: () => _showAboutAppPage(context),
          ),
        ],
      ),
    );
  }

  void _showCategoryManager(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const CategoryManagerPage(),
      ),
    );
  }

  void _showAttributeManager(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const AttributeManagerPage(),
      ),
    );
  }

  void _showTagManager(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const TagManagerPage(),
      ),
    );
  }

  void _showSettingsManager(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const ReminderSettingsPage(),
      ),
    );
  }


  void _showAboutAppPage(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const AboutAppPage(),
      ),
    );
  }

  void _showHouseManager(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const HouseManagerPage(),
      ),
    );
  }

  void _showBarcodeSettings(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const BarcodeSettingsPage(),
      ),
    );
  }

  void _showBackupTransfer(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const BackupTransferPage(),
      ),
    );
  }

  void _showServerConnection(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const ServerConnectionPage(),
      ),
    );
  }

  void _showAiSettings(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const AiSettingsPage(),
      ),
    );
  }
}