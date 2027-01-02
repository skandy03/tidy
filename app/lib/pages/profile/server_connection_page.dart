import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../providers/server_settings_provider.dart';
import '../../providers/settings_provider.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/error_state_view.dart';
import 'image_gc_page.dart';
import 'server_settings_page.dart';
import '../../theme/app_text.dart';
import '../../theme/app_colors.dart';
import '../../utils/server_url_guard.dart';
import '../../theme/app_spacing.dart';
import '../../../theme/data_palette.dart';
import '../../theme/app_icon_size.dart';
import '../../api/api_client.dart';
import '../../api/maintenance_api.dart';
import '../../providers/house_provider.dart';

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
  // v1.14.2 R23⑦：小圆点是图形尺寸（非 4pt 间距），集中命名避免 off-grid 散布
  static const double _badgeDotSize = 6;

  bool _isTesting = false;
  Map<String, dynamic>? _gcSummary;
  bool _gcChecked = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_gcChecked) _probeImageGc();
  }
  Future<void> _probeImageGc() async {
    if (!context.read<HouseProvider>().isOwner) return;
    try {
      final api = MaintenanceApi(ApiClient.instance);
      final report = await api.previewImageGc();
      if (!mounted) return;
      setState(() { _gcSummary = report; _gcChecked = true; });
    } catch (_) { if (!mounted) return; setState(() => _gcChecked = true); }
  }
  static String _formatBytes(Object? value) {
    final bytes = (value is num) ? value.toInt() : 0;
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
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
    // v1.8.2 D：收敛共享确认（退出可重登录，danger=false 但样式统一）
    final confirmed = await showActionConfirmDialog(
      context: context,
      title: '退出登录',
      message: '将清除本机的登录凭证与本机个人设置（AI/扫码 Key、搜索历史、购物清单勾选等），'
          '业务数据仍保留在服务器上。确定退出？',
      confirmLabel: '退出',
    );
    if (confirmed != true || !mounted) return;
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

  /// v1.9.4 I10：管理已保存服务器地址——切换 / 重命名 / 删除。
  Future<void> _manageServerProfiles(ServerSettingsProvider server) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Row(
                children: [
                  Icon(Icons.bookmarks_outlined,
                      size: AppIconSize.md, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(width: 10),
                  // v1.11.8 N-P3-6：textTheme 绕过改 AppText.titleMedium。
                  Text('已保存的服务器',
                      style: AppText.titleMedium(context)),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () => _addServerProfile(sheetContext, server),
                    icon: const Icon(Icons.add, size: AppIconSize.xs),
                    label: const Text('新增'),
                  ),
                ],
              ),
            ),
            if (server.profiles.isEmpty)
              EmptyStateView(
                expand: false,
                compact: true,
                icon: Icons.bookmarks_outlined,
                title: '暂无已保存地址',
                // v1.16 V1-5 §4.1 #25：补指路 message。
                message: '保存过的服务器地址会出现在这里',
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final p in server.profiles)
                      ListTile(
                        leading: Icon(
                          server.currentProfile?.key == p.key
                              ? Icons.check_circle_outline
                              : Icons.dns_outlined,
                          color: server.currentProfile?.key == p.key
                              ? Theme.of(context).colorScheme.primary
                              : null,
                        ),
                        title: Text(p.label),
                        subtitle: Text(p.url.replaceFirst(RegExp(r'^https?://'), '')),
                        onTap: () async {
                          if (server.currentProfile?.key == p.key) {
                            Navigator.pop(sheetContext);
                            return;
                          }
                          await server.switchTo(p);
                          if (!mounted) return;
                          final messenger = ScaffoldMessenger.of(context);
                          if (sheetContext.mounted) Navigator.pop(sheetContext);
                          messenger.showSnackBar(
                              SnackBar(content: Text('已切换到「${p.label}」')));
                        },
                        trailing: PopupMenuButton<String>(
                          onSelected: (action) async {
                            if (action == 'rename') {
                              await _renameServerProfile(sheetContext, server, p);
                            } else if (action == 'delete') {
                              final ok = await server.removeProfile(p);
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(ok ? '已删除' : '至少保留一条地址')),
                                );
                              }
                            }
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'rename', child: Text('重命名')),
                            PopupMenuItem(value: 'delete', child: Text('删除')),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: AppSpacing.sm),
          ],
        ),
      ),
    );
  }

  Future<void> _addServerProfile(
      BuildContext sheetContext, ServerSettingsProvider server) async {
    final labelCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: sheetContext,
      builder: (ctx) => AlertDialog(
        title: const Text('新增服务器地址'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: labelCtrl,
              decoration: const InputDecoration(labelText: '别名（如：家里 WiFi）'),
            ),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: urlCtrl,
              decoration: const InputDecoration(
                  labelText: '地址', hintText: 'http://192.168.1.10:8630'),
              keyboardType: TextInputType.url,
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: urlCtrl,
              builder: (ctx2, value, _) {
                final warning = publicHttpWarning(value.text);
                if (warning == null) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.xs),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.warning_amber_outlined,
                          size: AppIconSize.xs,
                          color: AppColors.of(ctx2).warning),
                      const SizedBox(width: AppSpacing.xs),
                      Expanded(
                        child: Text(warning,
                            style: AppText.bodySmall(ctx2)
                                .copyWith(color: AppColors.of(ctx2).warning)),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('保存')),
        ],
      ),
    );
    if (ok != true) return;
    final url = urlCtrl.text.trim();
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('地址需以 http:// 或 https:// 开头')));
      }
      return;
    }
    await server.addProfile(labelCtrl.text, url);
  }

  Future<void> _renameServerProfile(BuildContext sheetContext,
      ServerSettingsProvider server, ServerProfile profile) async {
    final ctrl = TextEditingController(text: profile.label);
    final ok = await showDialog<bool>(
      context: sheetContext,
      builder: (ctx) => AlertDialog(
        title: const Text('重命名服务器'),
        content: TextField(controller: ctrl, decoration: const InputDecoration(labelText: '别名')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('保存')),
        ],
      ),
    );
    if (ok == true) await server.renameProfile(profile, ctrl.text);
  }

  /// v1.13.6 第 2 项：改密弹窗，成功后清本地凭证并触发根状态机回登录页。
  Future<void> _changePassword() async {
    final oldCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('修改密码'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: oldCtrl, obscureText: true,
                decoration: const InputDecoration(labelText: '原密码')),
            const SizedBox(height: AppSpacing.sm),
            // v1.15.4 F4-⑧：事先告知位数规则（与服务端 _validate_password 同口径）
            TextField(
                controller: newCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: '新密码',
                  helperText: '至少 6 位，不超过 72 字节（中文按 3 字节计）',
                )),
            const SizedBox(height: AppSpacing.sm),
            TextField(controller: confirmCtrl, obscureText: true,
                decoration: const InputDecoration(labelText: '确认新密码')),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('保存')),
        ],
      ),
    );
    if (ok != true) return;
    if (newCtrl.text != confirmCtrl.text) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('两次输入的新密码不一致')));
      }
      return;
    }
    // v1.13.7：与服务端 _validate_password 同口径（6 字符下限 / 72 UTF-8 字节上限）
    if (newCtrl.text.length < 6) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('密码至少 6 位')));
      }
      return;
    }
    if (utf8.encode(newCtrl.text).length > 72) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('密码不能超过 72 字节（中文按 3 字节计）')));
      }
      return;
    }
    try {
      await ApiClient.instance.put('/api/auth/password', {
        'old_password': oldCtrl.text,
        'new_password': newCtrl.text,
      });
      await _clearAuthAndRelogin();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyErrorDetail(e.toString()))),
        );
      }
    }
  }

  Future<void> _revokeAllDevices() async {
    final ok = await showActionConfirmDialog(
      context: context,
      title: '退出所有设备？',
      message: '将撤销本账号在所有设备上的登录状态（包括当前设备），需要重新登录。',
      confirmLabel: '退出所有设备',
      danger: true,
    );
    if (ok != true) return;
    try {
      await ApiClient.instance.post('/api/auth/revoke-all', {});
      await _clearAuthAndRelogin();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyErrorDetail(e.toString()))),
        );
      }
    }
  }

  /// 禁 pushNamedAndRemoveUntil（main.dart:780-786 真机卡死教训）；
  /// 经 onUnauthorized 触发根 _AuthGate 回到 ServerSettingsPage。
  Future<void> _clearAuthAndRelogin() async {
    await ApiClient.instance.clearToken();
    ApiClient.instance.onUnauthorized.value++;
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
            padding: const EdgeInsets.all(AppSpacing.lg),
            children: [
              // v1.11.2 改动五：三卡分区 + 卡内统一页头（图标 chip + 标题 + 副标题 + 状态徽章）。
              // 卡一：服务器（连接状态与账户）。
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // v1.15.4 W3：dns 图标收口为线性语义图标（storage / lan），
                      // 与 v1.15.3 F1 server_settings_page 品牌位一致；档案列表 leading 不动
                      _cardHeader(
                        icon: Icons.storage_outlined,
                        title: '服务器',
                        subtitle: '连接状态与账户',
                        badge: _connectionBadge(server),
                      ),
                      const Divider(height: AppSpacing.xl),
                      _infoRow(Icons.lan_outlined, '服务器地址', server.serverUrl,
                          copyable: true),
                      // v1.9.4 I10：当前档案别名（内网/公网一眼可辨）
                      if (server.currentProfile != null)
                        Padding(
                          padding: const EdgeInsets.only(left: 28, top: AppSpacing.xs),
                          child: Text(
                            '当前：${server.currentProfile!.label}',
                            style: AppText.bodySmall(context).copyWith(
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                          ),
                        ),
                      const SizedBox(height: 10),
                      _infoRow(Icons.person_outline, '当前用户',
                          server.username.isEmpty ? '' : server.username),
                      const SizedBox(height: AppSpacing.lg),
                      // v1.15.1 UI-6：三按钮一行三等宽，避免 Wrap 折成 2+1 留白
                      // v1.15.4 F4-⑦：顺序改为 测试连接 → 管理地址 → 退出登录（危险操作末位）
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                // v1.16 V1-1c：compact 扣 8px，写 48 实际落 40。
                                minimumSize: const Size(0, 48),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                padding: const EdgeInsets.symmetric(horizontal: 4),
                              ),
                              onPressed: _isTesting ? null : _testConnection,
                              icon: _isTesting
                                  ? const SizedBox(
                                      width: AppSpacing.lg,
                                      height: 16,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : const Icon(Icons.wifi_tethering, size: AppIconSize.sm),
                              label: const Text('测试连接'),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          // v1.9.4 I10：多服务器地址管理入口
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                // v1.16 V1-1c：compact 扣 8px，写 48 实际落 40。
                                minimumSize: const Size(0, 48),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                padding: const EdgeInsets.symmetric(horizontal: 4),
                              ),
                              onPressed: () => _manageServerProfiles(server),
                              icon: const Icon(Icons.bookmarks_outlined, size: AppIconSize.sm),
                              label: const Text('管理地址'),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: server.isConfigured
                                // v1.9.2 F7：退出登录 error 色描边，与「测试连接」视觉区分
                                ? OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      // v1.16 V1-1c：compact 扣 8px，写 48 实际落 40。
                                      minimumSize: const Size(0, 48),
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      padding: const EdgeInsets.symmetric(horizontal: 4),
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
                                    icon: const Icon(Icons.logout_outlined, size: AppIconSize.sm),
                                    label: const Text('退出登录'),
                                  )
                                : FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      // v1.16 V1-1c：compact 扣 8px，写 48 实际落 40。
                                      minimumSize: const Size(0, 48),
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      padding: const EdgeInsets.symmetric(horizontal: 4),
                                    ),
                                    onPressed: _relogin,
                                    icon: const Icon(Icons.login_outlined, size: AppIconSize.sm),
                                    label: const Text('重新登录'),
                                  ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              // v1.13.6 第 2 项：账号安全（改密 / 撤销全部会话）。
              Card(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(AppSpacing.lg,
                          AppSpacing.lg, AppSpacing.lg, AppSpacing.md),
                      child: _cardHeader(
                        icon: Icons.shield_outlined,
                        title: '账号安全',
                        subtitle: '修改密码与设备会话',
                      ),
                    ),
                    const Divider(height: 1),
                    if (server.isConfigured) ...[
                      ListTile(
                        leading: _tintedIcon(Icons.key_outlined,
                            Theme.of(context).colorScheme.primary),
                        title: const Text('修改密码'),
                        subtitle: const Text('修改后其他设备的登录将失效'),
                        trailing: const Icon(Icons.chevron_right_outlined),
                        onTap: _changePassword,
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: _tintedIcon(Icons.logout_outlined,
                            Theme.of(context).colorScheme.error),
                        title: const Text('退出所有设备'),
                        subtitle: const Text('撤销本账号全部设备的登录状态'),
                        trailing: const Icon(Icons.chevron_right_outlined),
                        onTap: _revokeAllDevices,
                      ),
                    ] else
                      const Padding(
                        padding: EdgeInsets.all(AppSpacing.lg),
                        child: Text('连接服务器后可管理密码与设备会话'),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              // 卡二：通用（省流量 / 保留 EXIF / 图片清理）。
              Card(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(AppSpacing.lg,
                          AppSpacing.lg, AppSpacing.lg, AppSpacing.md),
                      child: _cardHeader(
                        icon: Icons.tune_outlined,
                        title: '通用',
                        subtitle: '流量与图片偏好',
                        badge: _scopeBadge('仅本设备'),
                      ),
                    ),
                    const Divider(height: 1),
                    Consumer<SettingsProvider>(
                      builder: (context, settingsProvider, _) {
                        return SwitchListTile(
                          secondary: _tintedIcon(
                              Icons.data_saver_on_outlined,
                              Theme.of(context).colorScheme.primary),
                          title: const Text('省流量模式'),
                          subtitle: const Text('详情页只加载缩略图，节省流量（仅本设备）'),
                          value: settingsProvider.dataSaverMode,
                          onChanged: (value) =>
                              settingsProvider.toggleDataSaverMode(value),
                        );
                      },
                    ),
                    const Divider(height: 1),
                    // v1.15.3 B4：卡片密度双档设置入口（默认舒适，与布局切换并列）
                    Consumer<SettingsProvider>(
                      builder: (context, settingsProvider, _) {
                        final compact = settingsProvider.cardDensity == 'compact';
                        return ListTile(
                          leading: _tintedIcon(
                              Icons.density_medium_outlined,
                              Theme.of(context).colorScheme.primary),
                          title: const Text('卡片密度'),
                          subtitle: Text(compact ? '紧凑：一屏多看几件' : '舒适：默认大图与间距'),
                          trailing: const Icon(Icons.chevron_right_outlined),
                          onTap: () async {
                            final picked = await showDialog<String>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Text('卡片密度'),
                                content: RadioGroup<String>(
                                  groupValue: settingsProvider.cardDensity,
                                  onChanged: (v) => Navigator.pop(ctx, v),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      RadioListTile<String>(
                                        title: const Text('舒适（默认）'),
                                        subtitle: const Text('40dp 缩略图 · 2 列网格'),
                                        value: 'comfortable',
                                      ),
                                      RadioListTile<String>(
                                        title: const Text('紧凑'),
                                        subtitle: const Text('32dp 缩略图 · 3 列网格'),
                                        value: 'compact',
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                            if (picked != null) {
                              await settingsProvider.setCardDensity(picked);
                            }
                          },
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
                          subtitle: const Text('开启后原图保留 EXIF（WebP / 动图不支持，默认关；仅本设备）'),
                          value: settingsProvider.preserveExif,
                          onChanged: (value) async {
                            if (!value) {
                              await settingsProvider.togglePreserveExif(false);
                              return;
                            }
                            final ok = await showActionConfirmDialog(
                              context: context,
                              title: '保留照片拍摄信息？',
                              message: '开启后上传的图片原图会保留 GPS 位置与设备信息，对能看到原图的家庭成员可见。详情图与缩略图仍会剥离；WebP 与动图不支持保留 EXIF 或动画，会降级为静态 WebP。确定开启？',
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
                    if (context.watch<HouseProvider>().isOwner) ...[
                      ListTile(
                        leading: _tintedIcon(
                            Icons.cleaning_services_outlined,
                            Theme.of(context).colorScheme.primary),
                        title: const Text('图片清理'),
                        subtitle: _gcChecked && _gcSummary != null &&
                                (_gcSummary!['orphan_count'] as num?)?.toInt() != 0
                            ? Text('${_gcSummary!['orphan_count']} 个无引用文件，共 ${_formatBytes(_gcSummary!['orphan_bytes'])}')
                            : const Text('预览并清理服务器上无引用的孤儿图片'),
                        trailing: const Icon(Icons.chevron_right_outlined),
                        onTap: () async {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const ImageGcPage()),
                          );
                          _probeImageGc();
                        },
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              // v1.11.2 改动一：卡三——协作模块总开关（自「我的」页迁入，独立卡不并入通用卡）。
              Card(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(AppSpacing.lg,
                          AppSpacing.lg, AppSpacing.lg, AppSpacing.md),
                      child: _cardHeader(
                        icon: Icons.groups_outlined,
                        title: '协作模块',
                        subtitle: '借出归还与分工盘点入口（仅隐藏本机入口，服务端不拦截）',
                        // v1.13.15 M8：实际是 device 键（本机生效），徽章不能标「家庭共用」
                        badge: _scopeBadge('仅本设备'),
                      ),
                    ),
                    const Divider(height: 1),
                    Consumer<SettingsProvider>(
                      builder: (context, sp, _) {
                        return SwitchListTile(
                          secondary: _tintedIcon(
                              Icons.handshake_outlined,
                              Theme.of(context).colorScheme.primary),
                          title: const Text('借出归还'),
                          subtitle: const Text('物品借出、归还与借用人管理（仅隐藏入口）'),
                          value: sp.enableLoans,
                          onChanged: (value) => sp.setEnableLoans(value),
                        );
                      },
                    ),
                    const Divider(height: 1),
                    Consumer<SettingsProvider>(
                      builder: (context, sp, _) {
                        return SwitchListTile(
                          secondary: _tintedIcon(
                              Icons.checklist_outlined,
                              Theme.of(context).colorScheme.primary),
                          title: const Text('分工盘点'),
                          subtitle: const Text('家庭成员分工盘点与进度汇总（仅隐藏入口）'),
                          value: sp.enableInventory,
                          onChanged: (value) => sp.setEnableInventory(value),
                        );
                      },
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

  /// v1.11.2 改动五：卡内统一页头——图标 chip + 标题 + 副标题（+ 可选状态徽章）。
  Widget _cardHeader({
    required IconData icon,
    required String title,
    String? subtitle,
    Widget? badge,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            // v1.11.8 N-P3-1：图标 chip 底改 surfaceContainerLow（原来
            // primary.withValues(alpha:0.10) 派生色未走 token）。
            color: cs.surfaceContainerLow,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: AppIconSize.md, color: cs.primary),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // v1.11.8 N-P3-1：textTheme 绕过改 AppText.titleMedium。
              Text(title, style: AppText.titleMedium(context)),
              if (subtitle != null && subtitle.isNotEmpty) ...[
                // v1.11.8 N-P3-1：2dp→AppSpacing.xs；副标题用 cs.outline 作正文
                // 违契约（outline 不可作正文），改 onSurfaceVariant。
                const SizedBox(height: AppSpacing.xs),
                Text(
                  subtitle,
                  style: AppText.bodySmall(context)
                      .copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ],
          ),
        ),
        ?badge,
      ],
    );
  }

  /// v1.11.2 改动五 + v1.14.0 F2-V1：连接状态三态（未验证 / 已验证 / 失败）+ 验证时间。
  Widget _connectionBadge(ServerSettingsProvider server) {
    final cs = Theme.of(context).colorScheme;
    final verifiedAt = server.lastVerifiedAt;
    final color = !server.isConfigured
        ? cs.outline
        : (server.lastVerifyFailed == true
            ? cs.error
            : (verifiedAt == null ? cs.outline : cs.primary));
    final String label;
    final String tooltip;
    if (!server.isConfigured) {
      label = '未连接';
      tooltip = '尚未配置服务器地址';
    } else if (server.lastVerifyFailed == true) {
      label = '验证失败';
      tooltip = '最近一次连接验证失败，请点击「测试连接」重试';
    } else if (verifiedAt == null) {
      label = '未验证';
      tooltip = '已配置地址但尚未验证连通性，请点击「测试连接」';
    } else {
      final local = verifiedAt.toLocal().toString();
      final t = local.length >= 16 ? local.substring(11, 16) : local;
      label = '已验证 · $t';
      tooltip = '最近一次验证成功：$local';
    }    return Tooltip(
      message: tooltip,
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
        decoration: BoxDecoration(
          color: color.withValues(alpha: AppDataPalette.tintSubtle),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: _badgeDotSize,
            height: _badgeDotSize,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: AppSpacing.xs),
          Text(
            label,
            // v1.11.8 N-P3-6：textTheme 绕过改 AppText.bodySmall。
            style: AppText.bodySmall(context)
                .copyWith(fontWeight: FontWeight.w600, color: color),
          ),
        ],
      ),
      ),
    );
  }

  /// v1.11.2 改动一：作用域徽章（如「家庭共用」）。
  Widget _scopeBadge(String label) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Text(
        label,
        // v1.11.8 N-P3-6：textTheme 绕过改 AppText.bodySmall。
        style: AppText.bodySmall(context).copyWith(color: cs.onSurfaceVariant),
      ),
    );
  }

  /// v1.9.2 F7：通用 tile 图标淡色圆底（与属性/标签管理页同规格）。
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
          child: Icon(icon, size: AppIconSize.sm, color: Theme.of(context).colorScheme.outline),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.outline),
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
                          style: AppText.bodySmall(context).copyWith(
                                fontFamily: 'monospace',
                              ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Icon(Icons.copy_outlined,
                          size: AppIconSize.badge, color: Theme.of(context).colorScheme.outline),
                    ],
                  ),
                )
              else
                Text(
                  shown,
                  style: AppText.bodyMedium(context),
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
