import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import '../../api/api_client.dart';
import '../../api/images_api.dart';
import '../../providers/house_provider.dart';
import '../../providers/category_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/ai_provider.dart';
import '../../providers/server_settings_provider.dart';
import '../../models/models.dart';
import '../../utils/app_info.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../widgets/danger_confirm_dialog.dart';
import 'attribute_manager_page.dart';
import 'category_manager_page.dart';
import 'tag_manager_page.dart';
import 'reminder_settings_page.dart';
import 'about_app_page.dart';
import 'family_activity_page.dart';
import 'house_manager_page.dart';
import 'house_members_page.dart';
import 'barcode_settings_page.dart';
import 'backup_transfer_page.dart';
import 'server_connection_page.dart';
import 'ai_settings_page.dart';

/// 头像操作来源（null = 用户关闭弹层，不视为移除）
enum _AvatarAction { camera, gallery, remove }

class ProfileTab extends StatefulWidget {
  const ProfileTab({super.key});

  @override
  State<ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends State<ProfileTab> {
  bool _avatarSyncChecked = false;

  @override
  void initState() {
    super.initState();
    // v1.9.1 C：首帧后检查一次「本地有头像 + 服务端为空」→ 提示一次性同步
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkAvatarSync());
  }

  /// v1.9.1 C：升级后本地有头像但服务端 avatar_file 为空 → 弹一次确认（不静默上传）。
  /// 取消/成功/无差异都置 avatar_sync_prompted=true；读取失败不置位（下次再试）。
  Future<void> _checkAvatarSync() async {
    if (_avatarSyncChecked || !mounted) return;
    _avatarSyncChecked = true;
    final settings = context.read<SettingsProvider>();
    final api = ApiClient.instance;
    final avatarPath = settings.avatarPath;
    if (settings.avatarSyncPrompted ||
        avatarPath == null ||
        avatarPath.isEmpty ||
        !api.hasToken) {
      return;
    }
    // 读服务端头像状态
    Map<String, dynamic>? me;
    try {
      final data = await api.get('/api/auth/me');
      if (data is Map) me = Map<String, dynamic>.from(data);
    } catch (_) {
      _avatarSyncChecked = false; // 读取失败下次再试，不置标志位
      return;
    }
    if (me == null || (me['avatar_file']?.toString().isNotEmpty ?? false)) {
      await settings.setAvatarSyncPrompted(true); // 服务端已有头像，无需提示
      return;
    }
    if (!mounted) return;
    final upload = await showActionConfirmDialog(
      context: context,
      title: '同步头像到服务端',
      message: '检测到本地头像尚未同步到服务端，其他设备看不到你的头像。现在上传？',
      confirmLabel: '上传头像',
      danger: false,
    );
    // 取消/确认都置标志位（只提示一次）
    await settings.setAvatarSyncPrompted(true);
    if (upload == true) {
      try {
        final original = await ImagesApi(api).uploadImage(File(avatarPath));
        await api.put('/api/auth/me/avatar', {'original': original});
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('头像同步失败，可稍后手动更换头像重试')),
          );
        }
      }
    }
  }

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
                      // v6 5.5：显示身份——昵称（无则回退用户名）
                      final nickname = serverProvider.nickname;
                      return Text(
                        nickname.isNotEmpty ? nickname : '简物用户',
                        style: Theme.of(context).textTheme.titleLarge,
                      );
                    },
                  ),
                  const SizedBox(height: 4),
                  // v6 5.5：所属家庭 · 角色（未登录/未加入家庭时保留原副标题）
                  Consumer<HouseProvider>(
                    builder: (context, houseProvider, _) {
                      final house = houseProvider.currentHouse;
                      String sub = '开始整理您的生活物品';
                      if (house != null) {
                        sub = house.myRole != null
                            ? '${house.name} · ${house.roleLabel}'
                            : house.name;
                      }
                      return Text(sub, style: Theme.of(context).textTheme.bodySmall);
                    },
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
      // v7：已登录时清空服务端头像（失败不阻断本地移除）
      final api = ApiClient.instance;
      if (api.hasToken) {
        try {
          await api.delete('/api/auth/me/avatar');
        } catch (_) {}
      }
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
    // v7：已登录时上传三档图片并绑定服务端头像（离线/失败降级为仅本地，不阻断）
    final api = ApiClient.instance;
    if (api.hasToken) {
      try {
        final original = await ImagesApi(api).uploadImage(File(saved.path));
        await api.put('/api/auth/me/avatar', {'original': original});
      } catch (_) {}
    }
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
              final house = houseProvider.currentHouse;
              return Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.home_outlined),
                    title: const Text('当前家庭'),
                    subtitle: Text(house?.name ?? '未选择'),
                    trailing: const Icon(Icons.chevron_right_outlined),
                    onTap: () => _showHouseManager(context),
                  ),
                  // v1.8.1 F2：「成员与家庭动态」拆成两张入口卡（真机反馈过挤），
                  // 各自直达成员页对应 Tab。
                  if (house != null) ...[
                    ListTile(
                      leading: const Icon(Icons.group_outlined),
                      title: const Text('成员管理'),
                      subtitle: Text(
                        house.memberCount > 0
                            ? '${house.memberCount} 位成员 · ${house.roleLabel}'
                            : '成员与角色',
                      ),
                      trailing: const Icon(Icons.chevron_right_outlined),
                      onTap: () => _showHouseMembers(context, house, 0),
                    ),
                    ListTile(
                      leading: const Icon(Icons.history_outlined),
                      title: const Text('家庭动态'),
                      subtitle: const Text('谁动了什么 · 支持一键撤销'),
                      trailing: const Icon(Icons.chevron_right_outlined),
                      // v1.8.3 C：独立动态页（不再混成员/邀请 tab）
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => FamilyActivityPage(
                            houseId: house.id,
                            houseName: house.name,
                          ),
                        ),
                      ),
                    ),
                  ],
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
          // H4：提醒设置 tile 迁入「通用设置」卡（扫码设置之后），
          // SettingsProvider 在本卡不再被使用 → 降级为单 Consumer
          Consumer<CategoryProvider>(
            builder: (context, categoryProvider, _) {
              // v6 5.4：查看角色隐藏分类/属性/标签管理入口（服务端仍裁决）
              if (!context.read<HouseProvider>().canEdit) {
                return const SizedBox.shrink();
              }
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
              // v1.7.19 P4：用户拍板「通用设置」——与系统设置 tile 错开不撞名。
              '通用设置',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          Column(
            children: [
              // v1.7.19 P3：改普通 tile——不再带「已配置」徽章（连接状态进页内看），
              // 省流量/图片清理已收编进「系统设置」页，副标题同步提示。
              ListTile(
                leading: const Icon(Icons.dns_outlined),
                title: const Text('系统设置'),
                subtitle: const Text('服务器连接 · 省流量 · 图片清理'),
                trailing: const Icon(Icons.chevron_right_outlined),
                onTap: () => _showServerConnection(context),
              ),
              Consumer2<SettingsProvider, AiProviderProvider>(
                builder: (context, settingsProvider, aiProvider, _) {
                  return _buildSettingTile(
                    context,
                    icon: Icons.smart_toy_outlined,
                    title: 'AI 设置',
                    subtitle: '大模型 API 配置',
                    configured: aiProvider.isAiConfigured,
                    statusText: aiProvider.isAiConfigured ? '已配置' : '未配置',
                    onTap: () => _showAiSettings(context),
                  );
                },
              ),
              // H4：扫码设置与提醒设置共用一个 Consumer<SettingsProvider>，
              // 提醒设置入口从「物品管理」卡迁入，落位在扫码设置之后、备份与恢复之前
              Consumer<SettingsProvider>(
                builder: (context, settingsProvider, _) {
                  return Column(
                    children: [
                      _buildSettingTile(
                        context,
                        icon: Icons.qr_code_outlined,
                        title: '扫码设置',
                        subtitle: '商品 API 配置 · 图书数据源',
                        configured: settingsProvider.isBarcodeConfigured,
                        statusText: settingsProvider.isBarcodeConfigured
                            ? settingsProvider.barcodeApiProvider
                            : null,
                        onTap: () => _showBarcodeSettings(context),
                      ),
                      ListTile(
                        leading: const Icon(Icons.notifications_outlined),
                        title: const Text('提醒设置'),
                        // v1.8.4 G 组：副标题与页内实际内容对齐（过期提前提醒 +
                        // 每日巡检汇总 + 备份提醒），阈值天数保留在页内说明里
                        subtitle: const Text('过期提醒 · 巡检汇总 · 备份提醒'),
                        trailing: const Icon(Icons.chevron_right_outlined),
                        onTap: () => _showSettingsManager(context),
                      ),
                    ],
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.import_export_outlined),
                title: const Text('备份与恢复'),
                subtitle: const Text('数据备份 · AI 与扫码配置备份'),
                trailing: const Icon(Icons.chevron_right_outlined),
                onTap: () => _showBackupTransfer(context),
              ),
              // v1.7.19 P3：省流量模式与图片清理迁入「系统设置」页（服务器连接），
              // 此处不再重复入口。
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

  /// v6 5.3：成员管理页入口
  void _showHouseMembers(BuildContext context, House house, [int initialTab = 0]) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => HouseMembersPage(
          houseId: house.id,
          houseName: house.name,
          initialTabIndex: initialTab,
        ),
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