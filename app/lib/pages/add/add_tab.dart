import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'item_form_page.dart';
import 'barcode_scanner_page.dart';
import 'ai_vision_scan_page.dart';
import 'ai_chat_page.dart';
import 'entry_mode.dart';
import 'entry_defaults_store.dart';
import '../home_page.dart';
import '../../providers/ai_provider.dart';
import '../../widgets/error_state_view.dart';
import '../profile/ai_settings_page.dart';

class AddTab extends StatefulWidget {
  const AddTab({super.key});

  @override
  State<AddTab> createState() => _AddTabState();
}

class _AddTabState extends State<AddTab> {
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ensureDataLoaded();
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
          _error = e.toString();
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

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const SizedBox(height: 40),
              const Text(
                '选择录入方式',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 40),
              Expanded(
                child: ListView(
                  children: [
                    _buildAIInputCard(
                      Icons.camera_alt,
                      'AI识图录入',
                      '拍照或从相册选图，AI自动识别物品信息',
                      const Color(0xFF9356DC),
                      () => _navigateToAiVision(context),
                    ),
                    const SizedBox(height: 16),
                    _buildAIInputCard(
                      Icons.message,
                      'AI聊天录入',
                      '用自然语言描述，AI帮你整理录入',
                      const Color(0xFF00B5D6),
                      () => _navigateToAiChat(context),
                    ),
                    const SizedBox(height: 16),
                    _buildInputCard(
                      Icons.qr_code_scanner,
                      '扫码录入',
                      '扫描商品条码，自动填充品名信息',
                      const Color(0xFFFF9F43),
                      () => _navigateToScanner(context),
                    ),
                    const SizedBox(height: 16),
                    _buildInputCard(
                      Icons.edit_note,
                      '手动录入',
                      '手动填写名称、分类、位置等信息',
                      const Color(0xFF00D68F),
                      () => _navigateToItemForm(context),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAIInputCard(
    IconData icon,
    String title,
    String description,
    Color gradientColor,
    VoidCallback onTap,
  ) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: LinearGradient(
            colors: [gradientColor, gradientColor.withOpacity(0.8)],
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
          ),
        ),
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.all(Radius.circular(16)),
              ),
              child: Icon(icon, size: 32, color: gradientColor),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    description,
                    style: const TextStyle(
                      fontSize: 14,
                      color: Colors.white70,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.arrow_forward_ios, color: Colors.white),
          ],
        ),
      ),
    );
  }

  Widget _buildInputCard(
    IconData icon,
    String title,
    String description,
    Color iconColor,
    VoidCallback onTap,
  ) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.grey[200]!),
          color: Colors.white,
        ),
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: iconColor.withOpacity(0.1),
                borderRadius: const BorderRadius.all(Radius.circular(16)),
              ),
              child: Icon(icon, size: 32, color: iconColor),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    description,
                    style: TextStyle(
                      fontSize: 14,
                      color: Colors.grey[600],
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.arrow_forward_ios, color: Colors.grey),
          ],
        ),
      ),
    );
  }

  Future<void> _navigateToItemForm(BuildContext context) async {
    EntryDefaultsStore.instance.beginBatch();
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
    while (true) {
      final result = await Navigator.push<BarcodeScanResult>(
        context,
        MaterialPageRoute(
          builder: (context) => const BarcodeScannerPage(),
        ),
      );
      if (!mounted) break;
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
      if (!mounted) break;
      if (signal != ContinueSignal.next) break;
    }
  }

  void _navigateToAiVision(BuildContext context) {
    final aiProvider = context.read<AiProviderProvider>();
    if (aiProvider.defaultVisionModelId.isEmpty) {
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
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const AiVisionScanPage(),
      ),
    );
  }

  void _navigateToAiChat(BuildContext context) {
    final aiProvider = context.read<AiProviderProvider>();
    if (aiProvider.defaultChatModelId.isEmpty) {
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
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const AiChatPage(),
      ),
    );
  }
}