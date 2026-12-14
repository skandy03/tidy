import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_cropper/image_cropper.dart';

import '../../theme/app_colors.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:provider/provider.dart';
import 'package:http/http.dart' as http;
import '../../services/ai_gateway.dart';
import '../../services/image_rotate.dart';
import '../../models/models.dart';
import '../../providers/ai_provider.dart';
import '../../providers/category_provider.dart';
import '../../providers/house_provider.dart';
import 'item_form_page.dart';
import 'entry_mode.dart';
import '../profile/ai_settings_page.dart';
import '../../theme/app_text.dart';

class AiVisionScanPage extends StatefulWidget {
  /// 连续录入提示：上一件保存成功后返回本页时传入
  /// （如「已添加"XX"× 2」），页面顶部展示 2.5s（P1-6）。
  final String? successHint;

  const AiVisionScanPage({super.key, this.successHint});

  @override
  State<AiVisionScanPage> createState() => _AiVisionScanPageState();
}

class _AiVisionScanPageState extends State<AiVisionScanPage> {
  File? _selectedImage;
  String? _compressedImagePath;
  bool _pickedFromCamera = false;
  bool _isProcessing = false;
  String _statusText = '';
  String? _successHint;
  Timer? _successHintTimer;

  @override
  void initState() {
    super.initState();
    _successHint = widget.successHint;
    if (_successHint != null) {
      _successHintTimer = Timer(const Duration(milliseconds: 2500), () {
        if (mounted) setState(() => _successHint = null);
      });
    }
    // v1.9.5 K：家庭 AI 概览改由全局 FamilyAiProvider 提供（main.dart 启动即加载），
    // 旧的页内 _probeFamilyVisionModel 探测已移除。
  }

  @override
  void dispose() {
    _successHintTimer?.cancel();
    super.dispose();
  }

  /// 保存成功页内提示条（P1-6）：primaryContainer 底 + onPrimaryContainer 字。
  Widget _buildSuccessHintBanner() {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.check_circle_outline,
              color: scheme.onPrimaryContainer, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _successHint!,
              style: AppText.bodySmall(context)
                  .copyWith(color: scheme.onPrimaryContainer),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI 识图录入'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_successHint != null) _buildSuccessHintBanner(),
          if (_successHint != null) const SizedBox(height: 16),
          _buildImageSection(),
          const SizedBox(height: 16),
          _buildVisionModelSelector(context),
          const SizedBox(height: 16),
          if (_selectedImage != null) _buildActionButtons(),
          if (_isProcessing) ...[
            const SizedBox(height: 16),
            _buildProcessingIndicator(),
          ],
          if (_statusText.isNotEmpty && !_isProcessing) ...[
            const SizedBox(height: 16),
            Text(
              _statusText,
              style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ],
          const SizedBox(height: 24),
          _buildTips(),
        ],
      ),
    );
  }

  /// v1.9.5 K5：识图模型来源三态提示（本机优先、家庭回退——家庭公用 AI 现可参与识图）
  String get _noVisionModelHint {
    final ai = context.read<AiProviderProvider>();
    if (ai.visionUsesLocal) {
      return '识图使用本机 AI 设置';
    }
    if (ai.familyVisionConfigured) {
      return '识图使用家庭公用 AI（服务端代理，Key 仅存服务端）';
    }
    return '暂无可用识图模型，请先在"我的 → AI设置"中配置（本机或家庭公用）';
  }

  Widget _buildVisionModelSelector(BuildContext context) {
    final aiProvider = context.watch<AiProviderProvider>();
    final visionModels = aiProvider.visionModels;
    final currentModelId = aiProvider.defaultVisionModelId;
    final currentModel = currentModelId.isNotEmpty ? aiProvider.getModel(currentModelId) : null;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.auto_awesome, size: 18, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 8),
                const Text(
                  '默认识图模型',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (visionModels.isEmpty)
              Text(
                _noVisionModelHint,
                style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              )
            else
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: currentModelId.isNotEmpty && visionModels.any((m) => m.id == currentModelId)
                    ? currentModelId
                    : null,
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  hintText: '选择识图模型',
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  prefixIcon: currentModel != null
                      ? Padding(
                          padding: const EdgeInsets.only(left: 12, right: 4),
                          child: Chip(
                            label: Text(
                              aiProvider.getProvider(currentModel.providerId)?.name.split('/').first ?? '',
                              style: AppText.labelSmall(context),
                            ),
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                          ),
                        )
                      : null,
                  prefixIconConstraints: const BoxConstraints(minWidth: 0),
                ),
                items: visionModels.map((m) {
                  final provider = aiProvider.getProvider(m.providerId);
                  final providerName = provider?.name.split('/').first ?? '';
                  return DropdownMenuItem(
                    value: m.id,
                    child: Text(
                      '$providerName / ${m.name}',
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                      softWrap: false,
                    ),
                  );
                }).toList(),
                onChanged: (value) {
                  if (value != null) {
                    aiProvider.setDefaultVisionModelId(value);
                  }
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildImageSection() {
    if (_selectedImage != null) {
      return Card(
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            // 本地图片仅用于刚挑选的待识别图片（AI 推理输入），非业务存储图片
            Image.file(
              _selectedImage!,
              width: double.infinity,
              height: 300,
              fit: BoxFit.contain,
            ),
            // v1.9.5 J1-A：裁剪/旋转/删除合并为右下单一「编辑」角标（对齐 I4 详情页封面）
            Positioned(
              right: 8,
              bottom: 8,
              child: Material(
                color: Colors.black54,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: _isProcessing ? null : _showImageEditSheet,
                  child: const SizedBox(
                    width: 40,
                    height: 40,
                    child: Icon(Icons.edit_outlined, size: 20, color: Colors.white),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Icon(Icons.add_a_photo_outlined, size: 64, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 16),
            Text(
              '拍照或从相册选择物品图片',
              style: AppText.titleMedium(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => _pickImage(ImageSource.camera),
                    icon: const Icon(Icons.camera_alt_outlined),
                    label: const Text('拍照'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickImage(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('相册'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionButtons() {
    final bool recognitionFailed = _statusText.startsWith('识别失败');
    final buttons = <Widget>[
      Expanded(
        child: OutlinedButton.icon(
          onPressed: _isProcessing ? null : () => _pickImage(ImageSource.camera),
          icon: const Icon(Icons.camera_alt_outlined),
          label: const Text('重拍'),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: OutlinedButton.icon(
          onPressed: _isProcessing ? null : () => _pickImage(ImageSource.gallery),
          icon: const Icon(Icons.photo_library_outlined),
          label: const Text('重选'),
        ),
      ),
    ];
    if (recognitionFailed) {
      buttons.addAll([
        const SizedBox(width: 12),
        Expanded(
          child: FilledButton.icon(
            onPressed: _isProcessing ? null : _startRecognition,
            icon: const Icon(Icons.auto_awesome),
            label: const Text('识别'),
          ),
        ),
      ]);
    }
    return Row(children: buttons);
  }

  Widget _buildProcessingIndicator() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 12),
            Text(
              _statusText.isEmpty ? '正在识别...' : _statusText,
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTips() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.lightbulb_outline, size: 18, color: AppColors.of(context).warning),
                const SizedBox(width: 8),
                const Text(
                  '使用提示',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '1. 识图模型在"我的 → AI设置"中配置（家庭公用 AI 不用于识图）\n'
              '2. 拍照时请确保物品在画面中清晰可见\n'
              '3. 单个物品识别效果最佳\n'
              '4. 识别结果可手动修改\n'
              '5. 不推荐使用具有推理能力的识图模型',
              style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  /// 裁剪识图输入图片（自由比例矩形选区）。
  /// v1.9.5 J1-B：只更新预览、不再自动识别（手动点「识别」才发请求）。
  /// v1.9.5 J1-A：单一「编辑」角标 → 底部菜单（照搬 I4 详情页封面结构）
  void _showImageEditSheet() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  Icon(Icons.edit_outlined,
                      size: 20, color: Theme.of(sheetContext).colorScheme.primary),
                  const SizedBox(width: 8),
                  Text('编辑图片', style: AppText.titleLarge(sheetContext)),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.crop_outlined),
              title: const Text('裁剪图片'),
              subtitle: const Text('选取需要的区域，自由比例'),
              onTap: () {
                Navigator.pop(sheetContext);
                _cropSelectedImage();
              },
            ),
            ListTile(
              leading: const Icon(Icons.rotate_right_outlined),
              title: const Text('旋转 90°'),
              subtitle: const Text('顺时针旋转九十度'),
              onTap: () {
                Navigator.pop(sheetContext);
                _rotateSelectedImage();
              },
            ),
            ListTile(
              leading: Icon(Icons.delete_outline,
                  color: Theme.of(sheetContext).colorScheme.error),
              title: Text('移除图片',
                  style: TextStyle(color: Theme.of(sheetContext).colorScheme.error)),
              onTap: () {
                Navigator.pop(sheetContext);
                setState(() {
                  _selectedImage = null;
                  _compressedImagePath = null;
                  _statusText = '';
                });
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  /// v1.9.5 J1-B：旋转识图输入图片 90°（顺时针），只更新预览，不自动识别。
  Future<void> _rotateSelectedImage() async {
    final source = _compressedImagePath;
    if (source == null || source.isEmpty || _isProcessing) return;
    final dir = await getApplicationDocumentsDirectory();
    final target = '${dir.path}/${DateTime.now().millisecondsSinceEpoch}_rot.jpg';
    try {
      final rotated = await ImageRotate.rotate90(sourcePath: source, targetPath: target);
      if (!mounted) return;
      setState(() {
        _compressedImagePath = rotated;
        _selectedImage = File(rotated);
        _statusText = '图片已更新，点「识别」重新识别';
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('旋转失败：${e.toString()}')));
      }
    }
  }

  /// 使用 v1.9.3 H3 的 UCropTheme，顶栏 ✓/✕ 不顶进状态栏。
  Future<void> _cropSelectedImage() async {
    final source = _compressedImagePath;
    if (source == null || source.isEmpty || _isProcessing) return;
    final scheme = Theme.of(context).colorScheme;
    CroppedFile? cropped;
    try {
      cropped = await ImageCropper().cropImage(
        sourcePath: source,
        uiSettings: [
          AndroidUiSettings(
            toolbarTitle: '裁剪图片',
            toolbarColor: scheme.primary,
            toolbarWidgetColor: scheme.onPrimary,
            cropStyle: CropStyle.rectangle,
            lockAspectRatio: false,
          ),
          IOSUiSettings(
            title: '裁剪图片',
            aspectRatioLockEnabled: false,
            resetAspectRatioEnabled: true,
          ),
        ],
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('裁剪失败：${e.toString()}')));
      }
      return;
    }
    if (cropped == null || !mounted) return; // 取消裁剪：原图与结果不变
    final croppedPath = cropped.path;
    if (croppedPath.isEmpty) return;
    // v1.9.5 J1-B：裁剪只更新预览，不自动识别（用户拍板推翻 I11 的裁后自动识别）
    setState(() {
      _compressedImagePath = croppedPath;
      _selectedImage = File(croppedPath);
      _statusText = '图片已更新，点「识别」重新识别';
    });
  }

  Future<void> _pickImage(ImageSource source) async {
    final picker = ImagePicker();
    final pickedFile = await picker.pickImage(source: source, maxWidth: 2400, maxHeight: 2400);
    if (pickedFile == null) return;
    _pickedFromCamera = source == ImageSource.camera;

    setState(() {
      _isProcessing = true;
      _statusText = '正在压缩图片...';
    });

    try {
      final appDir = await getApplicationDocumentsDirectory();
      final fileName = '${DateTime.now().millisecondsSinceEpoch}.jpg';
      final targetPath = '${appDir.path}/$fileName';

      await _compressAndSaveImage(pickedFile.path, targetPath);

      // 拍照来源：压缩完成后删除相机缓存临时文件（相册图片不动）
      if (source == ImageSource.camera) {
        try {
          final f = File(pickedFile.path);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }

      setState(() {
        _selectedImage = File(targetPath);
        _compressedImagePath = targetPath;
      });

      // 自动开始识别
      await _startRecognition();
    } catch (e) {
      setState(() {
        _isProcessing = false;
        _statusText = '图片处理失败，请检查网络后重试';
      });
    }
  }

  Future<void> _compressAndSaveImage(String sourcePath, String targetPath) async {
    try {
      final result = await FlutterImageCompress.compressAndGetFile(
        sourcePath,
        targetPath,
        quality: 70,
        minWidth: 1200,
        minHeight: 1200,
        format: CompressFormat.jpeg,
      );
      if (result == null) {
        await File(sourcePath).copy(targetPath);
      }
    } catch (e) {
      await File(sourcePath).copy(targetPath);
    }
  }

  Future<void> _startRecognition() async {
    if (_compressedImagePath == null) return;

    final aiProvider = context.read<AiProviderProvider>();

    // v1.9.5 K4：本机优先、家庭回退——有效模型 ID 为空才拦
    final effectiveModelId = aiProvider.effectiveVisionModelId;
    if (effectiveModelId.isEmpty) {
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: const Text('请先在"我的 → AI设置"中配置默认识图模型（本机或家庭公用）'),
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

    // 本机场景：取本地模型对象 + 其提供商（直连或内置 Key）
    // 家庭场景：本机取不到模型对象 → 构造轻量 provider（apiKey 空触发 AiGateway 代理分支），
    //           modelId 用家庭 ID，服务端按它匹配 provider 注入 Key（Key 不下发）
    AiProvider provider;
    String modelId;
    final localVisionModel = aiProvider.getModel(effectiveModelId);
    if (localVisionModel != null) {
      modelId = localVisionModel.modelId;
      final localProvider = aiProvider.getProvider(localVisionModel.providerId);
      if (localProvider == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('提供商不存在，请重新配置')),
        );
        return;
      }
      provider = localProvider;
    } else {
      // 家庭公用 AI：轻量 provider，apiKey/apiBaseUrl 留空 → AiGateway 走 /api/ai/proxy
      modelId = effectiveModelId;
      final now = DateTime.now();
      provider = AiProvider(
        id: 'family-proxy',
        name: '家庭公用',
        apiBaseUrl: '',
        apiPath: '/chat/completions',
        apiKey: '',
        builtInApiKey: '',
        customHeaders: '{}',
        isBuiltIn: false,
        isEnabled: true,
        sortOrder: 0,
        createdAt: now,
        updatedAt: now,
      );
    }
    final houseId = context.read<HouseProvider>().currentHouse?.id;

    setState(() {
      _isProcessing = true;
      _statusText = '正在识别物品...';
    });

    try {
      // 读取图片并转为 base64
      final imageBytes = await File(_compressedImagePath!).readAsBytes();
      final base64Image = base64Encode(imageBytes);

      // 构建 API 请求
      final baseUrl = provider.apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
      final path = provider.apiPath.startsWith('/') ? provider.apiPath : '/${provider.apiPath}';
      final url = Uri.parse('$baseUrl$path');

      final headers = <String, String>{
        'Content-Type': 'application/json',
        'Authorization': 'Bearer ${aiProvider.getEffectiveApiKey(provider)}',
      };

      // 添加自定义 Headers
      if (provider.customHeaders.isNotEmpty && provider.customHeaders != '{}') {
        try {
          final custom = jsonDecode(provider.customHeaders) as Map<String, dynamic>;
          custom.forEach((k, v) => headers[k] = v.toString());
        } catch (_) {}
      }

      // 获取用户分类列表及二级分类
      final categoryProvider = context.read<CategoryProvider>();
      final categoryNames = categoryProvider.categories.map((c) => c.name).toList();
      final categoryList = categoryNames.isNotEmpty ? categoryNames.join('/') : '食品/药品/美妆/日用品/数码/其他';

      // 构建分类-二级分类映射
      final categorySubcategoryMap = <String, List<String>>{};
      for (final category in categoryProvider.categories) {
        final subs = categoryProvider.getSubcategoriesForCategory(category.id);
        categorySubcategoryMap[category.name] = subs.map((s) => s.name).toList();
      }
      final subcategoryInfo = categorySubcategoryMap.entries
          .where((e) => e.value.isNotEmpty)
          .map((e) => '${e.key}: ${e.value.join('/')}')
          .join('\n');

      final prompt = '请识别图片中的物品，并以JSON格式返回以下信息（不要返回任何其他内容，只返回JSON）：\n'
          '{\n'
          '  "name": "物品名称",\n'
          '  "category": "分类（$categoryList 之一）",\n'
          '  "subcategory": "二级分类（可参考已有二级分类，也可返回新的二级分类。已有二级分类参考：$subcategoryInfo 。）",\n'
          '  "brand": "品牌（如无则为null）",\n'
          '  "manufacturer": "厂商（如无则为null）",\n'
          '  "spec": "规格（如无则为null）",\n'
          '  "color": "颜色（如无则为null）",\n'
          '  "price": "单价（如无则为null）",\n'
          '  "description": "物品描述（如无则为null）"\n'
          '}\n'
          '注意：若某字段无信息，其值应为null，不要返回"无品牌"、"无厂商"等文字，也不要返回空字符串。';

      final body = jsonEncode({
        'model': modelId,
        'messages': [
          {
            'role': 'user',
            'content': [
              {'type': 'text', 'text': prompt},
              {
                'type': 'image_url',
                'image_url': {'url': 'data:image/jpeg;base64,$base64Image'},
              },
            ],
          },
        ],
        'max_tokens': 500,
      });

      final response = await AiGateway.postCompletion(
        url: url,
        headers: headers,
        body: body,
        timeout: aiInferenceTimeout,
        provider: provider,
        houseId: houseId,
        builtInKey: provider.builtInApiKey,
        client: http.Client(),
      );

      if (response.statusCode != 200) {
        String errorMsg = 'HTTP ${response.statusCode}';
        try {
          final errorBody = jsonDecode(response.body) as Map<String, dynamic>;
          final msg = errorBody['error']?['message'] ?? errorBody['message'] ?? '';
          if (msg.isNotEmpty) errorMsg = msg;
        } catch (_) {}
        throw Exception(errorMsg);
      }

      final responseBody = jsonDecode(response.body) as Map<String, dynamic>;
      final content = responseBody['choices']?[0]?['message']?['content'] as String? ?? '';

      // 解析 AI 返回的 JSON
      final result = _parseAiResponse(content);

      setState(() {
        _isProcessing = false;
        _statusText = '';
      });

      if (result != null && mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (context) => ItemFormPage(
              visionResult: result,
              entryMode: EntryMode.vision,
            ),
          ),
        );
      }
    } catch (e) {
      setState(() {
        _isProcessing = false;
        _statusText = '识别失败，请检查网络后重试';
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('识别失败，请检查网络后重试')),
        );
      }
    }
  }

  VisionScanResult? _parseAiResponse(String content) {
    try {
      String jsonStr = content.trim();

      // 移除 <think>...</think> 标签及其内容
      jsonStr = jsonStr.replaceAll(RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false), '');

      // 尝试提取 JSON 部分（AI 可能返回 markdown 代码块包裹的 JSON）
      final jsonMatch = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(jsonStr);
      if (jsonMatch != null) {
        jsonStr = jsonMatch.group(1)!.trim();
      }

      // 尝试找到 JSON 对象
      final braceStart = jsonStr.indexOf('{');
      final braceEnd = jsonStr.lastIndexOf('}');
      if (braceStart >= 0 && braceEnd > braceStart) {
        jsonStr = jsonStr.substring(braceStart, braceEnd + 1);
      }

      // 尝试解析 JSON
      try {
        final json = jsonDecode(jsonStr) as Map<String, dynamic>;
        return _parseFromJson(json);
      } catch (_) {
        // JSON 解析失败，尝试解析键值对格式
        return _parseFromKeyValue(content);
      }
    } catch (e) {
      debugPrint('解析 AI 响应失败: $e\n原始内容: $content');
      setState(() {
        _isProcessing = false;
        _statusText = '';
      });
      if (mounted) {
        // 面向用户的友好文案 + 重试/手动录入出口；原始异常与 AI 原始响应
        // 只进 debugPrint，默认折叠不直出（普通用户不需要技术细节）
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('没能识别出物品信息'),
            content: Text(
              'AI 返回的内容格式有些意外，暂时无法解析。\n\n'
              '可以重试一次（识别结果每次可能不同），或改用手动录入。',
              style: AppText.bodyMedium(ctx),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('手动录入'),
              ),
              FilledButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  // 复用当前已压缩图片重新识别（AI 输出每次可能不同）
                  _startRecognition();
                },
                child: const Text('重试识别'),
              ),
            ],
          ),
        );
      }
      return null;
    }
  }

  VisionScanResult _parseFromJson(Map<String, dynamic> json) {
    double? parsePrice(dynamic value) {
      if (value == null) return null;
      if (value is num) return value.toDouble();
      if (value is String) {
        final cleaned = value.replaceAll(RegExp(r'[^\d.]'), '');
        return double.tryParse(cleaned);
      }
      return null;
    }

    return VisionScanResult(
      name: json['name'] as String? ?? '',
      category: json['category'] as String? ?? '其他',
      subcategory: json['subcategory'] as String? ?? '',
      brand: json['brand'] as String? ?? '',
      manufacturer: json['manufacturer'] as String? ?? '',
      spec: json['spec'] as String? ?? '',
      color: json['color'] as String? ?? '',
      price: parsePrice(json['price']),
      description: json['description'] as String? ?? '',
      imagePath: _compressedImagePath ?? '',
      imageFromCamera: _pickedFromCamera,
    );
  }

  VisionScanResult? _parseFromKeyValue(String content) {
    try {
      // 移除 <think>...</think> 标签及其内容
      String text = content.replaceAll(RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false), '');

      final Map<String, String> data = {};
      
      // 按行解析键值对
      final lines = text.split('\n');
      for (final line in lines) {
        final trimmedLine = line.trim();
        if (trimmedLine.isEmpty) continue;
        
        // 匹配 key: value 格式
        final match = RegExp(r'^\s*(\w+)\s*[:：]\s*(.+)$').firstMatch(trimmedLine);
        if (match != null) {
          final key = match.group(1)!.toLowerCase().trim();
          final value = match.group(2)!.trim();
          data[key] = value;
        }
      }

      if (data.isEmpty) {
        return null;
      }

      double? parsePrice(String? value) {
        if (value == null || value.isEmpty) return null;
        final cleaned = value.replaceAll(RegExp(r'[^\d.]'), '');
        return double.tryParse(cleaned);
      }

      return VisionScanResult(
        name: data['name'] ?? '',
        category: data['category'] ?? '其他',
        subcategory: data['subcategory'] ?? '',
        brand: data['brand'] ?? '',
        manufacturer: data['manufacturer'] ?? '',
        spec: data['spec'] ?? '',
        color: data['color'] ?? '',
        price: parsePrice(data['price']),
        description: data['description'] ?? '',
        imagePath: _compressedImagePath ?? '',
      imageFromCamera: _pickedFromCamera,
      );
    } catch (e) {
      debugPrint('解析键值对格式失败: $e');
      return null;
    }
  }
}

class VisionScanResult {
  final String name;
  final String category;
  final String subcategory;
  final String brand;
  final String manufacturer;
  final String spec;
  final String color;
  final double? price;
  final String description;
  final String imagePath;
  final bool imageFromCamera;
  final int? quantity;
  final String? unit;
  // AI聊天录入扩展字段
  final String? location;
  final String? purchaseDate;
  final String? warrantyPeriod;
  final String? warrantyExpireDate;
  final String? productionDate;
  final String? shelfLife;
  final String? expireDate;

  VisionScanResult({
    required this.name,
    required this.category,
    required this.subcategory,
    required this.brand,
    required this.manufacturer,
    required this.spec,
    required this.color,
    this.price,
    required this.description,
    required this.imagePath,
    this.imageFromCamera = false,
    this.quantity,
    this.unit,
    this.location,
    this.purchaseDate,
    this.warrantyPeriod,
    this.warrantyExpireDate,
    this.productionDate,
    this.shelfLife,
    this.expireDate,
  });
}
