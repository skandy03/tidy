import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import '../../api/api_client.dart';
import '../../api/family_api.dart';
import '../../api/images_api.dart';
import '../../providers/house_provider.dart';
import '../../providers/category_provider.dart';
import '../../providers/inventory_provider.dart';
import '../../providers/loan_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/ai_provider.dart';
import '../../providers/server_settings_provider.dart';
import '../../models/models.dart';
// v1.9.3 H1：默认头像与其他页统一——首字母彩圆
import '../../widgets/member_avatar.dart';
import '../../utils/app_info.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/data_palette.dart';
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
import 'book_barcode_settings_page.dart';
import 'backup_transfer_page.dart';
import 'server_connection_page.dart';
import 'ai_settings_page.dart';
import '../../theme/app_text.dart';
import '../../theme/app_icon_size.dart';
import '../../utils/prefs_namespace.dart';
import '../../utils/settings_search.dart';

/// 头像操作来源（null = 用户关闭弹层，不视为移除）
enum _AvatarAction { camera, gallery, remove }

class ProfileTab extends StatefulWidget {
  const ProfileTab({super.key});

  @override
  State<ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends State<ProfileTab> {
  bool _avatarSyncChecked = false;
  // A 组：家庭动态未读红点（best-effort，失败静默不显示）
  bool _houseActivityUnread = false;
  String? _checkedUnreadHouseId;
  // v1.9.2 D 组：服务端头像文件名（> 本地 avatarPath > 默认人形 的取图优先级）
  String? _serverAvatarFile;
  // v1.15.0 V6：设置搜索——空串为常规分组视图，非空按关键词过滤设置项
  String _settingsQuery = '';
  final TextEditingController _settingsSearchController =
      TextEditingController();

  /// v1.9.2 D 组：拉取 /api/auth/me 的 avatar_file，供用户卡与其他页头像同源。
  /// 失败静默（保持上次值），上传/移除头像成功后重新拉取以联动刷新。
  Future<void> _loadServerAvatar() async {
    final api = ApiClient.instance;
    if (!api.hasToken) return;
    try {
      final data = await api.get('/api/auth/me');
      if (data is Map) {
        final file = data['avatar_file']?.toString() ?? '';
        if (mounted) setState(() => _serverAvatarFile = file.isEmpty ? null : file);
      }
    } catch (_) {
      // 失败静默：沿用上次值
    }
  }

  /// 红点判定：activity 最新一条 id > 本地 last_seen 且最新一条不是自己产生。
  /// 需要我的 user_id（成员列表按用户名匹配）；任何请求失败都静默跳过。
  Future<void> _checkActivityUnread(String houseId) async {
    final api = ApiClient.instance;
    if (!api.hasToken) return;
    try {
      final familyApi = FamilyApi(api);
      final username = context.read<ServerSettingsProvider>().username;
      String? myUserId;
      try {
        final members = await familyApi.members(houseId);
        for (final m in members) {
          if (m['username']?.toString() == username) {
            myUserId = m['user_id']?.toString();
            break;
          }
        }
      } catch (_) {}
      final logs = await familyApi.activity(houseId, limit: 1);
      if (logs.isEmpty) return;
      final maxId = (logs.first['id'] as num?)?.toInt() ?? 0;
      if (maxId <= 0) return;
      final prefs = await NamespacedPrefs.getInstance();
      final lastSeen = prefs.getInt('activity_last_seen_$houseId') ?? 0;
      final latestIsMine = myUserId != null &&
          myUserId.isNotEmpty &&
          logs.first['user_id']?.toString() == myUserId;
      final unread = maxId > lastSeen && !latestIsMine;
      if (mounted &&
          _checkedUnreadHouseId == houseId &&
          unread != _houseActivityUnread) {
        setState(() => _houseActivityUnread = unread);
      }
    } catch (_) {
      // 失败静默：不显示红点也不报错
    }
  }

  @override
  void dispose() {
    _settingsSearchController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // v1.9.1 C：首帧后检查一次「本地有头像 + 服务端为空」→ 提示一次性同步
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkAvatarSync());
    // v1.9.2 D 组：拉服务端头像，用户卡与其他页同源联动
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadServerAvatar());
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
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          _buildUserCard(context),
          const SizedBox(height: AppSpacing.lg),
          // v1.15.4 F4-⑤：设置搜索框上移至屋主卡下方（iOS 设置同构），统领下方全部设置卡
          _buildSettingsSearchBar(context),
          const SizedBox(height: AppSpacing.lg),
          _buildHouseManagement(context),
          const SizedBox(height: AppSpacing.lg),
          // v1.11.0 §4.1：家庭协作卡——位于家庭管理与物品管理之间；
          // 受模块总开关控制，两行都关则整卡不渲染。
          _buildFamilyCollaboration(context),
          const SizedBox(height: AppSpacing.lg),
          _buildItemManagement(context),
          const SizedBox(height: AppSpacing.lg),
          _buildDataManagementSection(context),
          const SizedBox(height: AppSpacing.lg),
          _buildAboutSection(context),
        ],
      ),
    );
  }

  Widget _buildUserCard(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Row(
          children: [
            Consumer<SettingsProvider>(
              builder: (context, settings, _) {
                final avatarPath = settings.avatarPath;
                final hasAvatar =
                    avatarPath != null && avatarPath.isNotEmpty && File(avatarPath).existsSync();
                // 点击头像更换 / 移除自定义图片
                // v1.13.3：去掉右下角常驻小相机角标，保留点击更换头像与读屏语义。
                return Semantics(
                  button: true,
                  label: '更换头像',
                  child: GestureDetector(
                    onTap: () => _changeAvatar(context),
                    child: _buildProfileAvatar(context, hasAvatar, avatarPath),
                  ),
                );
              },
            ),
            const SizedBox(width: AppSpacing.lg),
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
                        style: AppText.titleLarge(context),
                      );
                    },
                  ),
                  const SizedBox(height: AppSpacing.xs),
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
                      return Text(sub, style: AppText.bodySmall(context));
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

  /// v1.9.2 D 组：用户卡头像取图优先级——服务端 avatar_file（与其他页同源，
  /// Bearer thumb）> 本地 avatarPath > 默认人形。加载失败回退本地/人形。
  Widget _buildProfileAvatar(BuildContext context, bool hasLocal, String? avatarPath) {
    final serverFile = _serverAvatarFile ?? '';
    final api = ApiClient.instance;
    if (serverFile.isNotEmpty && api.hasToken) {
      final base = api.baseUrl.endsWith('/')
          ? api.baseUrl.substring(0, api.baseUrl.length - 1)
          : api.baseUrl;
      return ClipOval(
        child: CachedNetworkImage(
          imageUrl: '$base/api/images/thumb/$serverFile',
          httpHeaders: {'Authorization': 'Bearer ${api.token}'},
          // v1.11.4 I：头像提权重 64→72
          width: 72,
          height: 72,
          fit: BoxFit.cover,
          placeholder: (_, _) => _defaultAvatar(context),
          errorWidget: (_, _, _) =>
              hasLocal ? _localAvatar(avatarPath) : _defaultAvatar(context),
        ),
      );
    }
    if (hasLocal) return _localAvatar(avatarPath);
    return _defaultAvatar(context);
  }

  Widget _localAvatar(String? path) {
    return CircleAvatar(
      // v1.11.4 I：头像提权重 radius 32→36
      radius: 36,
      backgroundImage: path != null ? FileImage(File(path)) : null,
      child: null,
    );
  }

  Widget _defaultAvatar(BuildContext context) {
    // v1.9.3 H1：已登录默认头像与其他页统一——首字母彩圆（与 memberAvatar
    // 同款规格，色键=首字母，跨页必然同色）；未登录保留人形图标。
    if (ApiClient.instance.hasToken) {
      final nickname = context.read<ServerSettingsProvider>().nickname;
      final name = nickname.isNotEmpty ? nickname : '简物';
      final ch =
          name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase();
      final avatarBg = memberAvatarColor(ch);
      // v1.11.4 I：头像提权重 radius 32→36
      final radius = 36.0;
      return CircleAvatar(
        radius: radius,
        backgroundColor: avatarBg,
        child: Text(
          ch,
          // v1.11.7 P2：对比色与字号与 member_avatar 同口径（去硬编码 Colors.white/30）
          style: TextStyle(
            color: onAvatarColor(avatarBg),
            fontSize: memberAvatarFontSize(radius * 2),
          ),
        ),
      );
    }
    return CircleAvatar(
      // v1.11.4 I：头像提权重 radius 32→36
      radius: 36,
      backgroundColor: Theme.of(context).colorScheme.primaryContainer,
      child: Icon(
        Icons.person_outlined,
        size: AppIconSize.feature,
        color: Theme.of(context).colorScheme.onPrimaryContainer,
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
                    style: AppText.bodyLarge(sheetContext).copyWith(color: Theme.of(sheetContext).colorScheme.error)),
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
          // v1.9.2 D 组：移除成功即清服务端头像缓存，用户卡即时回退本地/人形
          if (mounted) setState(() => _serverAvatarFile = null);
          // v1.9.3 H2：家庭管理页成员堆叠同步回退首字母
          if (context.mounted) await context.read<HouseProvider>().refresh();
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
    if (!context.mounted) return;
    // v1.9.2 E1：微信式裁剪——1:1 方框 + 圆形遮罩预览，可拖动缩放选区；
    // 取消裁剪则不落盘（与微信一致，头像必为方形）。仅头像走裁剪，
    // 封面 / AI 识图等其他上传点不受影响。
    final cropped = await ImageCropper().cropImage(
      sourcePath: picked.path,
      aspectRatio: const CropAspectRatio(ratioX: 1, ratioY: 1),
      uiSettings: [
        AndroidUiSettings(
          toolbarTitle: '裁剪头像',
          toolbarColor: Theme.of(context).colorScheme.primary,
          toolbarWidgetColor: Theme.of(context).colorScheme.onPrimary,
          cropGridColor: Theme.of(context).colorScheme.primary,
          activeControlsWidgetColor: Theme.of(context).colorScheme.primary,
          cropStyle: CropStyle.circle,
          lockAspectRatio: true,
        ),
        IOSUiSettings(
          title: '裁剪头像',
          aspectRatioLockEnabled: true,
          resetAspectRatioEnabled: false,
        ),
      ],
    );
    if (cropped == null) return; // 取消裁剪：头像不变
    final dir = await getApplicationDocumentsDirectory();
    final saved = await File(cropped.path)
        .copy('${dir.path}${Platform.pathSeparator}avatar.jpg');
    await settings.setAvatarPath(saved.path);
    // v7：已登录时上传三档图片并绑定服务端头像（离线/失败降级为仅本地，不阻断）
    final api = ApiClient.instance;
    if (api.hasToken) {
      try {
        final original = await ImagesApi(api).uploadImage(File(saved.path));
        await api.put('/api/auth/me/avatar', {'original': original});
        // v1.9.2 D 组：上传成功即刷新服务端头像，用户卡与其他页同源
        await _loadServerAvatar();
        // v1.9.3 H2：重新拉取家庭列表——家庭管理页成员堆叠头像即时更新
        // （/api/houses 的 member_avatar_files 随 user.avatar_file 带回）
        if (context.mounted) await context.read<HouseProvider>().refresh();
      } catch (_) {}
    }
  }

  Widget _buildHouseManagement(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // v1.11.4 I：卡头统一（34px 图标 chip + 标题 + 副标题）
          _buildSectionHeader(Icons.groups_outlined, '家庭管理',
              '当前家庭 · 成员 · 动态',
              iconColor: Theme.of(context).colorScheme.primary),
          Consumer<HouseProvider>(
            builder: (context, houseProvider, _) {
              final house = houseProvider.currentHouse;
              // A 组：当前家庭变化时 best-effort 复查动态红点（postFrame，避免 build 内网络）
              if (house != null && _checkedUnreadHouseId != house.id) {
                _checkedUnreadHouseId = house.id;
                WidgetsBinding.instance.addPostFrameCallback(
                    (_) => _checkActivityUnread(house.id));
              }
              return Column(
                children: [
                  ListTile(
                    leading: _tintedIcon(Icons.home_outlined,
                        Theme.of(context).colorScheme.primary),
                    title: const Text('当前家庭'),
                    subtitle: Text(house?.name ?? '未选择'),
                    trailing: const Icon(Icons.chevron_right_outlined),
                    onTap: () => _showHouseManager(context),
                  ),
                  // v1.8.1 F2：「成员与家庭动态」拆成两张入口卡（真机反馈过挤），
                  // 各自直达成员页对应 Tab。
                  if (house != null) ...[
                    ListTile(
                      leading: _tintedIcon(Icons.group_outlined,
                          Theme.of(context).colorScheme.primary),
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
                      leading: _tintedIcon(Icons.history_outlined,
                          Theme.of(context).colorScheme.primary),
                      title: const Text('家庭动态'),
                      subtitle: const Text('谁动了什么 · 支持一键撤销'),
                      // A 组：有他人新动态时 trailing 叠小红点
                      trailing: _houseActivityUnread
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: Theme.of(context).colorScheme.error,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                const Icon(Icons.chevron_right_outlined),
                              ],
                            )
                          : const Icon(Icons.chevron_right_outlined),
                      // v1.8.3 C：独立动态页（不再混成员/邀请 tab）；
                      // 返回后复检一次红点（进页已写 last seen，红点应消失）
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => FamilyActivityPage(
                            houseId: house.id,
                            houseName: house.name,
                          ),
                        ),
                      ).then((_) => _checkActivityUnread(house.id)),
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

  /// v1.11.0 §4.1：家庭协作卡（借出归还 / 分工盘点两行）。
  /// - viewer 可见（进入页内只读查看合理，不套物品管理卡的整卡隐藏逻辑）；
  /// - 受模块总开关 enable_loans / enable_inventory 控制，两行都关则整卡不渲染；
  /// - 副标题角标 best-effort（读 LoanProvider / InventoryProvider 已加载数据，失败静默）。
  Widget _buildFamilyCollaboration(BuildContext context) {
    return Consumer2<SettingsProvider, HouseProvider>(
      builder: (context, sp, houseProvider, _) {
        final showLoans = sp.enableLoans;
        final showInventory = sp.enableInventory;
        if (!showLoans && !showInventory) {
          return const SizedBox.shrink();
        }
        return Card(
          margin: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // v1.11.4 I：卡头统一（同卡图标同色——协作绿）
              _buildSectionHeader(Icons.handshake_outlined, '家庭协作',
                  '借出归还 · 分工盘点',
                  iconColor: AppDataPalette.sectionIconGreen),
              if (showLoans)
                Consumer<LoanProvider>(
                  builder: (context, loanProvider, _) => ListTile(
                    leading: _tintedIcon(Icons.swap_horiz_outlined,
                        AppDataPalette.sectionIconGreen),
                    title: const Text('借出归还'),
                    subtitle: Text('进行中 ${loanProvider.activeCount} 笔'),
                    trailing: const Icon(Icons.chevron_right_outlined),
                    onTap: () =>
                        Navigator.of(context).pushNamed('/loans'),
                  ),
                ),
              if (showInventory)
                Consumer<InventoryProvider>(
                  builder: (context, invProvider, _) {
                    final todo = invProvider.myAssignments
                        .where((a) => a.status != 'done')
                        .length;
                    return ListTile(
                      leading: _tintedIcon(Icons.fact_check_outlined,
                          AppDataPalette.sectionIconGreen),
                      title: const Text('分工盘点'),
                      subtitle: Text('$todo 项待办'),
                      trailing: const Icon(Icons.chevron_right_outlined),
                      onTap: () =>
                          Navigator.of(context).pushNamed('/inventory'),
                    );
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildItemManagement(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // v1.11.4 I：卡头统一（同卡图标同色——物品绿）
          _buildSectionHeader(Icons.inventory_2_outlined, '物品管理',
              '分类 · 属性 · 标签',
              iconColor: AppDataPalette.sectionIconGreen),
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
                    leading: _tintedIcon(Icons.category_outlined,
                        AppDataPalette.sectionIconGreen),
                    title: const Text('分类管理'),
                    subtitle: Text('${categoryProvider.categories.length} 个分类'),
                    trailing: const Icon(Icons.chevron_right_outlined),
                    onTap: () => _showCategoryManager(context),
                  ),
                  ListTile(
                    leading: _tintedIcon(
                        Icons.tune_outlined, AppDataPalette.sectionIconGreen),
                    title: const Text('属性管理'),
                    subtitle: const Text('管理动态扩展属性'),
                    trailing: const Icon(Icons.chevron_right_outlined),
                    onTap: () => _showAttributeManager(context),
                  ),
                  ListTile(
                    leading: _tintedIcon(
                        Icons.label_outlined, AppDataPalette.sectionIconGreen),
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

  /// v1.15.0 V6：设置项条目——搜索态与常规态共用同一份定义，
  /// 只重排不改入口语义（builder 与改造前的 tile 逐一对应）。
  List<_SettingsEntry> _settingsEntries(BuildContext context) {
    final isOwner = context.watch<HouseProvider>().isOwner;
    return <_SettingsEntry>[
      _SettingsEntry(
        icon: Icons.dns_outlined,
        title: '系统设置',
        subtitle: isOwner ? '服务器连接 · 省流量 · 图片清理' : '服务器连接 · 省流量',
        keywords: '服务器 连接 省流量 图片清理 存储 网络',
        builder: (ctx) => ListTile(
          leading: _tintedIcon(
              Icons.dns_outlined, Theme.of(ctx).colorScheme.onSurfaceVariant),
          title: const Text('系统设置'),
          subtitle: Text(isOwner ? '服务器连接 · 省流量 · 图片清理' : '服务器连接 · 省流量'),
          trailing: const Icon(Icons.chevron_right_outlined),
          onTap: () => _showServerConnection(ctx),
        ),
      ),
      _SettingsEntry(
        icon: Icons.smart_toy_outlined,
        title: 'AI 设置',
        subtitle: '大模型 API 配置',
        keywords: 'AI 大模型 API 视觉 聊天 配置',
        builder: (ctx) => Consumer2<SettingsProvider, AiProviderProvider>(
          builder: (ctx, settingsProvider, aiProvider, _) {
            return _buildSettingTile(
              ctx,
              icon: Icons.smart_toy_outlined,
              title: 'AI 设置',
              subtitle: '大模型 API 配置',
              // v1.11.2 改动三：显式候选链非空也算已配置；来源徽章接候选链
              // 线路构成（混合 / 本机 / 家庭，空链沿用旧标签口径）。
              configured: aiProvider.effectiveChatConfigured ||
                  aiProvider.effectiveVisionConfigured ||
                  aiProvider.chatCandidates.isNotEmpty ||
                  aiProvider.visionCandidates.isNotEmpty,
              statusText: aiProvider.effectiveChatConfigured
                  ? aiProvider.chatSourceBadge
                  : aiProvider.visionSourceBadge,
              onTap: () => _showAiSettings(ctx),
            );
          },
        ),
      ),
      _SettingsEntry(
        icon: Icons.qr_code_outlined,
        title: '商品扫码设置',
        subtitle: '主源 · 备源 · 国际源',
        keywords: '扫码 条码 商品 主源 备源 国际源',
        builder: (ctx) => Consumer<SettingsProvider>(
          builder: (ctx, settingsProvider, _) {
            // v1.11.3 F2：扫码设置拆两页——商品（主源/备源/国际四库/缓存）
            // 与图书（ISBN 查书数据源）各自独立入口。
            // v1.13.3：副标题删「· UPC」——UPCitemdb 自 v1.11.4 F1 起已是
            // 「国际源」子级兜底，不再单列；副标题在 360dp 窄屏单行显示。
            return _buildSettingTile(
              ctx,
              icon: Icons.qr_code_outlined,
              title: '商品扫码设置',
              subtitle: '主源 · 备源 · 国际源',
              configured: settingsProvider.isBarcodeConfigured,
              statusText: settingsProvider.isBarcodeConfigured
                  ? settingsProvider.barcodeApiProvider
                  : null,
              onTap: () => _showBarcodeSettings(ctx),
            );
          },
        ),
      ),
      _SettingsEntry(
        icon: Icons.menu_book_outlined,
        title: '图书扫码设置',
        subtitle: 'ISBN 查书数据源',
        keywords: '图书 扫码 ISBN 查书 数据源',
        builder: (ctx) => ListTile(
          leading: _tintedIcon(Icons.menu_book_outlined,
              Theme.of(ctx).colorScheme.onSurfaceVariant),
          title: const Text('图书扫码设置'),
          subtitle: const Text('ISBN 查书数据源'),
          trailing: const Icon(Icons.chevron_right_outlined),
          onTap: () => _showBookBarcodeSettings(ctx),
        ),
      ),
      _SettingsEntry(
        icon: Icons.notifications_outlined,
        title: '提醒设置',
        subtitle: '过期提醒 · 巡检汇总 · 备份提醒',
        keywords: '提醒 过期 巡检 汇总 备份 通知',
        builder: (ctx) => ListTile(
          leading: _tintedIcon(Icons.notifications_outlined,
              Theme.of(ctx).colorScheme.onSurfaceVariant),
          title: const Text('提醒设置'),
          // v1.8.4 G 组：副标题与页内实际内容对齐（过期提前提醒 +
          // 每日巡检汇总 + 备份提醒），阈值天数保留在页内说明里
          subtitle: const Text('过期提醒 · 巡检汇总 · 备份提醒'),
          trailing: const Icon(Icons.chevron_right_outlined),
          onTap: () => _showSettingsManager(ctx),
        ),
      ),
      _SettingsEntry(
        icon: Icons.import_export_outlined,
        title: '备份与恢复',
        subtitle: '数据备份 · AI 与扫码配置备份',
        keywords: '备份 恢复 导出 导入 迁移 配置',
        builder: (ctx) => ListTile(
          leading: _tintedIcon(Icons.import_export_outlined,
              Theme.of(ctx).colorScheme.onSurfaceVariant),
          title: const Text('备份与恢复'),
          subtitle: const Text('数据备份 · AI 与扫码配置备份'),
          trailing: const Icon(Icons.chevron_right_outlined),
          onTap: () => _showBackupTransfer(ctx),
        ),
      ),
    ];
  }

  // v1.15.1 UI-2：独立页级搜索栏（卡外上方，显式钉文字色，避免与卡头贴连）
  Widget _buildSettingsSearchBar(BuildContext context) {
    final q = _settingsQuery.trim();
    final cs = Theme.of(context).colorScheme;
    return TextField(
      controller: _settingsSearchController,
      onChanged: (v) => setState(() => _settingsQuery = v),
      textInputAction: TextInputAction.search,
      style: AppText.bodyMedium(context).copyWith(color: cs.onSurface),
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: cs.surface,
        prefixIcon: Icon(Icons.search_outlined,
            size: AppIconSize.md, color: cs.onSurfaceVariant),
        hintText: '搜索设置项（如：备份、扫码、提醒）',
        hintStyle:
            AppText.bodyMedium(context).copyWith(color: cs.onSurfaceVariant),
        suffixIcon: q.isEmpty
            ? null
            : IconButton(
                tooltip: '清除搜索',
                icon: Icon(Icons.close_outlined,
                    size: AppIconSize.md, color: cs.onSurfaceVariant),
                onPressed: _clearSettingsSearch,
              ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.md)),
          borderSide: BorderSide(color: cs.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.md)),
          borderSide: BorderSide(color: cs.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.md)),
          borderSide: BorderSide(color: cs.primary),
        ),
      ),
    );
  }

  Widget _buildDataManagementSection(BuildContext context) {
    final q = _settingsQuery.trim();
    final entries = _settingsEntries(context);
    final filtered =
        q.isEmpty ? entries : entries.where((e) => e.matches(q)).toList();
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // v1.11.4 I：卡头统一（同卡图标同色——设置灰）
          _buildSectionHeader(Icons.settings_outlined, '通用设置',
              '系统 · AI · 扫码 · 提醒 · 备份'),
          if (q.isNotEmpty && filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.lg),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '没有匹配「$q」的设置项',
                      style: AppText.bodySmall(context)
                          .copyWith(color: cs.onSurfaceVariant),
                    ),
                  ),
                  TextButton(
                    onPressed: _clearSettingsSearch,
                    child: const Text('清除搜索'),
                  ),
                ],
              ),
            )
          else
            Column(children: [for (final e in filtered) e.builder(context)]),
        ],
      ),
    );
  }

  /// v1.15.0 V6：清空设置搜索，回到常规分组视图。
  void _clearSettingsSearch() {
    _settingsSearchController.clear();
    setState(() => _settingsQuery = '');
  }

  /// v1.9.2 F8：设置类 tile 图标淡色圆底（34px，分组配色——家庭蓝/物品绿/
  /// 数据 amber/设置灰；与系统设置页 F7、属性/标签管理页同规格）。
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

  /// v1.11.4 I：我的页卡头统一——「34px 圆底图标 chip + titleMedium 标题 +
  /// bodySmall 副标题」，复用 v1.11.2 AI 设置页段头范式。iconColor 决定同卡图标色。
  Widget _buildSectionHeader(IconData icon, String title, String subtitle,
      {Color? iconColor}) {
    final color = iconColor ?? Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, AppSpacing.sm),
      child: Row(
        children: [
          _tintedIcon(icon, color),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // v1.11.8 N-P3-6：textTheme 绕过改 AppText.titleMedium。
                Text(title, style: AppText.titleMedium(context)),
                if (subtitle.isNotEmpty)
                  Text(
                    subtitle,
                    style: AppText.bodySmall(context).copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
              ],
            ),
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
    Color? iconColor,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading: _tintedIcon(
          icon, iconColor ?? Theme.of(context).colorScheme.onSurfaceVariant),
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
                  style: AppText.bodySmall(context).copyWith(
                        color: configured
                            ? Theme.of(context).colorScheme.onPrimaryContainer
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          const Icon(Icons.chevron_right_outlined),
        ],
      ),
      onTap: onTap,
    );
  }

  Widget _buildAboutSection(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // v1.11.4 I：卡头统一（同卡图标同色——关于灰）
          _buildSectionHeader(Icons.info_outline, '关于', '版本信息 · 开源许可'),
          ListTile(
            leading: _tintedIcon(Icons.info_outline,
                Theme.of(context).colorScheme.onSurfaceVariant),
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

  /// v1.11.3 F2：图书扫码设置（从原「扫码设置」页拆出的独立页）。
  void _showBookBarcodeSettings(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const BookBarcodeSettingsPage(),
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

/// v1.15.0 V6：设置项条目描述（标题 + 一句解释 + 关键词 + 统一行构建器）。
class _SettingsEntry {
  const _SettingsEntry({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.keywords,
    required this.builder,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String keywords;
  final Widget Function(BuildContext) builder;

  /// 关键词匹配：标题 / 副标题 / 别名关键词任一命中。
  bool matches(String query) =>
      settingsEntryMatches(query, <String>[title, subtitle, keywords]);
}
