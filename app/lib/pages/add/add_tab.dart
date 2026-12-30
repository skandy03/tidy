import 'package:flutter/material.dart';

import 'package:provider/provider.dart';
import 'item_form_page.dart';
import 'barcode_scanner_page.dart';
import 'ai_vision_scan_page.dart';
import 'ai_chat_page.dart';
import 'order_import_page.dart';
import 'entry_mode.dart';
import 'entry_defaults_store.dart';
import '../../services/prefs_store.dart';
import '../home_page.dart';
import '../../providers/ai_provider.dart';
import '../../providers/house_provider.dart';
import '../../widgets/error_state_view.dart';
import '../profile/ai_settings_page.dart';
import '../../theme/app_text.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../../theme/data_palette.dart';
import '../../../theme/app_icon_size.dart';

/// v1.14.3 R25③：录入五入口图标块形状底纹（不靠颜色单打独斗）。
enum _EntryIconShape { circle, rounded, outlined }

class AddTab extends StatefulWidget {
  const AddTab({super.key});

  @override
  State<AddTab> createState() => _AddTabState();
}

class _AddTabState extends State<AddTab> {
  bool _isLoading = true;
  String? _error;
  String? _lastEntryMode; // v1.13.5：上次选择的录入方式（置顶）

  @override
  void initState() {
    super.initState();
    _ensureDataLoaded();
    PrefsStore().getLastEntryMode().then((mode) {
      if (mounted) setState(() => _lastEntryMode = mode);
    });
  }

  Future<void> _ensureDataLoaded() async {
    // 重试时重新显示转圈（initState 首调时 _isLoading 已是 true，不会误 setState）
    if (mounted && !_isLoading) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }
    try {
      await HomePage.initializeDataIfNeeded(context);
    } catch (e) {
      // 之前没有 try/catch/finally：网络失败后 _isLoading 永远是 true，
      // 这个 Tab 又在 IndexedStack 里常驻不会重建 → 永久转圈。
      if (mounted) {
        setState(() {
          _error = friendlyErrorDetail(e.toString());
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        body: Center(
          child: CircularProgressIndicator(),
        ),
      );
    }

    if (_error != null) {
      return Scaffold(
        body: SafeArea(
          child: ErrorStateView(
            message: '未能加载录入所需数据',
            detail: _error,
            onRetry: _ensureDataLoaded,
          ),
        ),
      );
    }

    // v6 5.4：查看角色只读——录入 Tab 不提供写入口（服务端仍裁决）
    if (!context.watch<HouseProvider>().canEdit) {
      final cs = Theme.of(context).colorScheme;
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.visibility_outlined, size: AppIconSize.placeholder, color: cs.outline),
              const SizedBox(height: AppSpacing.lg),
              Text('查看角色仅可浏览', style: AppText.titleLarge(context)),
              const SizedBox(height: AppSpacing.sm),
              Text(
                '录入、编辑与删除物品需要「成员」或「屋主」权限，\n请联系屋主调整角色。',
                textAlign: TextAlign.center,
                style: AppText.bodyMedium(context)
                    .copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
    }

    // G1：select 只订阅两个默认模型的有效配置（record 相等性比较），
    // AI 提供商其它字段（如模型列表增删）变化不再整页重建。
    // v1.9.5 K4/K5.1：本机优先、家庭回退；来源短标（本机/家庭/未配置）。
    final (visionConfigured, chatConfigured, visionSource, chatSource) =
        context.select<AiProviderProvider, (bool, bool, String, String)>((p) => (
              p.effectiveVisionConfigured,
              p.effectiveChatConfigured,
              p.visionSourceLabel,
              p.chatSourceLabel,
            ));

    // P2-4 录入页配色收敛：页内彩色种类 ≤3（契约 §0/P1）。
    // AI 两入口共用 tertiary，扫码用 primary，订单导入走 tertiary（AI 提取同源），
    // 手动录入走中性色，四个高饱和身份色（data_palette.entryMode）不再整屏并排。
    // E1 一屏收紧：五卡 ~582dp 一屏全见（原 xl 边距 + 40 留白下 ~778dp 必滚动）。
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            children: [
              const SizedBox(height: AppSpacing.lg),
              Text(
                '选择录入方式',
                style: AppText.titleLarge(context),
              ),
              const SizedBox(height: AppSpacing.xl - AppSpacing.xs),
              Expanded(
                child: ListView(
                  children: _buildEntryCards(
                    context, visionConfigured, chatConfigured, visionSource, chatSource,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// v1.13.5：按习惯排序 + 未配置 AI 降级
  /// 命中 _lastEntryMode 的卡置顶；未配置 AI 卡排到已配置卡之后。
  List<Widget> _buildEntryCards(
    BuildContext context,
    bool visionConfigured, bool chatConfigured,
    String visionSource, String chatSource,
  ) {
    final cs = Theme.of(context).colorScheme;
    final md = const SizedBox(height: AppSpacing.md);

    // 五张卡（带标识）
    final cards = <Map<String, dynamic>>[
      {'id': 'vision',
       'widget': _buildAIInputCard(
           Icons.camera_alt_outlined, 'AI识图录入',
           '拍照或从相册选图，AI自动识别物品信息', cs.tertiary,
           () => _navigateToAiVision(context),
           isConfigured: visionConfigured, sourceLabel: visionSource,
           shapeKind: _EntryIconShape.circle)},
      {'id': 'chat',
       'widget': _buildAIInputCard(
           Icons.message_outlined, 'AI聊天录入',
           '用自然语言描述，AI帮你整理录入', cs.tertiary,
           () => _navigateToAiChat(context),
           isConfigured: chatConfigured, sourceLabel: chatSource,
           shapeKind: _EntryIconShape.circle)},
      {'id': 'barcode',
       'widget': _buildInputCard(
           Icons.qr_code_scanner_outlined, '扫码录入',
           '扫商品条码自动填充，扫标签直达物品或空间', cs.primary,
           () => _navigateToScanner(context),
           shapeKind: _EntryIconShape.rounded)},
      {'id': 'order',
       'widget': _buildInputCard(
           Icons.receipt_long_outlined, '订单导入',
           '订单截图或导出文件，批量提取物品草稿', cs.tertiary,
           () => _navigateToOrderImport(context),
           shapeKind: _EntryIconShape.rounded)},
      {'id': 'manual',
       'widget': _buildInputCard(
           Icons.edit_note_outlined, '手动录入',
           '手动填写名称、分类、位置等信息', cs.onSurfaceVariant,
           () => _navigateToItemForm(context),
           shapeKind: _EntryIconShape.outlined)},
    ];

    // 未配置 AI 降级：vision/chat 未配置时排到已配置卡之后
    final aiUnconfigured = <Map<String, dynamic>>[];
    final configured = <Map<String, dynamic>>[];
    for (final c in cards) {
      final isAi = c['id'] == 'vision' || c['id'] == 'chat';
      final isCfg = !isAi || (c['id'] == 'vision' ? visionConfigured : chatConfigured);
      if (isAi && !isCfg) {
        aiUnconfigured.add(c);
      } else {
        configured.add(c);
      }
    }
    final ordered = [...configured, ...aiUnconfigured];

    // 置顶：命中 _lastEntryMode 的卡移到首位
    if (_lastEntryMode != null) {
      final idx = ordered.indexWhere((c) => c['id'] == _lastEntryMode);
      if (idx > 0) {
        final top = ordered.removeAt(idx);
        ordered.insert(0, top);
      }
    }

    // 拼接为 Widget 列表（卡片间 md 间隔）
    final widgets = <Widget>[];
    for (int i = 0; i < ordered.length; i++) {
      widgets.add(ordered[i]['widget'] as Widget);
      if (i < ordered.length - 1) widgets.add(md);
    }
    return widgets;
  }

  /// AI 卡与普通卡同一表面规格（surfaceContainerLow 底 + 身份色图标块），
  /// 不再用渐变白字（redesign-vision.md §1.5 / §3：禁手写渐变与 Colors.white）。
  /// [isConfigured] 为 false 时右上角显示「未配置」角标
  /// （warning 提示点 + bodySmall，ux-spec §6.1 P1-5），不再点击后才提示。
  /// v1.9.5 K5.1：配好时显示来源短标（本机/家庭），沿用 badge 规格、语义色。
  /// v1.11.8 N5：包 Semantics(button:true) 补可点语义。
  Widget _buildAIInputCard(
    IconData icon,
    String title,
    String description,
    Color accentColor,
    VoidCallback onTap, {
    required bool isConfigured,
    required String sourceLabel,
    _EntryIconShape shapeKind = _EntryIconShape.circle,
  }) {
    return Semantics(
      button: true,
      child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.all(Radius.circular(AppRadius.lg)),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.lg)),
          color: Theme.of(context).colorScheme.surface,
        ),
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Row(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: shapeKind == _EntryIconShape.outlined
                    ? null
                    : accentColor.withValues(alpha: AppDataPalette.functionIconTint), // alpha: 分类动态色淡填充
                borderRadius: BorderRadius.all(Radius.circular(
                  shapeKind == _EntryIconShape.circle ? AppRadius.pill : AppRadius.md,
                )),
                border: shapeKind == _EntryIconShape.outlined
                    ? Border.all(color: accentColor, width: 1)
                    : null,
              ),
              child: Icon(icon, size: AppIconSize.action, color: accentColor),
            ),
            const SizedBox(width: AppSpacing.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // v1.13.3：来源角标移入标题行，与右侧箭头水平分离，不再绝对定位遮挡箭头；
                  // 标题补 ellipsis，防小屏/系统大字时与角标挤压。
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.titleMedium(context),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      isConfigured
                          ? _buildSourceBadge(sourceLabel)
                          : _buildUnconfiguredBadge(),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    description,
                    style: AppText.bodyMedium(context).copyWith(
                        color: Theme.of(context)
                            .colorScheme
                            .onSurfaceVariant),
                  ),
                ],
              ),
            ),
            Icon(Icons.arrow_forward_ios_outlined,
                color: Theme.of(context).colorScheme.onSurfaceVariant),
          ],
        ),
      ),
      ),
    );
  }

  /// v1.9.5 K5.1：AI 来源短标（本机/家庭）——tertiary 语义色淡底 + 小圆点。
  Widget _buildSourceBadge(String label) {
    final color = Theme.of(context).colorScheme.tertiary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: AppDataPalette.tintSoft),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: AppSpacing.xs),
          Text(label, style: AppText.bodySmall(context).copyWith(color: color)),
        ],
      ),
    );
  }

  /// 「未配置」角标：warning 提示点 + bodySmall（P1-5）。
  Widget _buildUnconfiguredBadge() {
    final warning = AppColors.of(context).warning;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 3),
      decoration: BoxDecoration(
        color: warning.withValues(alpha: AppDataPalette.tintSoft), // alpha: 动态警示色淡填充
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: warning, shape: BoxShape.circle),
          ),
          const SizedBox(width: AppSpacing.xs),
          Text(
            '未配置',
            style: AppText.bodySmall(context).copyWith(color: warning),
          ),
        ],
      ),
    );
  }

  /// v1.11.8 N5：包 Semantics(button:true) 补可点语义。
  Widget _buildInputCard(
    IconData icon,
    String title,
    String description,
    Color iconColor,
    VoidCallback onTap, {
    _EntryIconShape shapeKind = _EntryIconShape.rounded,
  }) {
    return Semantics(
      button: true,
      child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.all(Radius.circular(AppRadius.lg)),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.lg)),
          color: Theme.of(context).colorScheme.surface,
        ),
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Row(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: shapeKind == _EntryIconShape.outlined
                    ? null
                    : iconColor.withValues(alpha: AppDataPalette.functionIconTint), // alpha: 动态色淡填充
                borderRadius: BorderRadius.all(Radius.circular(
                  shapeKind == _EntryIconShape.circle ? AppRadius.pill : AppRadius.md,
                )),
                border: shapeKind == _EntryIconShape.outlined
                    ? Border.all(color: iconColor, width: 1)
                    : null,
              ),
              child: Icon(icon, size: AppIconSize.action, color: iconColor),
            ),
            const SizedBox(width: AppSpacing.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppText.titleMedium(context),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    description,
                    style: AppText.bodyMedium(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            Icon(Icons.arrow_forward_ios_outlined, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ],
        ),
      ),
      ),
    );
  }

  /// 订单导入（v1.7.15 E1/E2）：双通道入口页，
  /// AI 识图卡同样的 tertiary 身份色，无需前置模型配置拦截——
  /// 配置检查放在通道内（E3/E4）而不是入口上。
  void _navigateToOrderImport(BuildContext context) {
    // v1.14.2 A8：仅点开入口不再改写「上次录入方式」，由真正入库成功后写入
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const OrderImportPage(),
      ),
    );
  }

  Future<void> _navigateToItemForm(BuildContext context) async {
    EntryDefaultsStore.instance.beginBatch();
    PrefsStore().setLastEntryMode('manual');
    setState(() => _lastEntryMode = 'manual');
    await Navigator.push<ContinueSignal>(
      context,
      MaterialPageRoute(
        builder: (context) =>
            const ItemFormPage(entryMode: EntryMode.manual),
      ),
    );
  }

  /// 扫码录入：可重入循环。
  ///
  /// 表单「保存继续」pop 出 [ContinueSignal.next] 时，这里重新打开相机扫下一件，
  /// 而不是退回手动录入表单——这是连续录入效率的关键。
  /// 栈顺序：AddTab → Scanner → pop(result) → AddTab → Form → pop(next) → AddTab → 下一轮。
  Future<void> _navigateToScanner(BuildContext context) async {
    // 图书查询已并入主服务（只需登录），这里不再前置拦截；
    // 非图书条码的商品 API 门禁由扫码页内部处理。
    // 每次进入扫码录入即新的一批：清掉上一批的沿用值，避免串批。
    EntryDefaultsStore.instance.beginBatch();
    PrefsStore().setLastEntryMode('barcode');
    setState(() => _lastEntryMode = 'barcode');
    // 连续录入保存提示（P1-6）：SnackBar 会浮在相机取景上，
    // 改为在下一轮相机页顶部展示页内提示条（2.5s 自动消失）。
    String? savedHint;
    while (true) {
      if (!context.mounted) break;
      final result = await Navigator.push<BarcodeScanResult>(
        context,
        MaterialPageRoute(
          builder: (context) => BarcodeScannerPage(successHint: savedHint),
        ),
      );
      savedHint = null;
      if (!context.mounted) break;
      if (result == null) break;

      final signal = await Navigator.push<ContinueSignal>(
        context,
        MaterialPageRoute(
          builder: (context) => ItemFormPage(
            entryMode: EntryMode.barcode,
            barcodeResult: result,
          ),
        ),
      );
      if (!context.mounted) break;
      if (signal != ContinueSignal.next) break;
      savedHint = EntryDefaultsStore.instance.lastSavedHint;
      EntryDefaultsStore.instance.lastSavedHint = null;
    }
  }

  void _navigateToAiVision(BuildContext context) {
    final aiProvider = context.read<AiProviderProvider>();
    // v1.9.5 K4：本机优先、家庭回退——有效模型 ID 为空才拦
    if (aiProvider.effectiveVisionModelId.isEmpty) {
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: const Text('请先在"我的 → AI设置"中配置默认识图模型'),
            duration: const Duration(seconds: 4),
            action: SnackBarAction(
              label: '去设置',
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const AiSettingsPage(),
                  ),
                );
              },
            ),
          ),
        );
      return;
    }

    EntryDefaultsStore.instance.beginBatch();
    PrefsStore().setLastEntryMode('vision');
    setState(() => _lastEntryMode = 'vision');
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const AiVisionScanPage(),
      ),
    );
  }

  void _navigateToAiChat(BuildContext context) {
    final aiProvider = context.read<AiProviderProvider>();
    // v1.9.5 K4：本机优先、家庭回退——有效模型 ID 为空才拦
    if (aiProvider.effectiveChatModelId.isEmpty) {
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: const Text('请先在"我的 → AI设置"中配置默认聊天模型'),
            duration: const Duration(seconds: 4),
            action: SnackBarAction(
              label: '去设置',
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const AiSettingsPage(),
                  ),
                );
              },
            ),
          ),
        );
      return;
    }

    EntryDefaultsStore.instance.beginBatch();
    PrefsStore().setLastEntryMode('chat');
    setState(() => _lastEntryMode = 'chat');
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const AiChatPage(),
      ),
    );
  }
}
