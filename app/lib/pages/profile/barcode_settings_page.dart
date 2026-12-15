import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../providers/settings_provider.dart';
import '../../config/book_config.dart';
import '../../services/barcode_service.dart';
import '../../api/api_client.dart';
import '../../api/book_transport.dart';
import '../../api/books_api.dart';
import '../../theme/app_text.dart';
import '../../widgets/app_section_title.dart';
import '../../theme/app_spacing.dart';

class BarcodeSettingsPage extends StatefulWidget {
  const BarcodeSettingsPage({super.key});

  @override
  State<BarcodeSettingsPage> createState() => _BarcodeSettingsPageState();
}

class _BarcodeSettingsPageState extends State<BarcodeSettingsPage> {
  final _apiKeyController = TextEditingController();
  bool _obscureApiKey = true;
  bool _obscureAppSecret = true;
  final _rollapiAppIdController = TextEditingController();
  final _rollapiAppSecretController = TextEditingController();
  final _testBarcodeController = TextEditingController(text: '6921168509256');
  // #148 P9：图书测试卡与商品连通性测试同款形式——ISBN 输入框预填样书号，
  // 不输也能一键探活，替换成自己的书号可验证数据源对具体书的覆盖。
  final _testIsbnController = TextEditingController(text: '9787536692930');
  bool _isTesting = false;
  String? _testResult;
  bool _isTestingBookSvc = false;
  String? _bookSvcTestResult;
  late BookSourceConfig _sourceConfig;
  late Map<String, TextEditingController> _sourceKeyControllers;
  late TextEditingController _dailyLimitController;

  @override
  void initState() {
    super.initState();
    final provider = context.read<SettingsProvider>();
    _sourceConfig = provider.bookSourceConfig;
    _sourceKeyControllers = {
      for (final entry in kBookSourceKeyField.keys)
        entry: TextEditingController(text: _sourceConfig.keys[entry] ?? ''),
    };
    _dailyLimitController =
        TextEditingController(text: _sourceConfig.limit.toString());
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
    _testIsbnController.dispose();
    for (final controller in _sourceKeyControllers.values) {
      controller.dispose();
    }
    _dailyLimitController.dispose();
    super.dispose();
  }

  Future<void> _launchUrl(String url) async {
    final Uri uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _testApi(SettingsProvider settingsProvider) async {
    final barcode = _testBarcodeController.text.trim();
    if (barcode.isEmpty) {
      setState(() => _testResult = '请输入测试条码');
      return;
    }

    final currentProvider = settingsProvider.barcodeApiProvider;
    final currentKey = currentProvider == 'rollapi'
        ? _getRollapiCombinedKey()
        : _apiKeyController.text.trim();

    if (currentProvider == 'apibyte' && currentKey.isEmpty) {
      setState(() => _testResult = 'apibyte 需要 API Key');
      return;
    }

    if (currentProvider == 'rollapi') {
      if (_rollapiAppIdController.text.trim().isEmpty ||
          _rollapiAppSecretController.text.trim().isEmpty) {
        setState(() => _testResult = 'rollapi 需要 App ID 和 App Secret');
        return;
      }
    }

    setState(() {
      _isTesting = true;
      _testResult = null;
    });

    try {
      final result = await BarcodeService.queryBarcode(
        provider: currentProvider,
        apiKey: currentKey,
        barcode: barcode,
      );

      if (mounted) {
        setState(() {
          _isTesting = false;
          if (result.found) {
            _testResult = '查询成功：${result.name ?? '未知商品'}';
          } else {
            _testResult = '查询完成，未找到该商品';
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isTesting = false;
          _testResult = '查询失败：请检查网络与 API 配置';
          debugPrint('条码查询失败: ' + e.toString());
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('扫码设置'),
      ),
      body: Consumer<SettingsProvider>(
        builder: (context, settingsProvider, _) {
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            children: [
              // v1.7.19 P2：分「商品扫码 / 图书扫码」两大块——
              // 页面早有图书能力（ISBN 走主服务器 + 豆瓣/OpenLibrary 源），
              // 此前平铺无分组，商品与图书边界不清。
              const AppSectionTitle('商品扫码', first: true),
              _buildProviderCard(settingsProvider),
              const SizedBox(height: AppSpacing.lg),
              _buildApiKeyCard(settingsProvider),
              const SizedBox(height: AppSpacing.lg),
              _buildTestCard(settingsProvider),
              const SizedBox(height: AppSpacing.xl),
              const AppSectionTitle('图书扫码'),
              _buildBookSvcCard(settingsProvider),
            ],
          );
        },
      ),
    );
  }

  /// v1.7.19 P2：区块标题（titleMedium，与备份页/系统设置页同款视觉）。
  /// v1.7.20 P8a：「选择服务商」与「服务商信息」合并一卡（两块强绑定——
  /// 选完服务商紧接着看申请地址与额度；换服务商下方密钥/信息联动不变）。
  Widget _buildProviderCard(SettingsProvider settingsProvider) {
    final providerInfo = _getProviderInfo(settingsProvider.barcodeApiProvider);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'API 提供商',
              style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: AppSpacing.md),
            DropdownButtonFormField<String>(
              value: settingsProvider.barcodeApiProvider,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                contentPadding: EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
              ),
              items: const [
                DropdownMenuItem(
                  value: 'apizero',
                  child: Text('apizero'),
                ),
                DropdownMenuItem(
                  value: 'apizero-pro',
                  child: Text('apizero-pro'),
                ),
                DropdownMenuItem(
                  value: 'apibyte',
                  child: Text('apibyte'),
                ),
                DropdownMenuItem(
                  value: 'rollapi',
                  child: Text('rollapi'),
                ),
              ],
              onChanged: (value) {
                if (value == null) return;
                _saveCurrentKey(settingsProvider);
                settingsProvider.setBarcodeApiProvider(value);
                _loadProviderKey(settingsProvider, value);
                setState(() => _testResult = null);
              },
            ),
            const SizedBox(height: AppSpacing.lg),
            Row(
              children: [
                Icon(
                  Icons.info_outline,
                  size: 20,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  '${providerInfo['name']} 详情',
                  style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w600),
                ),
              ],
            ),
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
            _buildApplyUrlRow(settingsProvider.barcodeApiProvider),
          ],
        ),
      ),
    );
  }

  void _saveCurrentKey(SettingsProvider settingsProvider) {
    final currentProvider = settingsProvider.barcodeApiProvider;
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
              size: 18,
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
              size: 14,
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
    final provider = settingsProvider.barcodeApiProvider;
    final isKeyRequired = provider == 'apibyte' || provider == 'rollapi';

    if (provider == 'rollapi') {
      return _buildRollapiKeyCard(settingsProvider);
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.key_outlined,
                  size: 20,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  'API Key',
                  style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w600),
                ),
                if (isKeyRequired) ...[
                  const SizedBox(width: AppSpacing.sm),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      '必填',
                      style: AppText.labelSmall(context).copyWith(color: Theme.of(context).colorScheme.onErrorContainer),
                    ),
                  ),
                ],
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
                      icon: Icon(_obscureApiKey ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 20),
                      onPressed: () => setState(() => _obscureApiKey = !_obscureApiKey),
                    ),
                    if (_apiKeyController.text.isNotEmpty)
                      IconButton(
                        icon: const Icon(Icons.clear_outlined, size: 20),
                        onPressed: () {
                          _apiKeyController.clear();
                          settingsProvider.setBarcodeApiKey(settingsProvider.barcodeApiProvider, '');
                          setState(() {});
                        },
                      ),
                  ],
                ),
              ),
              onChanged: (value) {
                settingsProvider.setBarcodeApiKey(settingsProvider.barcodeApiProvider, value);
                setState(() {});
              },
            ),
            if (!isKeyRequired) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                provider == 'apizero'
                    ? '未填写 Key 时每日可查询 20 次；\n填写 Key 后每日可查询 200 次'
                    : '未填写 Key 时每日可查询 20 次',
                style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ],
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
            Row(
              children: [
                Icon(
                  Icons.key_outlined,
                  size: 20,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  'API 凭证',
                  style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: AppSpacing.sm),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(4),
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
                prefixIcon: const Icon(Icons.badge_outlined, size: 20),
                suffixIcon: _rollapiAppIdController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear_outlined, size: 20),
                        onPressed: () {
                          _rollapiAppIdController.clear();
                          settingsProvider.setBarcodeApiKey('rollapi', _getRollapiCombinedKey());
                          setState(() {});
                        },
                      )
                    : null,
              ),
              onChanged: (value) {
                settingsProvider.setBarcodeApiKey('rollapi', _getRollapiCombinedKey());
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
                prefixIcon: const Icon(Icons.lock_outlined, size: 20),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: Icon(_obscureAppSecret ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 20),
                      onPressed: () => setState(() => _obscureAppSecret = !_obscureAppSecret),
                    ),
                    if (_rollapiAppSecretController.text.isNotEmpty)
                      IconButton(
                        icon: const Icon(Icons.clear_outlined, size: 20),
                        onPressed: () {
                          _rollapiAppSecretController.clear();
                          settingsProvider.setBarcodeApiKey('rollapi', _getRollapiCombinedKey());
                          setState(() {});
                        },
                      ),
                  ],
                ),
              ),
              onChanged: (value) {
                settingsProvider.setBarcodeApiKey('rollapi', _getRollapiCombinedKey());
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
        color: color.withValues(alpha: 0.1), // alpha: 动态色淡填充
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        children: [
          Icon(
            isSuccess
                ? Icons.check_circle
                : isWarning
                    ? Icons.info_outlined
                    : Icons.error,
            size: 20,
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

  Widget _buildTestCard(SettingsProvider settingsProvider) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.science_outlined,
                  size: 20,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  '连通性测试',
                  style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w600),
                ),
              ],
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
                label: Text(_isTesting ? '测试中...' : '测试查询'),
              ),
            ),
            if (_testResult != null) ...[
              const SizedBox(height: AppSpacing.md),
              _buildTestResultBanner(
                _testResult!,
                isSuccess: _testResult!.startsWith('查询成功'),
                isWarning: _testResult!.startsWith('查询完成'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildBookSvcCard(SettingsProvider settingsProvider) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.menu_book_outlined,
                    size: 20, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: AppSpacing.sm),
                // v1.7.20 P8b：卡标题明确「图书」归属。
                Text('图书数据源配置',
                    style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w600)),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            // v1.7.20 P8b：去「图书查询已并入主服务」突兀前半句，直说行为。
            Text(
              '扫到图书 ISBN 时自动通过主服务器查询（需已登录）。',
              style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.md),
            // #148 P9：与商品连通性测试同款——ISBN 输入框预填样书号，
            // 替换成自己的书号可验证数据源对具体书的覆盖。
            TextField(
              controller: _testIsbnController,
              decoration: const InputDecoration(
                hintText: '输入 ISBN（10 或 13 位）',
                border: OutlineInputBorder(),
              ),
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(13),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _isTestingBookSvc
                    ? null
                    : () => _testBookSvc(settingsProvider),
                icon: _isTestingBookSvc
                    ? const SizedBox(
                        width: AppSpacing.lg,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.play_arrow_outlined),
                label: Text(_isTestingBookSvc ? '测试中...' : '测试连接'),
              ),
            ),
            if (_bookSvcTestResult != null) ...[
              const SizedBox(height: AppSpacing.md),
              // #148 P9：结果横幅与商品连通性测试同款（分级着色+图标）。
              _buildTestResultBanner(
                _bookSvcTestResult!,
                isSuccess: _bookSvcTestResult!.startsWith('已连接：'),
                isWarning: _bookSvcTestResult!.startsWith('已连接'),
              ),
            ],
            const Divider(height: 24),
            Text('启用数据源',
                style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '勾选后按此顺序查找；豆瓣与 OpenLibrary 无 Key。留空的 Key 沿用服务端设置。',
              style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.sm),
            ...kBookSources.map((source) => SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(kBookSourceLabels[source] ?? source,
                      style: AppText.bodyMedium(context)),
                  value: _sourceConfig.enabled[source] ?? false,
                  onChanged: (value) => setState(() {
                    _sourceConfig = _sourceConfig.copyWith(
                      enabled: {
                        ..._sourceConfig.enabled,
                        source: value,
                      },
                    );
                  }),
                )),
            const SizedBox(height: AppSpacing.sm),
            ...kBookSourceKeyField.entries.map((entry) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextField(
                    controller: _sourceKeyControllers[entry.key],
                    obscureText: entry.key.toLowerCase().contains('secret'),
                    decoration: InputDecoration(
                      labelText: entry.value,
                      hintText: '留空则沿用服务端',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                )),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: _dailyLimitController,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: '每日查询上限',
                hintText: '1 ~ 100000，默认 300',
                helperText: '超过后当日查询返回配额不足；保存后立即生效',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _saveSourceConfig(settingsProvider),
                icon: const Icon(Icons.save_outlined),
                label: const Text('保存数据源设置'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  BookSourceConfig _collectSourceConfig() {
    final keys = <String, String>{};
    for (final entry in _sourceKeyControllers.entries) {
      keys[entry.key] = entry.value.text.trim();
    }
    return BookSourceConfig(
      enabled: Map<String, bool>.from(_sourceConfig.enabled),
      keys: keys,
      limit: (int.tryParse(_dailyLimitController.text.trim())
              ?.clamp(1, 100000) ??
          BookSourceConfig.defaultLimit)
          .toInt(),
    );
  }

  Future<void> _saveSourceConfig(SettingsProvider settingsProvider) async {
    final config = _collectSourceConfig();
    setState(() => _sourceConfig = config);
    await settingsProvider.setBookSourceConfig(config);
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('查书数据源设置已保存')));
    }
  }

  Future<void> _testBookSvc(SettingsProvider settingsProvider) async {
    final config = _collectSourceConfig();
    await settingsProvider.setBookSourceConfig(config);
    if (ApiClient.instance.baseUrl.isEmpty) {
      setState(() => _bookSvcTestResult = '请先配置并登录主服务');
      return;
    }
    // #148 P9：用输入的 ISBN 查书（空值回退样书号），可验证数据源对具体书的覆盖。
    final isbn = _testIsbnController.text.trim();
    final probeIsbn =
        (isbn.length == 10 || isbn.length == 13) ? isbn : '9787536692930';
    setState(() {
      _isTestingBookSvc = true;
      _bookSvcTestResult = null;
    });
    try {
      final api = BooksApi(const BookMainTransport(), sourceConfig: config);
      final result = await api.lookup(probeIsbn);
      if (!mounted) return;
      setState(() {
        _isTestingBookSvc = false;
        if (result != null && result.found && result.title.isNotEmpty) {
          _bookSvcTestResult = '已连接：${result.title}';
        } else if (result?.reason == 'offline') {
          _bookSvcTestResult = '已连接（离线模式）';
        } else {
          _bookSvcTestResult = '已连接，但查无此书';
        }
      });
    } on BookSvcUnavailable catch (_) {
      if (mounted) {
        setState(() {
          _isTestingBookSvc = false;
          _bookSvcTestResult = '未连接：请检查主服务地址与登录状态';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isTestingBookSvc = false;
          _bookSvcTestResult = '未连接：请检查主服务地址与登录状态';
          debugPrint('查书服务连接失败: ' + e.toString());
        });
      }
    }
  }
}
