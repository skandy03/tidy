import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../api/api_client.dart';
import '../../api/book_transport.dart';
import '../../api/books_api.dart';
import '../../config/book_config.dart';
import '../../providers/settings_provider.dart';
import '../../services/book_local_fallback.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_text.dart';
import '../../../theme/data_palette.dart';
import '../../theme/app_icon_size.dart';

/// v1.11.3 F2：图书扫码设置页（自原「扫码设置」页拆出，独立成页）。
/// 扫到图书 ISBN 时自动通过主服务器查询（需已登录）；含数据源开关/Key/日上限。
class BookBarcodeSettingsPage extends StatefulWidget {
  const BookBarcodeSettingsPage({super.key});

  @override
  State<BookBarcodeSettingsPage> createState() => _BookBarcodeSettingsPageState();
}

class _BookBarcodeSettingsPageState extends State<BookBarcodeSettingsPage> {
  late BookSourceConfig _sourceConfig;
  late Map<String, TextEditingController> _sourceKeyControllers;
  late TextEditingController _dailyLimitController;
  final _testIsbnController = TextEditingController(text: '9787536692930');
  bool _isTestingBookSvc = false;
  String? _bookSvcTestResult;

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
  }

  @override
  void dispose() {
    _testIsbnController.dispose();
    for (final controller in _sourceKeyControllers.values) {
      controller.dispose();
    }
    _dailyLimitController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('图书扫码设置')),
      body: Consumer<SettingsProvider>(
        builder: (context, settingsProvider, _) {
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            children: [
              _buildBookSvcCard(settingsProvider),
              const SizedBox(height: AppSpacing.lg),
              // v1.13.3：测试拆卡置底（先配置、后自检），与商品扫码设置页顺序一致。
              _buildBookTestCard(settingsProvider),
            ],
          );
        },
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
                    size: AppIconSize.md, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: AppSpacing.sm),
                Text('图书数据源配置',
                    style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w600)),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '扫到图书 ISBN 时自动通过主服务器查询（需已登录）。',
              style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            // v1.13.3：测试块移出本卡（见 `_buildBookTestCard`），此处改为
            // 说明句与「本机免 Key 兜底」之间的分隔。
            const Divider(height: 24),
            // v1.12.2：仅免 Key 源的本机兜底（豆瓣 → OpenLibrary），不下发任何 Key。
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('本机免 Key 兜底查书',
                  style: AppText.bodyMedium(context)),
              subtitle: Text(
                '主服务不可达时依次尝试豆瓣 / OpenLibrary，均失败则手动填写',
                style: AppText.bodySmall(context).copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
              value: settingsProvider.bookLocalFallback,
              onChanged: (value) => settingsProvider.setBookLocalFallback(value),
            ),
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
                  // v1.11.8 N-P3-3：bottom:10 off-grid → AppSpacing.sm。
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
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

  // v1.13.3：图书扫码测试独立成卡并置于配置卡之下（配置 → 保存 → 自检）。
  Widget _buildBookTestCard(SettingsProvider settingsProvider) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.science_outlined,
                    size: AppIconSize.md, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: AppSpacing.sm),
                Text('图书扫码测试',
                    style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w600)),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '先保存数据源设置，再输入 ISBN 验证连通性',
              style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.md),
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
              _buildTestResultBanner(
                _bookSvcTestResult!,
                isSuccess: _bookSvcTestResult!.startsWith('已连接：'),
                // v1.14.2 R24⑧：本机兜底不是主服务成功，用中性提示色
                isWarning: _bookSvcTestResult!.startsWith('已连接') ||
                    _bookSvcTestResult!.startsWith('本机兜底命中：'),
              ),
            ],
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
    // v1.14.0 F2-B1.7：不合规 ISBN 直接报错，不再静默换成示例条码；
    // normalizeIsbn 支持 ISBN-10 尾 X 转 ISBN-13 并校校验位
    final isbn = normalizeIsbn(_testIsbnController.text.trim());
    if (!isValidIsbn13(isbn)) {
      setState(() {
        _isTestingBookSvc = false;
        _bookSvcTestResult =
            'ISBN 不合规：请输入 10 或 13 位有效 ISBN（ISBN-10 末位可为 X）';
      });
      return;
    }
    final probeIsbn = isbn;
    setState(() {
      _isTestingBookSvc = true;
      _bookSvcTestResult = null;
    });
    // v1.12.2：主服务不可达时如实展示本机免 Key 兜底结果（豆瓣 / OpenLibrary）。
    Future<void> reportUnavailable(String message) async {
      if (settingsProvider.bookLocalFallback) {
        final service = BookLocalFallbackService();
        final hit = await service.lookup(probeIsbn).whenComplete(service.close);
        if (!mounted) return;
        if (hit != null) {
          setState(() {
            _isTestingBookSvc = false;
            _bookSvcTestResult =
                '本机兜底命中：${hit.title}（豆瓣 / OpenLibrary，未使用 Key）';
          });
          return;
        }
      }
      if (mounted) {
        setState(() {
          _isTestingBookSvc = false;
          _bookSvcTestResult = message;
        });
      }
    }

    if (ApiClient.instance.baseUrl.isEmpty) {
      await reportUnavailable('请先配置并登录主服务');
      return;
    }
    try {
      final api = BooksApi(const BookMainTransport(), sourceConfig: config);
      final result = await api.lookup(probeIsbn);
      if (!mounted) return;
      setState(() {
        _isTestingBookSvc = false;
        final src = (result?.sources ?? const <String>[]).join(' / ');
        final srcTag = src.isEmpty ? '' : '（来源：$src${result?.cached == true ? ' · 缓存' : ''}）';
        if (result != null && result.found && result.title.isNotEmpty) {
          _bookSvcTestResult = '已连接：${result.title}$srcTag';
        } else if (result?.reason == 'offline') {
          _bookSvcTestResult = '已连接（离线模式）$srcTag';
        } else {
          _bookSvcTestResult = '已连接，但查无此书$srcTag';
        }
      });
    } on BookSvcUnavailable catch (_) {
      await reportUnavailable('未连接：请检查主服务地址与登录状态');
    } catch (e) {
      debugPrint('查书服务连接失败: $e');
      await reportUnavailable('未连接：请检查主服务地址与登录状态');
    }
  }

  /// 测试结果横幅：成功=primary / 部分成功=warning / 失败=error。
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
        color: color.withValues(alpha: AppDataPalette.tintSubtle),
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
}
