import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_text.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_icon_size.dart';

/// 服务器备份指引：告诉用户完整备份应该备份什么、怎么备份、怎么恢复。
/// 内容来自 docs/DEPLOY.md「备份与恢复」章节，纯静态展示，无网络请求。
/// 图形界面步骤按品牌分块（群晖 / 飞牛），命令行收进「高级」折叠区。
class BackupGuidePage extends StatelessWidget {
  const BackupGuidePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('服务器备份指引')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildIntro(context),
            const SizedBox(height: AppSpacing.lg),
            _buildChecklist(context),
            const SizedBox(height: AppSpacing.lg),
            _buildGuiCard(
              context,
              brand: '群晖 DSM',
              icon: Icons.storage_outlined,
              precheck: 'Container Manager → 容器 → 点开 tidy → 查看「卷」里挂载的宿主机路径，记下来。',
              steps: const [
                '停容器：Container Manager → 容器 → 选中 tidy → 操作 → 停止',
                '打包：File Station → 进入该目录的上级 → 选中 tidy 文件夹 → 右键「压缩」→ 格式选 .tar.gz（或 .zip）→ 确定',
                '异地保存：右键压缩包 →「下载」到电脑，或复制到外接硬盘 / 另一台 NAS',
                '重启：Container Manager → 选中 tidy → 启动',
              ],
              tip: '定时备份：Hyper Backup 新建任务，数据源选整个 tidy 目录，目标选外接存储 / 远程 NAS，设为每周执行。注意这是运行中备份，不如停容器后干净。',
            ),
            const SizedBox(height: AppSpacing.lg),
            _buildGuiCard(
              context,
              brand: '飞牛 OS',
              icon: Icons.cloud_outlined,
              precheck: 'Docker → 容器 → 点开 tidy → 查看「存储设置 / 卷挂载」的宿主机路径，记下来。',
              steps: const [
                '停容器：Docker → 容器 → 找到 tidy → 点「停止」',
                '打包：文件管理 → 进入该目录的上级 → 选中 tidy → 右键「压缩」→ 格式选 ZIP → 高级设置选「只打包不压缩」（照片已是 WebP/JPG，再压收益很小）→ 确定',
                '异地保存：右键压缩包 →「下载」到电脑，或复制到「外接存储」/「远程挂载」',
                '重启：Docker → 容器 → tidy → 点「启动」',
              ],
              tip: '定时备份：飞牛的 Btrfs 快照（存储管理 → 卷 → 快照）能防误删，但只在本地，不能替代异地备份。要严格一致地自动备份需配合 SSH 定时任务，见下方「高级」。',
            ),
            const SizedBox(height: AppSpacing.lg),
            _buildRestoreSteps(context),
            const SizedBox(height: AppSpacing.lg),
            _buildWarnings(context),
            const SizedBox(height: AppSpacing.lg),
            _buildAdvancedCli(context),
          ],
        ),
      ),
    );
  }

  Widget _buildIntro(BuildContext context) {
    // G1b：顶部说明扩为「三问速览」——备份什么 / 怎么备 / 怎么恢复，
    // 下方各卡片保留完整细节（WAL、绝对路径、.secret_key 等），顶部只做概括。
    return Card(
      color: Theme.of(context).colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '你的所有数据（包括照片）都存放在自托管服务器的「数据目录」里，'
              '而不是手机上。完整备份 = 打包整个数据目录；App 里的 JSON '
              '导出只含数据库内容，不是完整备份。',
              // 样板迁移：行高收口到 textTheme token，不再手写 height
              style: AppText.bodyMedium(context).copyWith(
                    color: Theme.of(context).colorScheme.onPrimaryContainer,
                  ),
            ),
            const SizedBox(height: AppSpacing.md),
            _quickSummaryRow(
              context,
              icon: Icons.inventory_2_outlined,
              label: '备份什么',
              // v1.13.15 M10：服务端 DATA_DIR/documents 存物品文档附件，旧清单漏列会丢附件
              text: 'tidy.db + .secret_key + images/ + documents/ 四样必备（medium/thumbs 可不备）',
            ),
            _quickSummaryRow(
              context,
              icon: Icons.backup_outlined,
              label: '怎么备',
              text: '先停容器再打包整个数据目录——图形界面步骤见下方群晖 / 飞牛两卡，SSH 用户直接用下方脚本',
            ),
            _quickSummaryRow(
              context,
              icon: Icons.restore_outlined,
              label: '怎么恢复',
              text: '备份包解压覆盖回数据目录 → 启动容器；迁移到新 NAS 只需拷贝整个目录',
            ),
            const SizedBox(height: AppSpacing.xs),
            // 样板迁移：warning 只做图标色，容器用 surfaceContainerLow 承托；
            // 同时验证 AppColors.of(context) 在主应用里确实注册可取。
            Row(
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: AppColors.of(context).warning,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    '完整备份需先停止容器，避免数据库处于写入状态',
                    style: AppText.bodySmall(context).copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// G1b 三问速览行：图标 + 标签 + 一句话概括
  Widget _quickSummaryRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String text,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: AppIconSize.sm, color: Theme.of(context).colorScheme.onPrimaryContainer),
          const SizedBox(width: AppSpacing.sm),
          Text(
            '$label：',
            style: AppText.bodySmall(context).copyWith(
              color: Theme.of(context).colorScheme.onPrimaryContainer,
              fontWeight: FontWeight.w600,
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: AppText.bodySmall(context).copyWith(
                color: Theme.of(context).colorScheme.onPrimaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChecklist(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('需要备份什么', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: AppSpacing.md),
            _row(context, 'tidy.db', 'SQLite 主库：家庭、物品、分类、用户、通知等全部数据', required: true),
            _row(context, '.secret_key', 'JWT 签名密钥：丢失后所有人需重新登录', required: true),
            _row(context, 'images/', '原图（照片本体）——必须备份', required: true),
            _row(context, 'medium/ thumbs/', '详情图与缩略图，可从原图自动重建，可不备份'),
            _row(context, 'tidy.db.pre-vN-*.bak', '迁移前自动备份，仅兜底，不能替代定期备份'),
            const SizedBox(height: AppSpacing.md),
            Text(
              '容器内路径是 /app/data，对应 NAS 上的挂载目录：群晖常见 /volume1/docker/tidy，'
              '飞牛常见 /vol1/1000/docker/tidy。请在 Docker 容器详情里核对实际路径，按自己的替换。',
              style: Theme.of(context).textTheme.bodySmall!,
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, String name, String desc,
      {bool required = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            required ? Icons.check_circle_outline : Icons.info_outline,
            size: AppIconSize.sm,
            color: required ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.outline,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: RichText(
              text: TextSpan(
                style: AppText.bodyMedium(context).copyWith(color: Theme.of(context).colorScheme.onSurface),
                children: [
                  TextSpan(
                    text: name,
                    // AppText 保留：等宽字体命令名，8 级 role 无此语义
                    style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w600),
                  ),
                  const TextSpan(text: '  '),
                  TextSpan(text: desc),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 图形界面备份卡片：按品牌给出「开始前 + 4 步 + 定时提示」。
  Widget _buildGuiCard(
    BuildContext context, {
    required String brand,
    required IconData icon,
    required String precheck,
    required List<String> steps,
    required String tip,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  '图形界面备份：$brand',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              precheck,
              style: Theme.of(context).textTheme.bodySmall!,
            ),
            const SizedBox(height: 10),
            for (var i = 0; i < steps.length; i++) ...[
              _step(context, i + 1, steps[i]),
            ],
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
              child: Text(
                tip,
                style: Theme.of(context).textTheme.bodySmall!,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _step(BuildContext context, int number, String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 11,
            backgroundColor: Theme.of(context).colorScheme.primaryContainer,
            child: Text(
              '$number',
              style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onPrimaryContainer),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodyMedium!,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRestoreSteps(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('恢复 / 迁移到新 NAS', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: AppSpacing.md),
            Text(
              '1. 在 Docker 界面停掉 tidy 容器。\n'
              '2. 把备份包解压回原来的数据目录，覆盖同名文件。\n'
              '3. 在 Docker 界面点「启动」（或按原来的 compose 配置重建容器）。\n\n'
              '数据在卷里，删掉容器本身不会丢数据；迁移到新机器只需拷贝整个目录。',
              style: Theme.of(context).textTheme.bodyMedium!,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWarnings(BuildContext context) {
    return Card(
      color: Theme.of(context).colorScheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.warning_amber_outlined,
                    color: Theme.of(context).colorScheme.error),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  '注意事项',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              '• 不要在容器运行时直接复制 tidy.db：数据库是 WAL 模式，运行中拷贝可能丢数据或损坏。\n'
              '• -v 挂载必须用绝对路径，且挂载到容器内 /app/data。挂错路径会导致数据写在容器里，重启即丢。\n'
              '• 迁移后若全员被踢下线，检查 .secret_key 是否一起恢复。',
              style: Theme.of(context).textTheme.bodyMedium!,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAdvancedCli(BuildContext context) {
    // G1c：命令按品牌拆两块，路径各自写死（与 checklist 卡口径一致），不再含糊替换
    const synologyCmd = 'docker stop tidy\n'
        'tar czf tidy-backup-\$(date +%F).tar.gz /volume1/docker/tidy\n'
        'docker start tidy';
    const fnosCmd = 'docker stop tidy\n'
        'tar czf tidy-backup-\$(date +%F).tar.gz /vol1/1000/docker/tidy\n'
        'docker start tidy';
    return Card(
      child: ExpansionTile(
        leading: const Icon(Icons.terminal_outlined),
        title: const Text('高级：命令行备份 / 定时脚本'),
        subtitle: const Text('适合已有 SSH 或想设置定时任务的用户'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          Text(
            '先停容器再打包，避免 SQLite 处于写入状态。按你的 NAS 品牌执行对应三条命令：',
            style: Theme.of(context).textTheme.bodyMedium!,
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            '群晖 DSM（数据目录 /volume1/docker/tidy）',
            style: AppText.titleSmall(context),
          ),
          const SizedBox(height: AppSpacing.sm),
          _CodeBlock(command: synologyCmd),
          const SizedBox(height: AppSpacing.md),
          Text(
            '飞牛 OS（数据目录 /vol1/1000/docker/tidy）',
            style: AppText.titleSmall(context),
          ),
          const SizedBox(height: AppSpacing.sm),
          _CodeBlock(command: fnosCmd),
          const SizedBox(height: AppSpacing.md),
          Text(
            // G1d：轮转口径对齐 v1.7.19 备份脚本的 KEEP=14，并补脚本指引
            '把生成的 tar.gz 复制到另一块硬盘或云端（别只留在 NAS 上）。'
            '定时任务建议每周执行一次，并保留最近 14 份轮转。\n\n'
            '项目已自带 scripts/backup.sh（停止 → 打包 → 启动 → 14 份轮转），'
            'SSH 用户一条脚本即可替代上面的三条命令。',
            style: Theme.of(context).textTheme.bodyMedium!,
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            'backup.sh 脚本用法',
            style: AppText.titleSmall(context),
          ),
          const SizedBox(height: AppSpacing.sm),
          _CodeBlock(
            command:
                'scp scripts/backup.sh user@nas:/volume1/docker/tidy/\n'
                '# 飞牛 OS 路径改为 /vol1/1000/docker/tidy/',
          ),
          const SizedBox(height: AppSpacing.sm),
          _CodeBlock(
            command:
                'chmod +x /volume1/docker/tidy/backup.sh\n'
                '/volume1/docker/tidy/backup.sh   # 首次手动跑一次验证',
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            '定时执行：群晖在「控制面板 → 任务计划 → 新增 → 计划的任务 → '
            '用户定义的脚本」填命令并设每周一次；飞牛 OS 用 SSH 执行 '
            'crontab -e 添加一行：',
            style: Theme.of(context).textTheme.bodyMedium!,
          ),
          const SizedBox(height: AppSpacing.sm),
          _CodeBlock(command: '0 3 * * 1 /volume1/docker/tidy/backup.sh'),
          const SizedBox(height: AppSpacing.md),
          Text(
            '脚本自动保留最近 14 份 tar.gz 轮转；异地备份仍需自行复制。',
            style: Theme.of(context).textTheme.bodyMedium!,
          ),
        ],
      ),
    );
  }
}

class _CodeBlock extends StatelessWidget {
  final String command;
  const _CodeBlock({required this.command});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.onSurface,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 48),
            child: SelectableText(
              command,
              style: AppText.bodySmall(context).copyWith(fontFamily: 'monospace', color: Theme.of(context).colorScheme.surface),
            ),
          ),
          Positioned(
            top: 0,
            right: 0,
            child: IconButton(
              icon: Icon(Icons.copy_outlined, size: AppIconSize.sm, color: Theme.of(context).colorScheme.onSurfaceVariant),
              tooltip: '复制命令',
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: command));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('命令已复制')),
                  );
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}
