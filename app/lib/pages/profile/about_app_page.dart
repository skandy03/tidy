import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:share_plus/share_plus.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_text.dart';
import '../../utils/app_info.dart';

class AboutAppPage extends StatefulWidget {
  const AboutAppPage({super.key});

  @override
  State<AboutAppPage> createState() => _AboutAppPageState();
}

class _AboutAppPageState extends State<AboutAppPage> {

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
              // 品牌底色版 logo（米色 #F3F4EF + 绿图案），与桌面图标/启动页一致；
              // 白底版 logo.png 在白卡片上显得"图标是白色的"
              child: Image.asset(
                'assets/logo_brand.png',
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