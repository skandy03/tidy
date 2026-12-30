import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import 'package:provider/provider.dart';
import '../../utils/external_link.dart';
import '../../providers/settings_provider.dart';
import '../../services/barcode_service.dart';
import '../../services/barcode_cache.dart';
import '../../theme/app_text.dart';
import '../../widgets/app_section_title.dart';
import '../../widgets/family_barcode_card.dart';
import '../../widgets/unsaved_guard.dart';
import '../../theme/app_spacing.dart';
import '../../../theme/data_palette.dart';
import '../../theme/app_icon_size.dart';
import '../../widgets/filter_chip.dart';

class BarcodeSettingsPage extends StatefulWidget {
  const BarcodeSettingsPage({super.key});

  @override
  State<BarcodeSettingsPage> createState() => _BarcodeSettingsPageState();
}

class _BarcodeSettingsPageState extends State<BarcodeSettingsPage>
    with UnsavedGuard<BarcodeSettingsPage> {
  final _apiKeyController = TextEditingController();
  bool _obscureApiKey = true;
  bool _obscureAppSecret = true;
  final _rollapiAppIdController = TextEditingController();
  final _rollapiAppSecretController = TextEditingController();
  final _testBarcodeController = TextEditingController(text: '6921168509256');
  bool _isTesting = false;
  String? _testResult;
  // v1.11.4 G：全链路诊断结果（逐行）。null = 尚未诊断。
  List<BarcodeDiagnosticEntry>? _diagnostic;
  // v1.11.4 C 批：Key 卡的配置对象——'primary' 主源 / 'backup' 备用源。
  // 页面态不落盘：每次进入页面从主源开始编辑，避免「改了备用源的 Key 却写进主源」。
  String _keyTarget = 'primary';

  bool get _targetIsBackup => _keyTarget == 'backup';

  // v1.15.0 A2：本页自身的 Key / 开关改动都是即时落盘（无「保存」按钮），
  // 真正的未保存状态来自区块 FamilyBarcodeCard —— 由参与者登记，这里恒为空快照。
  @override
  String unsavedSignature() => '';

  /// v1.11.4 C 批：当前配置对象对应的 provider 取值（主源或备用源）。
  String _targetProvider(SettingsProvider sp) =>
      _targetIsBackup ? sp.barcodeBackupProvider : sp.barcodeApiProvider;

  void _setTargetProvider(SettingsProvider sp, String provider) {
    if (_targetIsBackup) {
      sp.setBarcodeBackupProvider(provider);
    } else {
      sp.setBarcodeApiProvider(provider);
    }
  }

  /// v1.11.4 C 批：切换配置对象——先把当前编辑槽的 Key 落盘，再载入新槽内容。
  /// 落盘经 [SettingsProvider.setBarcodeApiKey] 触发 notifyListeners，无需再显式通知。
  void _switchKeyTarget(SettingsProvider sp, String target) {
    _saveCurrentKey(sp);
    setState(() {
      _keyTarget = target;
      _testResult = null;
      _diagnostic = null;
    });
    _loadProviderKey(sp, _targetProvider(sp));
  }

  /// v1.11.4 C 批：Key 卡配置对象切换控件（主源 / 备用源）。
  Widget _buildKeyTargetSwitcher(SettingsProvider settingsProvider) {
    return SegmentedButton<String>(
      segments: const [
        ButtonSegment(value: 'primary', label: Text('主源')),
        ButtonSegment(value: 'backup', label: Text('备用源')),
      ],
      selected: {_keyTarget},
      onSelectionChanged: (value) {
        if (value.isEmpty) return;
        final target = value.first;
        if (target == _keyTarget) return;
        _switchKeyTarget(settingsProvider, target);
      },
    );
  }

  @override
  void initState() {
    super.initState();
    final provider = context.read<SettingsProvider>();
    final currentProvider = provider.barcodeApiProvider;
    if (currentProvider == 'rollapi') {
      _loadRollapiKeys(provider.getBarcodeApiKey('rollapi'));
    } else {
      _apiKeyController.text = provider.getBarcodeApiKey(currentProvider);
    }
  }

  void _loadRollapiKeys(String combinedKey) {
    if (combinedKey.contains(',')) {
      final parts = combinedKey.split(',');
      _rollapiAppIdController.text = parts[0].trim();
      _rollapiAppSecretController.text = parts[1].trim();
    }
  }

  String _getRollapiCombinedKey() {
    return '${_rollapiAppIdController.text.trim()},${_rollapiAppSecretController.text.trim()}';
  }

  @override
  void dispose() {
    _apiKeyController.dispose();
    _rollapiAppIdController.dispose();
    _rollapiAppSecretController.dispose();
    _testBarcodeController.dispose();
    super.dispose();
  }

  /// v1.13.13 第 5 项：统一走外链闸（协议白名单 + 公网禁明文）。
  Future<void> _launchUrl(String url) async {
    final reason = await openExternalUrl(url);
    if (reason != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(reason)));
    }
  }

  /// v1.11.4 G：全链路诊断——依次独立执行四级（主源 / 备用源 / OFF 四库 / UPCitemdb），
  /// **不受真实扫码链「命中即停」限制**；任一级异常只记本行失败，不中断其余级。
  /// 仅自检：不写扫码缓存、不改真实扫码 source 角标。
  Future<void> _testApi(SettingsProvider settingsProvider) async {
    final barcode = _testBarcodeController.text.trim();
    if (barcode.isEmpty) {
      setState(() {
        _testResult = '请输入测试条码';
        _diagnostic = null;
      });
      return;
    }

    // v1.14.0 F2-B1.1：诊断对准当前正在编辑的配置槽（主源 / 备用源），
    // 避免编辑备用源时仍用主源 provider 配备用源 Key 造成误判
    final currentProvider = _targetProvider(settingsProvider);
    final currentKey = currentProvider == 'rollapi'
        ? _getRollapiCombinedKey()
        : _apiKeyController.text.trim();
    final backupProvider = settingsProvider.barcodeBackupProvider;
    final backupKey = settingsProvider.getBarcodeApiKey(backupProvider);

    if (currentProvider == 'none') {
      setState(() {
        _testResult = '未启用备用源，无需诊断';
        _diagnostic = null;
      });
      return;
    }

    if (currentProvider == 'apibyte' && currentKey.isEmpty) {
      setState(() {
        _testResult = 'apibyte 需要 API Key';
        _diagnostic = null;
      });
      return;
    }

    if (currentProvider == 'rollapi') {
      if (_rollapiAppIdController.text.trim().isEmpty ||
          _rollapiAppSecretController.text.trim().isEmpty) {
        setState(() {
          _testResult = 'rollapi 需要 App ID 和 App Secret';
          _diagnostic = null;
        });
        return;
      }
    }

    setState(() {
      _isTesting = true;
      _testResult = null;
      _diagnostic = null;
    });

    try {
      final entries = await BarcodeService.diagnoseBarcode(
        barcode: barcode,
        provider: currentProvider,
        backupProvider: backupProvider,
        apiKey: currentKey,
        backupApiKey: backupKey,
        intlMasterEnabled: settingsProvider.barcodeIntlMasterEnabled,
        intlEnabled: settingsProvider.barcodeIntlFallbackEnabled,
        upcEnabled: settingsProvider.barcodeUpcitemdbEnabled,
      );
      if (mounted) {
        setState(() {
          _isTesting = false;
          _diagnostic = entries;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isTesting = false;
          _diagnostic = null;
          _testResult = '诊断失败：请检查网络与 API 配置';
        });
        debugPrint('条码诊断失败: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // v1.15.0 A2：家庭扫码源卡有未保存修改时，返回前弹确认
    return guardPop(
      child: Scaffold(
      appBar: AppBar(
        // v1.11.3 F2：图书扫码拆为独立页（BookBarcodeSettingsPage）。
        title: const Text('商品扫码设置'),
      ),
      body: Consumer<SettingsProvider>(
        builder: (context, settingsProvider, _) {
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            children: [
              // v1.12.0 C3：扫码双路开关 + 家庭公用扫码源（屋主可写、成员只读）
              const FamilyBarcodeCard(),
              const SizedBox(height: AppSpacing.xl),
              // v1.11.5 B2 批：配置对象切换器（主源 / 备用源）提到页面最上方，
              // 作为页面级作用域选择器——进页先看到「主源 / 备用源」，再看到配置区块。
              // 不放水平 padding（ListView 自带 EdgeInsets.all(lg)，避免 32dp 双倍缩进）；
              // 仅下方加 sm 作与段头的垂直间距。
              _buildKeyTargetSwitcher(settingsProvider),
              const SizedBox(height: AppSpacing.sm),
              // v1.11.4 C 批：区块标题随配置对象切换（主源 / 备用源）
              AppSectionTitle(_targetIsBackup ? '备用源配置' : '主源配置'),
              _buildProviderCard(settingsProvider),
              // v1.11.6 批次一 · 改动 2：两卡间距 lg → sm，视觉收拢（不做成一张大卡）。
              const SizedBox(height: AppSpacing.sm),
              _buildApiKeyCard(settingsProvider),
              const SizedBox(height: AppSpacing.xl),
              // v1.11.3：三级链的后备开关集中一卡——备用源 / 国际源四库 / UPCitemdb /
              // 缓存清理。本机只走单线路，命中即停不合并。
              const AppSectionTitle('回落与补充查询'),
              _buildFallbackCard(settingsProvider),
              const SizedBox(height: AppSpacing.xl),
              const AppSectionTitle('全链路诊断'),
              _buildTestCard(settingsProvider),
            ],
          );
        },
      ),
      ),
    );
  }

  /// v1.7.19 P2：区块标题（titleMedium，与备份页/系统设置页同款视觉）。
  /// v1.7.20 P8a：「选择服务商」与「服务商信息」合并一卡（两块强绑定——
  /// 选完服务商紧接着看申请地址与额度；换服务商下方密钥/信息联动不变）。
  Widget _buildProviderCard(SettingsProvider settingsProvider) {
    final provider = _targetProvider(settingsProvider);
    final providerInfo = _getProviderInfo(provider);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildCardHeader(context, Icons.api_outlined, 'API 提供商'),
            const SizedBox(height: AppSpacing.md),
            DropdownButtonFormField<String>(
              value: provider,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                contentPadding: EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
              ),
              items: _targetIsBackup
                  ? const [
                      DropdownMenuItem(value: 'none', child: Text('不启用备用源')),
                      DropdownMenuItem(value: 'apizero', child: Text('apizero')),
                      DropdownMenuItem(value: 'apizero-pro', child: Text('apizero-pro')),
                      DropdownMenuItem(value: 'apibyte', child: Text('apibyte')),
                      DropdownMenuItem(value: 'rollapi', child: Text('rollapi')),
                    ]
                  : const [
                      DropdownMenuItem(value: 'apizero', child: Text('apizero')),
                      DropdownMenuItem(value: 'apizero-pro', child: Text('apizero-pro')),
                      DropdownMenuItem(value: 'apibyte', child: Text('apibyte')),
                      DropdownMenuItem(value: 'rollapi', child: Text('rollapi')),
                    ],
              onChanged: (value) {
                if (value == null) return;
                _saveCurrentKey(settingsProvider);
                _setTargetProvider(settingsProvider, value);
                _loadProviderKey(settingsProvider, value);
                setState(() {
                  _testResult = null;
                  _diagnostic = null;
                });
              },
            ),
            const SizedBox(height: AppSpacing.lg),
            _buildCardHeader(context, Icons.info_outline, '${providerInfo['name']} 详情'),
            const SizedBox(height: AppSpacing.md),
            _buildInfoRow('接口地址', providerInfo['url']!),
            const SizedBox(height: AppSpacing.sm),
            _buildInfoRow('免费额度', providerInfo['quota']!),
            const SizedBox(height: AppSpacing.sm),
            _buildInfoRow('API Key', providerInfo['keyRequired']!),
            const SizedBox(height: AppSpacing.sm),
            _buildInfoRow('数据源', providerInfo['source']!),
            const SizedBox(height: AppSpacing.sm),
            _buildInfoRow('返回数据', providerInfo['returns']!),
            const SizedBox(height: AppSpacing.sm),
            _buildInfoRow('支持条码', providerInfo['barcode']!),
            const SizedBox(height: AppSpacing.md),
            _buildApplyUrlRow(_targetProvider(settingsProvider)),
          ],
        ),
      ),
    );
  }

  /// v1.11.5 B2 批：统一卡头范式——34px 淡色圆底图标 chip + titleMedium 标题 +
  /// 可选 bodySmall 副标题 + 可选尾部徽章（trailing）。与「我的页」_buildSectionHeader /
  /// 家庭卡 _tintedIcon 同款规格。纯展示，零逻辑变更。
  Widget _buildCardHeader(
    BuildContext context,
    IconData icon,
    String title, {
    Color? iconColor,
    String? subtitle,
    List<Widget>? trailing,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          child: Icon(icon, size: AppIconSize.md, color: iconColor ?? scheme.primary),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // v1.11.8 N-P3-1/N-P3-6：textTheme 绕过改 AppText.titleMedium。
              Text(title, style: AppText.titleMedium(context)),
              if (subtitle != null) ...[
                // v1.11.8 N-P3-1：2dp 硬编码→AppSpacing.xs。
                const SizedBox(height: AppSpacing.xs),
                Text(
                  subtitle,
                  style: AppText.bodySmall(context)
                      .copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: AppSpacing.sm),
          ...trailing,
        ],
      ],
    );
  }

  void _saveCurrentKey(SettingsProvider settingsProvider) {
    final currentProvider = _targetProvider(settingsProvider);
    if (currentProvider == 'rollapi') {
      settingsProvider.setBarcodeApiKey(currentProvider, _getRollapiCombinedKey());
    } else {
      settingsProvider.setBarcodeApiKey(currentProvider, _apiKeyController.text.trim());
    }
  }

  void _loadProviderKey(SettingsProvider settingsProvider, String provider) {
    final key = settingsProvider.getBarcodeApiKey(provider);
    if (provider == 'rollapi') {
      _apiKeyController.clear();
      _loadRollapiKeys(key);
    } else {
      _apiKeyController.text = key;
      _rollapiAppIdController.clear();
      _rollapiAppSecretController.clear();
    }
  }

  Widget _buildApplyUrlRow(String provider) {
    final applyUrl = _getApplyUrl(provider);
    if (applyUrl == null) return const SizedBox.shrink();

    return InkWell(
      onTap: () => _launchUrl(applyUrl),
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 10),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.3), // alpha: 徽标浅底（设计值）
          borderRadius: BorderRadius.circular(AppRadius.sm),
          border: Border.all(
            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.3), // alpha: 徽标描边（设计值）
          ),
        ),
        child: Row(
          children: [
            Icon(
              Icons.open_in_new_outlined,
              size: AppIconSize.sm,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                '前往申请 API Key',
                style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w500),
              ),
            ),
            Icon(
              Icons.arrow_forward_ios_outlined,
              size: AppIconSize.badge,
              color: Theme.of(context).colorScheme.primary,
            ),
          ],
        ),
      ),
    );
  }

  String? _getApplyUrl(String provider) {
    switch (provider) {
      case 'apizero':
        return 'https://apizero.cn/marketplace/barcode-lookup';
      case 'apizero-pro':
        return 'https://apizero.cn/marketplace/barcode-gs1';
      case 'apibyte':
        return 'https://apibyte.cn/marketplace/barcode';
      case 'rollapi':
        return 'https://www.mxnzp.com?ic=WTBYLO';
      default:
        return null;
    }
  }

  Map<String, String> _getProviderInfo(String provider) {
    switch (provider) {
      // v1.11.4 C 批：备用源为「不启用」时单独说明（配置对象切到备用源才会出现）
      case 'none':
        return {
          'name': '不启用备用源',
          'url': '—',
          'quota': '不发起备用源查询',
          'keyRequired': '不适用',
          'source': '仅主源查询',
          'returns': '—',
          'barcode': '—',
        };
      case 'apizero':
        return {
          'name': 'apizero',
          'url': 'https://v1.apizero.cn/api/barcode-lookup',
          'quota': '无 Key：每日 20 次 · QPS 1\n有 Key：每日 200 次 · QPS 2',
          'keyRequired': '可选（无 Key 也可使用）',
          'source': '聚合数据源，覆盖国内日常消费品',
          'returns': '名称/品牌/厂商/规格/价格/分类/描述/图片',
          'barcode': 'EAN-13、UPC-A、EAN-8、UPC-E',
        };
      case 'apizero-pro':
        return {
          'name': 'apizero-pro',
          'url': 'https://v1.apizero.cn/api/barcode-gs1',
          'quota': '每日 20 次 · QPS 1（匿名/登录相同）',
          'keyRequired': '可选（无 Key 也可使用）',
          'source': 'GS1 中国官方数据库，权威可追溯',
          'returns': '同 apizero，多了 images 图片列表（取第一张）、feature 特征',
          'barcode': 'EAN-13、GTIN-14、EAN-8 等',
        };
      case 'apibyte':
        return {
          'name': 'apibyte',
          'url': 'https://apione.apibyte.cn/api/barcode',
          'quota': '需 Key：每日 100 次 · QPS 5',
          'keyRequired': '必填',
          'source': '聚合数据源',
          'returns': '名称(goods_name)/品牌/厂商(company)/规格/价格/分类/描述/图片',
          'barcode': 'EAN-13、UPC-A、EAN-8、UPC-E',
        };
      case 'rollapi':
        return {
          'name': 'rollapi',
          'url': 'https://www.mxnzp.com/api/barcode/goods/details',
          'quota': '需 Key：每日 1000 次 · QPS 1',
          'keyRequired': '必填（App ID + App Secret）',
          'source': '聚合数据源',
          'returns': '只有名称/品牌/供应商/规格/价格，没有分类、描述、图片',
          'barcode': 'EAN-13、EAN-8、UPC-A 等',
        };
      default:
        return {
          'name': 'apizero',
          'url': 'https://v1.apizero.cn/api/barcode-lookup',
          'quota': '无 Key：每日 20 次 · QPS 1\n有 Key：每日 200 次 · QPS 2',
          'keyRequired': '可选（无 Key 也可使用）',
          'source': '聚合数据源，覆盖国内日常消费品',
          'returns': '名称/品牌/厂商/规格/价格/分类/描述/图片',
          'barcode': 'EAN-13、UPC-A、EAN-8、UPC-E',
        };
    }
  }

  Widget _buildInfoRow(String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 72,
          child: Text(
            label,
            style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: AppText.bodySmall(context),
          ),
        ),
      ],
    );
  }

  Widget _buildApiKeyCard(SettingsProvider settingsProvider) {
    final provider = _targetProvider(settingsProvider);
    // v1.11.4 C 批：用 isBarcodeKeyReady 统一推导「是否必填 Key」——
    // 空 Key 下源就绪（apizero/apizero-pro）→ 可选；否则必填。
    final isKeyRequired = provider != 'none' &&
        !SettingsProvider.isBarcodeKeyReady(provider, '');

    // v1.11.4 C 批：备用源为「不启用」时无配置对象可编辑
    if (provider == 'none') {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // v1.11.5 B2 批：切换器已上提到页面顶部，此处仅留说明；
              // 卡头与其他 Key 卡同款（不启用态无必填徽章）。
              _buildCardHeader(context, Icons.key_outlined, 'API Key'),
              const SizedBox(height: AppSpacing.md),
              Text(
                '备用源已设为「不启用」，无需填写 Key；在上方将其切换为具体提供商后可编辑其 Key。',
                style: AppText.bodySmall(context)
                    .copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
    }

    if (provider == 'rollapi') {
      return _buildRollapiKeyCard(settingsProvider);
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // v1.11.6 批次一 · 改动 2：API Key 卡头从 chip 卡头降为卡内小节标题
            // （视觉上像第一张卡的延续），必填徽章原样保留（Row + Spacer 布局）。
            // 注意：与 family 三区块同款，有意用 titleSmall 档（分组小节标题弱一档，
            // 不是遗漏），v1.11.7 起走 AppText.titleSmall 门面。
            Row(
              children: [
                Text('API Key', style: AppText.titleSmall(context)),
                const Spacer(),
                if (isKeyRequired)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(AppRadius.xs),
                    ),
                    child: Text(
                      '必填',
                      style: AppText.labelSmall(context).copyWith(color: Theme.of(context).colorScheme.onErrorContainer),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _apiKeyController,
              obscureText: _obscureApiKey,
              decoration: InputDecoration(
                hintText: isKeyRequired ? '输入 API Key' : '输入 API Key（可选，不填则按 IP 限制）',
                border: const OutlineInputBorder(),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: '显示或隐藏 API Key',
                      icon: Icon(_obscureApiKey ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: AppIconSize.md),
                      onPressed: () => setState(() => _obscureApiKey = !_obscureApiKey),
                    ),
                    if (_apiKeyController.text.isNotEmpty)
                      IconButton(
                        tooltip: '清空 API Key',
                        icon: const Icon(Icons.clear_outlined, size: AppIconSize.md),
                        onPressed: () {
                          _apiKeyController.clear();
                          settingsProvider.setBarcodeApiKey(_targetProvider(settingsProvider), '');
                          setState(() {});
                        },
                      ),
                  ],
                ),
              ),
              onChanged: (value) {
                settingsProvider.setBarcodeApiKey(_targetProvider(settingsProvider), value);
                setState(() {});
              },
            ),
            // v1.11.6 批次一 · 改动 2：额度说明删除——详情卡「免费额度」行（:281）
            // 已含完整额度（无 Key 20 次 / 有 Key 200 次），此处不再说两遍。
          ],
        ),
      ),
    );
  }

  Widget _buildRollapiKeyCard(SettingsProvider settingsProvider) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // v1.11.5 B2 批：统一卡头范式；必填徽章经 trailing 承接（rollapi 恒必填）。
            // 切换器已上提到页面顶部，此处不再内联。
            _buildCardHeader(
              context,
              Icons.key_outlined,
              'API 凭证',
              trailing: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(AppRadius.xs),
                  ),
                  child: Text(
                    '必填',
                    style: AppText.labelSmall(context).copyWith(color: Theme.of(context).colorScheme.onErrorContainer),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _rollapiAppIdController,
              decoration: InputDecoration(
                hintText: '输入 App ID',
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.badge_outlined, size: AppIconSize.md),
                suffixIcon: _rollapiAppIdController.text.isNotEmpty
                    ? IconButton(
                      tooltip: '清空 App ID',
                        icon: const Icon(Icons.clear_outlined, size: AppIconSize.md),
                        onPressed: () {
                          _rollapiAppIdController.clear();
                          settingsProvider.setBarcodeApiKey(_targetProvider(settingsProvider), _getRollapiCombinedKey());
                          setState(() {});
                        },
                      )
                    : null,
              ),
              onChanged: (value) {
                settingsProvider.setBarcodeApiKey(_targetProvider(settingsProvider), _getRollapiCombinedKey());
                setState(() {});
              },
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _rollapiAppSecretController,
              obscureText: _obscureAppSecret,
              decoration: InputDecoration(
                hintText: '输入 App Secret',
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.lock_outlined, size: AppIconSize.md),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: '显示或隐藏 App Secret',
                      icon: Icon(_obscureAppSecret ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: AppIconSize.md),
                      onPressed: () => setState(() => _obscureAppSecret = !_obscureAppSecret),
                    ),
                    if (_rollapiAppSecretController.text.isNotEmpty)
                      IconButton(
                        tooltip: '清空 App Secret',
                        icon: const Icon(Icons.clear_outlined, size: AppIconSize.md),
                        onPressed: () {
                          _rollapiAppSecretController.clear();
                          settingsProvider.setBarcodeApiKey(_targetProvider(settingsProvider), _getRollapiCombinedKey());
                          setState(() {});
                        },
                      ),
                  ],
                ),
              ),
              onChanged: (value) {
                settingsProvider.setBarcodeApiKey(_targetProvider(settingsProvider), _getRollapiCombinedKey());
                setState(() {});
              },
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '注册后可在控制台获取 App ID 和 App Secret',
              style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  /// #148 P9：测试结果横幅（商品连通性测试与图书扫码测试共用）。
  /// 分级着色：成功=primary / 部分成功=warning / 失败=error。
  Widget _buildTestResultBanner(
    String result, {
    required bool isSuccess,
    required bool isWarning,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final color = isSuccess
        ? scheme.primary
        : isWarning
            ? AppColors.of(context).warning
            : scheme.error;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: color.withValues(alpha: AppDataPalette.tintSubtle), // alpha: 动态色淡填充
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        children: [
          Icon(
            // v1.11.8 N-P3-7：filled 图标改 outlined，与 info_outlined 一致。
            isSuccess
                ? Icons.check_circle_outline
                : isWarning
                    ? Icons.info_outlined
                    : Icons.error_outline,
            size: AppIconSize.md,
            color: color,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              result,
              style: AppText.bodySmall(context),
            ),
          ),
        ],
      ),
    );
  }

  /// v1.11.4 G：全链路诊断卡。一个按钮跑满四级（主源 / 备用源 / OFF 四库 / UPCitemdb），
  /// 逐行显示结果；三个示例条码 chip 按需填充，填充后仍可手改。
  /// 与真实扫码链分离：诊断不写缓存、不改扫码角标。
  Widget _buildTestCard(SettingsProvider settingsProvider) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // v1.11.5 B2 批：说明句上移进卡头 subtitle，删原独立 Text 段（减少碎片化小字行）。
            _buildCardHeader(
              context,
              Icons.science_outlined,
              '全链路诊断',
              subtitle: '依次独立跑满四级，不受「命中即停」限制；只自检，不写扫码缓存。',
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _testBarcodeController,
              decoration: const InputDecoration(
                hintText: '输入测试条码（8~13位数字）',
                border: OutlineInputBorder(),
              ),
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                _buildSampleChip('国内示例', '6921168509256'),
                _buildSampleChip('OFF 示例', '8425181724361'),
                _buildSampleChip('UPC 示例', '885909918188'),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _isTesting ? null : () => _testApi(settingsProvider),
                icon: _isTesting
                    ? SizedBox(
                        width: AppSpacing.lg,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Theme.of(context).colorScheme.onPrimary,
                        ),
                      )
                    : const Icon(Icons.play_arrow_outlined),
                label: Text(_isTesting ? '诊断中...' : '全链路诊断'),
              ),
            ),
            if (_testResult != null) ...[
              const SizedBox(height: AppSpacing.md),
              _buildTestResultBanner(
                _testResult!,
                isSuccess: false,
                isWarning: false,
              ),
            ],
            if (_diagnostic != null) ...[
              const SizedBox(height: AppSpacing.md),
              _buildDiagnosticList(_diagnostic!),
            ],
          ],
        ),
      ),
    );
  }

  /// v1.11.4 G：示例条码快捷填充 chip（填充后用户仍可手改）。
  Widget _buildSampleChip(String label, String barcode) {
    return AppFilterChip(
      label: label,
      selected: false,
      prefixIcon: Icons.qr_code_scanner_outlined,
      onTap: () {
        _testBarcodeController.text = barcode;
        setState(() {
          _testResult = null;
          _diagnostic = null;
        });
      },
    );
  }

  /// v1.11.4 G：诊断结果汇总 + 逐行列表。
  /// 汇总口径：四级（主源 / 备用源 / OFF 四库 / UPCitemdb）中「发出请求且正常返回」的级数。
  Widget _buildDiagnosticList(List<BarcodeDiagnosticEntry> entries) {
    final available = _availableLevelCount(entries);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildTestResultBanner(
          '4 级中 $available 级可用',
          isSuccess: available > 0,
          isWarning: available == 0,
        ),
        const SizedBox(height: AppSpacing.sm),
        for (final entry in entries)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: _buildDiagnosticRow(entry),
          ),
      ],
    );
  }

  /// v1.11.4 G：单行诊断结果——来源名 + 状态徽标 + 命中商品名 / 失败摘要 / 跳过原因。
  /// 分级着色沿用现有 token：命中=primary / 未命中=warning / 失败=error / 跳过=中性灰。
  Widget _buildDiagnosticRow(BarcodeDiagnosticEntry entry) {
    final scheme = Theme.of(context).colorScheme;
    final Color color;
    final IconData icon;
    final String statusLabel;
    switch (entry.status) {
      case 'hit':
        color = scheme.primary;
        // v1.11.8 N-P3-7：filled 图标改 outlined。
        icon = Icons.check_circle_outline;
        statusLabel = '命中';
      case 'miss':
        color = AppColors.of(context).warning;
        icon = Icons.info_outlined;
        statusLabel = '未命中';
      case 'fail':
        color = scheme.error;
        // v1.11.8 N-P3-7：filled 图标改 outlined。
        icon = Icons.error_outline;
        statusLabel = '失败';
      default:
        color = scheme.onSurfaceVariant;
        icon = Icons.skip_next_outlined;
        statusLabel = '跳过';
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md, vertical: AppSpacing.sm),
      decoration: BoxDecoration(
        color: color.withValues(alpha: AppDataPalette.tintSubtle), // alpha: 动态色淡填充
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        children: [
          Icon(icon, size: AppIconSize.sm, color: color),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.source,
                  style: AppText.bodyMedium(context),
                ),
                if (entry.detail.isNotEmpty)
                  Text(
                    entry.detail,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.bodySmall(context).copyWith(
                        color: scheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Container(
            padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm, vertical: 2),
            decoration: BoxDecoration(
              color: color.withValues(alpha: AppDataPalette.functionIconTint), // alpha: 状态徽标底
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Text(
              statusLabel,
              style: AppText.bodySmall(context).copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }

  /// v1.11.4 G：统计四级中「发出请求且正常返回」的级数（hit / miss 记可用，
  /// skip / fail 不计）。OFF 四库按库展开的多行归并为同一级。
  int _availableLevelCount(List<BarcodeDiagnosticEntry> entries) {
    final levels = <String, bool>{
      '主源': false,
      '备用源': false,
      'OFF 四库': false,
      'UPCitemdb': false,
    };
    for (final e in entries) {
      final ok = e.status == 'hit' || e.status == 'miss';
      if (e.source.startsWith('主源')) {
        levels['主源'] = levels['主源']! || ok;
      } else if (e.source.startsWith('备用源')) {
        levels['备用源'] = levels['备用源']! || ok;
      } else if (e.source.startsWith('OFF 四库')) {
        levels['OFF 四库'] = levels['OFF 四库']! || ok;
      } else if (e.source.startsWith('UPCitemdb')) {
        levels['UPCitemdb'] = levels['UPCitemdb']! || ok;
      }
    }
    return levels.values.where((v) => v).length;
  }

  /// v1.11.3 F2 / v1.11.4 F1：回落与补充查询卡。本机三级链（主源 → 备源 → 国际源）
  /// 的开关集中于此。v1.11.4 F1 起「国际源」为真父开关，OFF 四库与 UPC 兜底是其子级
  /// （撤销 v1.11.3 v9 的「UPC 独立」语义）；总开关关闭时子项置灰但保留开关状态。
  Widget _buildFallbackCard(SettingsProvider settingsProvider) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildCardHeader(
              context,
              Icons.swap_horiz_outlined,
              '国内备用源',
              subtitle: '主源未命中时再试备用源；与主源相同或「不启用」时跳过。',
            ),
            const SizedBox(height: AppSpacing.md),
            DropdownButtonFormField<String>(
              value: settingsProvider.barcodeBackupProvider,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                contentPadding: EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
              ),
              items: const [
                DropdownMenuItem(value: 'none', child: Text('不启用备用源')),
                DropdownMenuItem(value: 'apizero', child: Text('apizero')),
                DropdownMenuItem(value: 'apizero-pro', child: Text('apizero-pro')),
                DropdownMenuItem(value: 'apibyte', child: Text('apibyte')),
                DropdownMenuItem(value: 'rollapi', child: Text('rollapi')),
              ],
              onChanged: (value) {
                if (value == null) return;
                settingsProvider.setBarcodeBackupProvider(value);
              },
            ),
            const Divider(height: 24),
            // v1.11.4 F1：国际源总开关（真父子层级；撤销 v9 UPC 独立语义）
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('国际源',
                  style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w600)),
              subtitle: Text('统一控制下方 OFF 四库与 UPC 兜底；关闭后两者都不再查询'),
              value: settingsProvider.barcodeIntlMasterEnabled,
              onChanged: (value) => settingsProvider.setBarcodeIntlMasterEnabled(value),
            ),
            // 两个子开关：缩进排布；master=false 时 onChanged=null → 置灰但保留开关状态
            const SizedBox(height: AppSpacing.xs),
            Padding(
              padding: const EdgeInsets.only(left: AppSpacing.sm + AppSpacing.xs),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('OFF 四库',
                        style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w600)),
                    subtitle: Text('Open Food / Beauty / Products / Pet Food 轮询，命中即停'),
                    value: settingsProvider.barcodeIntlFallbackEnabled,
                    onChanged: settingsProvider.barcodeIntlMasterEnabled
                        ? (value) => settingsProvider.setBarcodeIntlFallbackEnabled(value)
                        : null,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('UPCitemdb 兜底',
                        style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w600)),
                    subtitle: Text('需科学上网；受国际源总开关控制'),
                    value: settingsProvider.barcodeUpcitemdbEnabled,
                    onChanged: settingsProvider.barcodeIntlMasterEnabled
                        ? (value) => settingsProvider.setBarcodeUpcitemdbEnabled(value)
                        : null,
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _clearBarcodeCache(),
                icon: const Icon(Icons.delete_sweep_outlined),
                label: const Text('清除扫码缓存'),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '命中缓存保留 30 天，未命中 7 天；上限 500 条；换主源/备源/开关即隔离。',
              style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _clearBarcodeCache() async {
    await BarcodeCache.clear();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('扫码缓存已清除')));
  }
}
