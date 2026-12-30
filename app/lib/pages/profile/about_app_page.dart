import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_text.dart';
import '../../theme/data_palette.dart';
import '../../utils/app_info.dart';
import '../../utils/external_link.dart';
import '../../services/update_service.dart';
import '../../theme/app_icon_size.dart';
import '../../widgets/brand_motif.dart';

class AboutAppPage extends StatefulWidget {
  const AboutAppPage({super.key});

  @override
  State<AboutAppPage> createState() => _AboutAppPageState();
}

class _AboutAppPageState extends State<AboutAppPage> {
  // v1.9.5 L4：恢复检查更新（仓库已 Public，匿名 releases API 200）
  bool _isChecking = false;
  bool _hasUpdate = false;
  String? _latestVersion;

  @override
  void initState() {
    super.initState();
    // 读缓存结论（不打网络）：有已知新版时在入口挂红点
    UpdateService.cachedHasUpdate().then((v) {
      if (mounted && v) setState(() => _hasUpdate = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('关于应用'),
      ),
      body: SingleChildScrollView(
        // v1.9.5 L2：裸 16/24 收敛为 AppSpacing token
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          children: [
            const SizedBox(height: AppSpacing.xl),
            _buildAppInfo(context),
            const SizedBox(height: AppSpacing.xl),
            _buildActionsSection(context),
          ],
        ),
      ),
    );
  }

  Widget _buildAppInfo(BuildContext context) {
    // P1-a 后卡片层级由全局 cardTheme 统一表达，本卡不再自带 shape/elevation。
    // v1.15.3 B2：关于页品牌母题淡水印（单色 primary、6% 不透明度，不压文字对比度）。
    return Stack(
      children: [
        Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.lg),
              // 按亮度切换 Logo 底色：浅色用品牌米底版（与桌面图标一致），
              // 深色用深底版（#1E221E + φ 色对图案）——固定米底版在深色下
              // 会露出 80dp 刺眼浅色方块（14.58:1）
              child: Image.asset(
                Theme.of(context).brightness == Brightness.dark
                    ? 'assets/logo_dark.png'
                    : 'assets/logo_brand.png',
                width: 80,
                height: 80,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              '简物 Tidy',
              style: AppText.titleLarge(context),
            ),
            const SizedBox(height: AppSpacing.xs),
            // P2-3：版本号升为次要信息层级，不再与正文同色同字重混排。
            Text(
              '版本 ${AppInfo.version}',
              style: AppText.bodySmall(context).copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            // v1.9.5 L1：文案按当前实际功能重写，三段分层（不堆一块 Text）
            Text(
              '万物至简，生活 Tidy。',
              textAlign: TextAlign.center,
              style: AppText.titleLarge(context),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              '一款数据存放在自己服务器（NAS）上的家庭物品收纳应用，全家共用一套物品库。',
              textAlign: TextAlign.center,
              style: AppText.bodyMedium(context),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '支持 AI 识图 / 聊天录入、扫码录入、空间层级管理、过期提醒、'
              '数据统计、家庭动态、数据备份与恢复、多设备实时同步。',
              textAlign: TextAlign.center,
              style: AppText.bodyMedium(context).copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          ],
        ),
        ),
        ),
        Positioned(
          right: AppSpacing.lg,
          bottom: AppSpacing.lg,
          child: IgnorePointer(
            child: Opacity(
              opacity: 0.06,
              child: BrandMotif(
                variant: BrandMotifVariant.jar,
                size: 96,
                color: Theme.of(context).colorScheme.primary,
                strokeWidth: 4.0,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildActionsSection(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Column(
        children: [
          // v1.9.5 L4：恢复「检查更新」（v1.7.19 因仓库私有移除，现已 Public）
          ListTile(
            leading: _tintedIcon(Icons.system_update_outlined, scheme.primary),
            title: const Text('检查更新'),
            subtitle: Text(
              _hasUpdate && _latestVersion != null
                  ? '发现新版本 $_latestVersion（当前 ${AppInfo.version}）'
                  : '当前版本 ${AppInfo.version}',
            ),
            trailing: _hasUpdate && !_isChecking
                ? Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      shape: BoxShape.circle,
                    ),
                  )
                : _isChecking
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.chevron_right_outlined),
            onTap: _isChecking ? null : _checkForUpdates,
          ),
          const Divider(),
          // v1.13.14 第 12 项：第三方许可清单入口（OFL 等随包分发的许可证可在应用内查看）
          ListTile(
            leading: _tintedIcon(Icons.article_outlined, scheme.primary),
            title: const Text('开源许可'),
            subtitle: const Text('查看随包分发的第三方许可证'),
            trailing: const Icon(Icons.chevron_right_outlined),
            onTap: () => showLicensePage(
              context: context,
              applicationName: '简物 Tidy',
              applicationVersion: AppInfo.version,
              applicationLegalese: 'AGPL-3.0',
            ),
          ),
          const Divider(),
          // v1.9.5 L2：淡色圆底图标（全库 v1.9.3 基准）
          ListTile(
            leading: _tintedIcon(Icons.code_outlined, scheme.primary),
            title: const Text('开源代码'),
            subtitle: const Text('查看 GitHub 仓库'),
            trailing: const Icon(Icons.chevron_right_outlined),
            onTap: () => _launchUrl('https://github.com/skandy03/tidy'),
          ),
          const Divider(),
          ListTile(
            leading: _tintedIcon(Icons.share_outlined, AppDataPalette.functionIcon['share']!),
            title: const Text('分享应用'),
            subtitle: const Text('推荐给朋友'),
            trailing: const Icon(Icons.chevron_right_outlined),
            onTap: _shareApp,
          ),
        ],
      ),
    );
  }

  /// v1.9.5 L2：淡色圆底图标（34dp 圆底 alpha 0.15，与「我的」页/备份页同款）
  Widget _tintedIcon(IconData icon, Color color) {
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Icon(icon, size: AppIconSize.md, color: color),
    );
  }

  /// v1.9.5 L4：手动检查更新（绕过 24h 缓存），只提示不下载
  Future<void> _checkForUpdates() async {
    setState(() => _isChecking = true);
    UpdateCheckResult r;
    try {
      r = await UpdateService.checkManual();
    } finally {
      if (mounted) setState(() => _isChecking = false);
    }
    if (!mounted) return;
    if (!r.ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('无法检查更新，请稍后再试')),
      );
      return;
    }
    setState(() {
      _hasUpdate = r.hasUpdate;
      _latestVersion = r.latestVersion;
    });
    if (!r.hasUpdate) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已是最新版本（${AppInfo.version}）')),
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('发现新版本 ${r.latestVersion}'),
        content: Text(
          '当前版本 ${AppInfo.version}。\n\n'
          '更新前建议先在「备份与恢复」中导出数据备份。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('稍后再说'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              _launchUrl('https://github.com/skandy03/tidy/releases/latest');
            },
            child: const Text('前往下载'),
          ),
        ],
      ),
    );
  }

  /// v1.13.13 第 5 项：统一走外链闸（协议白名单 + 公网禁明文）。
  Future<void> _launchUrl(String url) async {
    final reason = await openExternalUrl(url);
    if (reason != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(reason)));
    }
  }

  Future<void> _shareApp() async {
    await SharePlus.instance.share(
      ShareParams(
        text: '万物至简，生活 Tidy —— 简物（Tidy），数据存在自己服务器上的家庭物品收纳应用',
      ),
    );
  }
}