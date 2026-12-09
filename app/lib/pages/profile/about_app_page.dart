import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:share_plus/share_plus.dart';
import '../../services/update_service.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_text.dart';
import '../../utils/app_info.dart';

class AboutAppPage extends StatefulWidget {
  const AboutAppPage({super.key});

  @override
  State<AboutAppPage> createState() => _AboutAppPageState();
}

class _AboutAppPageState extends State<AboutAppPage> {
  bool _isChecking = false;
  bool _hasUpdate = false;
  String? _latestVersion;

  @override
  void initState() {
    super.initState();
    // 读缓存结论（不打网络）：有已知新版时在入口上挂红点。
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
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            const SizedBox(height: 24),
            _buildAppInfo(context),
            const SizedBox(height: 24),
            _buildActionsSection(context),
          ],
        ),
      ),
    );
  }

  Widget _buildAppInfo(BuildContext context) {
    // P1-a 后卡片层级由全局 cardTheme 统一表达，本卡不再自带 shape/elevation。
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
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
            const SizedBox(height: 16),
            Text(
              '简物 Tidy',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: AppSpacing.xs),
            // P2-3：版本号升为次要信息层级，不再与正文同色同字重混排。
            Text(
              '版本 ${AppInfo.version}',
              style: AppText.bodySmall(context).copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              '万物至简，生活 Tidy。\n\n'
              '一款数据存于自家 NAS 的家庭物品收纳应用。\n\n'
              '支持AI录入、扫码录入、层级空间、过期提醒、数据统计、导入导出、数据备份、实时同步等功能。',
              textAlign: TextAlign.center,
              // V8：走 token 自带行高（bodyMedium 22/14），不再裸写 height。
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionsSection(BuildContext context) {
    return Card(
      child: Column(
        children: [
          // D 项：检查更新——自动检查发现新版时这里挂红点；
          // 手动点击不受 24h 缓存限制，直接打网络。
          ListTile(
            leading: const Icon(Icons.system_update_outlined),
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
                      color: Theme.of(context).colorScheme.primary,
                      shape: BoxShape.circle,
                    ),
                  )
                : const Icon(Icons.chevron_right_outlined),
            onTap: _isChecking ? null : _checkForUpdates,
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.code_outlined),
            title: const Text('开源代码'),
            subtitle: const Text('查看 GitHub 仓库'),
            trailing: const Icon(Icons.chevron_right_outlined),
            onTap: () => _launchUrl('https://github.com/skandy03/tidy'),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.share_outlined),
            title: const Text('分享应用'),
            subtitle: const Text('推荐给朋友'),
            trailing: const Icon(Icons.chevron_right_outlined),
            onTap: _shareApp,
          ),
        ],
      ),
    );
  }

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
          '更新前建议先在「备份与迁移」中导出数据备份。',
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

  Future<void> _launchUrl(String url) async {
    final Uri uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    }
  }

  Future<void> _shareApp() async {
    await SharePlus.instance.share(
      ShareParams(
        text: '万物至简，生活 Tidy —— 简物（Tidy），家庭物品收纳管理工具',
      ),
    );
  }
}