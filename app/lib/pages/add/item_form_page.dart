import 'package:flutter/material.dart';
import 'package:image_cropper/image_cropper.dart';

import '../../theme/app_colors.dart';
import 'package:provider/provider.dart';
import 'package:collection/collection.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter/services.dart';
import 'package:cached_network_image/cached_network_image.dart';

import '../../api/api_client.dart';
import '../../api/images_api.dart';
import '../../api/books_api.dart';
import '../../api/book_transport.dart';
import '../../widgets/remote_image.dart';
import '../../widgets/duplicate_check.dart';
import 'package:http/http.dart' as http;
import '../../services/ai_gateway.dart';
import 'dart:convert';
import 'dart:io';
import '../../providers/house_provider.dart';
import '../../providers/space_provider.dart';
import '../../providers/item_provider.dart';
import '../../providers/category_provider.dart';
import '../../providers/tag_provider.dart';
import '../../providers/attribute_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/ai_provider.dart';
import '../../models/models.dart' as models;
import '../../widgets/item_edit_shared.dart';
import 'barcode_scanner_page.dart';
import 'ai_vision_scan_page.dart';
import '../../services/image_rotate.dart';
import 'ai_chat_page.dart';
import 'entry_mode.dart';
import 'entry_defaults_store.dart';
import '../profile/ai_settings_page.dart';
import '../../theme/app_text.dart';
import '../../theme/app_spacing.dart';
part 'form_sections/cover_book.dart';
part 'form_sections/ai_prefill.dart';

class ItemFormPage extends StatefulWidget {
  final BarcodeScanResult? barcodeResult;
  final VisionScanResult? visionResult;
  final VisionScanResult? chatResult;

  /// 进入本页的录入方式：决定「保存继续 / 保存返回」回到哪里。
  /// 表单内临时换数据来源只改填充，不影响本字段。
  final EntryMode entryMode;

  const ItemFormPage({
    super.key,
    this.barcodeResult,
    this.visionResult,
    this.chatResult,
    this.entryMode = EntryMode.manual,
  });

  @override
  State<ItemFormPage> createState() => _ItemFormPageState();
}

class _ItemFormPageState extends State<ItemFormPage> with ItemEditShared, ItemFormCoverBook, ItemAiPrefill {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _quantityController = TextEditingController(text: '1');
  final _unitController = TextEditingController(text: '件');
  final _priceController = TextEditingController();
  final _totalPriceController = TextEditingController();
  final _noteController = TextEditingController();

  String? _selectedCategory;
  String? _selectedCategoryId;
  String? _selectedSubcategoryId;
  String? _selectedSpaceId;
  List<String> _selectedTags = [];
  Map<String, String> _customAttributes = {};

  // ==== G3 共享区块（widgets/item_edit_shared.dart）宿主实现 ====
  @override
  TextEditingController get noteController => _noteController;
  @override
  TextEditingController get priceController => _priceController;
  @override
  TextEditingController get quantityController => _quantityController;
  @override
  TextEditingController get totalPriceController => _totalPriceController;
  @override
  bool get isCalculating => _isCalculating;
  @override
  set isCalculating(bool v) => _isCalculating = v;
  @override
  Map<String, String> get customAttributes => _customAttributes;
  @override
  String? get selectedCategory => _selectedCategory;
  @override
  String? get selectedCategoryId => _selectedCategoryId;
  @override
  List<String> get selectedTags => _selectedTags;
  @override
  String? get selectedSpaceId => _selectedSpaceId;
  @override
  bool get attributeFieldHasKey => true;
  @override
  Future<void> Function(String url)? get onOpenTextLink => null;
  @override
  Widget Function(models.Attribute attribute, String currentValue, List<String> options,
      String targetDateField, String sourceDateField) get durationFieldBuilder => _buildDurationField;
  @override
  void Function(String sourceDateName) get targetDateHook => _tryCalculateTargetDate;
  @override
  Future<void> Function(models.Space space) get onSpacePicked => (space) async {
    setState(() {
      _selectedSpaceId = space.id;
      _onSpaceChanged(space);
      _spaceCarryoverBanner = false;
    });
    _clearFieldError('space');
  };

  // 薄包装器：宿主 build 内调用点保持不变
  Widget _buildTagSection() => buildTagSection();
  Widget _buildNoteField() => buildNoteField();
  Widget _buildPriceSection() => buildPriceSection();
  Widget _buildExtendedInfoSection() => buildExtendedInfoSection();

  String? _imagePath;
  // 刚拍照/选图后尚未上传成功时的本地预览文件
  File? _localPickedFile;
  bool _isRotatingCover = false;
  bool _isCroppingCover = false; // v1.9.4 I11：表单封面裁剪中

  // ISBN 查书兜底状态
  bool _showBookNotFoundHint = false;
  bool _isRetryingBook = false;

  // 防重复提交：保存按钮在 await addItem 期间仍可点击，连点会写出两条记录。
  bool _isSubmitting = false;
  final _lowStockThresholdController = TextEditingController();

  // ---- inline 校验（§6.1-1）：字段级错误，提交时写入，修改对应字段时清除 ----
  Map<String, String> _fieldErrors = {};
  final _nameFieldKey = GlobalKey();
  final _spaceFieldKey = GlobalKey();
  final _categoryFieldKey = GlobalKey();
  final _quantityFieldKey = GlobalKey();

  // ---- 未保存离开保护（§6.1-2）----
  /// 表单基线签名：默认值/沿用值应用完成后快照一次；
  /// 保存继续重置表单后重新快照。扫码/AI 预填不重新快照 → 预填内容受离开保护。
  String? _baselineSignature;
  /// 刚保存成功：本次离开是保存后的正常返回，不再弹确认。
  bool _justSaved = false;

  String _formSignature() {
    final attrs = _customAttributes.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return [
      _nameController.text,
      _quantityController.text,
      _unitController.text,
      _priceController.text,
      _totalPriceController.text,
      _noteController.text,
      _lowStockThresholdController.text,
      _selectedCategory,
      _selectedCategoryId,
      _selectedSubcategoryId,
      _selectedSpaceId,
      _selectedTags.join('|'),
      attrs.map((e) => '${e.key}=${e.value}').join('|'),
      _imagePath,
      _localPickedFile?.path,
    ].join('§');
  }

  void _captureBaseline() {
    _baselineSignature = _formSignature();
    _justSaved = false;
  }

  bool get _hasUnsavedChanges {
    if (_justSaved || _baselineSignature == null) return false;
    return _formSignature() != _baselineSignature;
  }

  /// 未保存离开确认：取消按钮默认焦点，主按钮「放弃修改」用 error 色（不可恢复）。
  Future<bool> _confirmDiscardChanges() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('放弃修改？'),
        content: const Text('当前物品尚未保存，离开后将丢失已填写的内容。'),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('继续编辑'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('放弃修改'),
          ),
        ],
      ),
    );
    return result == true;
  }

  /// 滚动到第一个有错误的字段（布局顺序：名称 → 位置 → 分类 → 数量）。
  void _scrollToFirstError() {
    const order = ['name', 'space', 'category', 'quantity'];
    final keys = {
      'name': _nameFieldKey,
      'space': _spaceFieldKey,
      'category': _categoryFieldKey,
      'quantity': _quantityFieldKey,
    };
    for (final key in order) {
      if (!_fieldErrors.containsKey(key)) continue;
      final fieldContext = keys[key]?.currentContext;
      if (fieldContext != null) {
        Scrollable.ensureVisible(
          fieldContext,
          duration: const Duration(milliseconds: 300),
          alignment: 0.15,
        );
        // U10：文本字段滚动后同步转移输入焦点（requestKeyboard 未聚焦时会自动请求焦点）；
        // 选择器字段只滚动。
        final editable = fieldContext.findAncestorStateOfType<EditableTextState>();
        editable?.requestKeyboard();
      }
      return;
    }
  }

  void _clearFieldError(String key) {
    if (_fieldErrors.containsKey(key)) {
      setState(() => _fieldErrors.remove(key));
    }
  }

  /// 位置是否已确定（空间页上下文 / 沿用上一件 / AI 识别），
  /// 已确定时不再让后续结果或默认逻辑覆盖。
  bool _pinnedSpace = false;

  /// 位置是「沿用上一件」静默带入的（非空间页上下文固定）→ 显示提示条，
  /// 用户可一键取消固定改为手动选择（ux-spec §6.1 P1-3）。
  bool _spaceCarryoverBanner = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initializeDefaults();
    });
  }

  void _initializeDefaults() {
    final houseProvider = context.read<HouseProvider>();
    final categoryProvider = context.read<CategoryProvider>();
    final spaceProvider = context.read<SpaceProvider>();
    final currentHouse = houseProvider.currentHouse;
    final store = EntryDefaultsStore.instance;

    if (currentHouse != null) {
      final otherCategory = categoryProvider.categories.firstWhere(
        (c) => c.name == '其他',
        orElse: () => models.Category(id: '', houseId: currentHouse.id, name: '其他', icon: null, sortOrder: 0, createdAt: DateTime.now()),
      );
      setState(() {
        _selectedCategory = '其他';
        _selectedCategoryId = otherCategory.id;
      });

      // 2) 连续录入沿用上一件的分类（仅同家庭，避免跨家庭串数据）
      if (store.houseId == currentHouse.id && store.categoryId != null) {
        final prevCategory = categoryProvider.categories
            .where((c) => c.id == store.categoryId)
            .firstOrNull;
        if (prevCategory != null) {
          setState(() {
            _selectedCategory = prevCategory.name;
            _selectedCategoryId = prevCategory.id;
            _selectedSubcategoryId = store.subcategoryId;
          });
        }
      }

      // 3) 空间页上下文优先：下钻到某个空间后再录入，位置默认在该空间，
      //    并整批固定（保存动作不会覆盖 store.contextSpaceId）。
      final contextSpace = _resolveContextSpace(spaceProvider, currentHouse.id);
      if (contextSpace != null) {
        setState(() {
          _selectedSpaceId = contextSpace.id;
          _pinnedSpace = true;
        });
        store.contextSpaceId = contextSpace.id;
        // 分类仍是「其他」时套用空间默认分类（与手动选空间一致）
        _onSpaceChanged(contextSpace);
      } else if (store.houseId == currentHouse.id && store.spaceId != null) {
        // 4) 否则沿用上一件实际保存的位置
        final prevSpace = _resolveUsableSpace(spaceProvider, store.spaceId, currentHouse.id);
        if (prevSpace != null) {
          setState(() {
            _selectedSpaceId = prevSpace.id;
            _pinnedSpace = true;
            _spaceCarryoverBanner = true;
          });
        }
      }
    }

    if (widget.barcodeResult != null) {
      _applyBarcodeResult(widget.barcodeResult!);
    }

    if (widget.visionResult != null) {
      _applyVisionResult(widget.visionResult!);
    }

    if (widget.chatResult != null) {
      _applyChatResult(widget.chatResult!);
    }

    // 默认值/沿用值应用完毕，记录表单基线（扫码/AI 预填是异步的，
    // 预填落地后表单与基线不同 → 会被离开保护拦下，符合预期）
    _captureBaseline();
  }

  /// 空间页下钻选中的空间（[SpaceProvider.currentSpace]）。
  /// 只点底部「空间」Tab 不下钻时它是 null，此时维持原有默认逻辑。
  models.Space? _resolveContextSpace(SpaceProvider spaceProvider, String houseId) {
    final current = spaceProvider.currentSpace;
    if (current == null) return null;
    final fresh = spaceProvider.getSpaceById(current.id);
    if (fresh == null) return null;
    if (fresh.houseId != houseId) return null;
    // 回收站等特殊空间不能作为录入位置；「待整理」是合法位置，允许。
    if (fresh.type == 'trash' || fresh.type == 'recycle') return null;
    return fresh;
  }

  /// 校验沿用/带过来的空间 id 是否仍存在且属于当前家庭、不是回收站。
  models.Space? _resolveUsableSpace(
      SpaceProvider spaceProvider, String? spaceId, String houseId) {
    if (spaceId == null) return null;
    final space = spaceProvider.getSpaceById(spaceId);
    if (space == null) return null;
    if (space.houseId != houseId) return null;
    if (space.type == 'trash' || space.type == 'recycle') return null;
    return space;
  }

  /// 二级分类必须属于当前分类：沿用上一件的「小说」后把分类改成「工具」时，
  /// 旧的二级分类 id 不能一起提交（否则数据脏）。
  void _sanitizeSubcategory() {
    final subId = _selectedSubcategoryId;
    if (subId == null) return;
    final categoryId = _selectedCategoryId;
    if (categoryId == null || categoryId.isEmpty) {
      if (mounted) setState(() => _selectedSubcategoryId = null);
      return;
    }
    final subs =
        context.read<CategoryProvider>().getSubcategoriesForCategory(categoryId);
    if (!subs.any((s) => s.id == subId)) {
      if (mounted) setState(() => _selectedSubcategoryId = null);
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _quantityController.dispose();
    _unitController.dispose();
    _priceController.dispose();
    _totalPriceController.dispose();
    _noteController.dispose();
    _lowStockThresholdController.dispose();
    super.dispose();
  }

  Future<void> _navigateToAiVision(BuildContext context) async {
    final aiProvider = context.read<AiProviderProvider>();
    // v1.9.5 K4：本机优先、家庭回退——有效模型 ID 为空才拦
    if (aiProvider.effectiveVisionModelId.isEmpty) {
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

    String? imagePath = _imagePath;
    if (imagePath == null || imagePath.isEmpty) {
      imagePath = await _pickVisionImage(context);
    }

    if (imagePath == null || imagePath.isEmpty) return;

    if (!mounted) return;

    if (_imagePath == null || _imagePath!.isEmpty) {
      setState(() {
        _imagePath = imagePath;
      });
    }

    await _startAiVisionRecognition(imagePath);
  }

  Future<String?> _pickVisionImage(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('拍照'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('从相册选择'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );

    if (source == null) return null;
    final picker = ImagePicker();
    final pickedFile = await picker.pickImage(source: source, maxWidth: 2400, maxHeight: 2400);
    if (pickedFile == null) return null;

    try {
      final appDir = await getApplicationDocumentsDirectory();
      final fileName = '${DateTime.now().millisecondsSinceEpoch}.jpg';
      final targetPath = '${appDir.path}/$fileName';

      await _compressAndSaveImage(pickedFile.path, targetPath);
      return targetPath;
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('图片处理失败，请检查网络后重试')),
        );
      }
      return null;
    }
  }

  Future<void> _startAiVisionRecognition(String imagePath) async {
    final aiProvider = context.read<AiProviderProvider>();
    final categoryProvider = context.read<CategoryProvider>();

    // v1.9.5 K4：本机优先、家庭回退
    final effectiveModelId = aiProvider.effectiveVisionModelId;
    if (effectiveModelId.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('请先在"我的 → AI设置"中配置默认识图模型（本机或家庭公用）')),
        );
      }
      return;
    }
    models.AiProvider provider;
    String modelId;
    final localVisionModel = aiProvider.getModel(effectiveModelId);
    if (localVisionModel != null) {
      modelId = localVisionModel.modelId;
      final localProvider = aiProvider.getProvider(localVisionModel.providerId);
      if (localProvider == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('提供商不存在，请重新配置')),
          );
        }
        return;
      }
      provider = localProvider;
    } else {
      // 家庭公用 AI：轻量 provider（apiKey 空 → AiGateway 走 /api/ai/proxy）
      modelId = effectiveModelId;
      final now = DateTime.now();
      provider = models.AiProvider(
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

    bool dialogOpen = true;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => const AlertDialog(
        content: Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: AppSpacing.lg),
            Text('正在识别物品...'),
          ],
        ),
      ),
    ).then((_) => dialogOpen = false);

    try {
      final imageBytes = await File(imagePath).readAsBytes();
      final base64Image = base64Encode(imageBytes);

      final baseUrl = provider.apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
      final apiPath = provider.apiPath.startsWith('/') ? provider.apiPath : '/${provider.apiPath}';
      final url = Uri.parse('$baseUrl$apiPath');

      final headers = <String, String>{
        'Content-Type': 'application/json',
        'Authorization': 'Bearer ${aiProvider.getEffectiveApiKey(provider)}',
      };

      if (provider.customHeaders.isNotEmpty && provider.customHeaders != '{}') {
        try {
          final custom = jsonDecode(provider.customHeaders) as Map<String, dynamic>;
          custom.forEach((k, v) => headers[k] = v.toString());
        } catch (_) {}
      }

      final categoryNames = categoryProvider.categories.map((c) => c.name).toList();
      final categoryList = categoryNames.isNotEmpty ? categoryNames.join('/') : '食品/药品/美妆/日用品/数码/其他';

      final categorySubcategoryMap = <String, List<String>>{};
      for (final category in categoryProvider.categories) {
        final subs = categoryProvider.getSubcategoriesForCategory(category.id);
        categorySubcategoryMap[category.name] = subs.map((s) => s.name).toList();
      }
      final subcategoryInfo = categorySubcategoryMap.entries
          .where((e) => e.value.isNotEmpty)
          .map((e) => '${e.key}: ${e.value.join('/')}'
          )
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
        timeout: const Duration(seconds: 60),
        provider: provider,
        houseId: houseId,
        builtInKey: provider.builtInApiKey,
        client: http.Client(),
      );

      if (dialogOpen && mounted) {
        dialogOpen = false;
        Navigator.pop(context);
      }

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

      final result = _parseAiVisionResponse(content, imagePath);
      if (result != null && mounted) {
        await _applyVisionResult(result);
        if (mounted) {
          // P3：识别完成反馈带品名摘要（识别到什么一眼可见）。
          final recognizedName = _nameController.text.trim();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(recognizedName.isEmpty ? '识别完成' : '识别完成：$recognizedName'),
            ),
          );
        }
      }
    } catch (e) {
      if (dialogOpen && mounted) {
        dialogOpen = false;
        Navigator.pop(context);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('识别失败，请检查网络后重试')),
        );
      }
    }
  }

  VisionScanResult? _parseAiVisionResponse(String content, String imagePath) {
    try {
      String jsonStr = content.trim();
      jsonStr = jsonStr.replaceAll(RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false), '');
      final jsonMatch = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(jsonStr);
      if (jsonMatch != null) {
        jsonStr = jsonMatch.group(1)!.trim();
      }
      final braceStart = jsonStr.indexOf('{');
      final braceEnd = jsonStr.lastIndexOf('}');
      if (braceStart >= 0 && braceEnd > braceStart) {
        jsonStr = jsonStr.substring(braceStart, braceEnd + 1);
      }
      try {
        final json = jsonDecode(jsonStr) as Map<String, dynamic>;
        return _parseVisionResultFromJson(json, imagePath);
      } catch (_) {
        return _parseVisionResultFromKeyValue(content, imagePath);
      }
    } catch (e) {
      debugPrint('解析 AI 响应失败: $e\n原始内容: $content');
      return null;
    }
  }

  VisionScanResult _parseVisionResultFromJson(Map<String, dynamic> json, String imagePath) {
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
      imagePath: imagePath,
    );
  }

  VisionScanResult? _parseVisionResultFromKeyValue(String content, String imagePath) {
    try {
      String text = content.replaceAll(RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false), '');
      final Map<String, String> data = {};
      final lines = text.split('\n');
      for (final line in lines) {
        final trimmedLine = line.trim();
        if (trimmedLine.isEmpty) continue;
        final match = RegExp(r'^\s*(\w+)\s*[:：]\s*(.+)$').firstMatch(trimmedLine);
        if (match != null) {
          final key = match.group(1)!.toLowerCase().trim();
          final value = match.group(2)!.trim();
          data[key] = value;
        }
      }
      if (data.isEmpty) return null;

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
        imagePath: imagePath,
      );
    } catch (e) {
      debugPrint('解析键值对格式失败: $e');
      return null;
    }
  }

  Future<void> _navigateToScanner(BuildContext context) async {
    // 图书查询已并入主服务（只需登录），这里不再前置拦截；
    // 非图书条码的商品 API 门禁由扫码页内部处理。
    final result = await Navigator.push<BarcodeScanResult>(
      context,
      MaterialPageRoute(
        builder: (context) => const BarcodeScannerPage(allowDeepLink: false),
      ),
    );

    if (result != null && mounted) {
      await _applyBarcodeResult(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('录入物品'),
        actions: [
          IconButton(
            icon: const Icon(Icons.camera_alt_outlined),
            tooltip: 'AI识图',
            onPressed: () => _navigateToAiVision(context),
          ),
          IconButton(
            icon: const Icon(Icons.qr_code_scanner_outlined),
            tooltip: '扫码录入',
            onPressed: () => _navigateToScanner(context),
          ),
        ],
      ),
      // 未保存离开保护（§6.1-2）：系统返回与 AppBar 返回都走这里；
      // 保存后的程序化 pop 由 _justSaved 直接放行。
      body: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop) return;
          if (!_hasUnsavedChanges) {
            Navigator.of(context).pop();
            return;
          }
          final discard = await _confirmDiscardChanges();
          if (discard && mounted) {
            Navigator.of(context).pop();
          }
        },
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            children: [
              if (_fieldErrors.isNotEmpty) _buildErrorSummaryBar(),
              if (_fieldErrors.isNotEmpty) const SizedBox(height: AppSpacing.lg),
              if (_showBookNotFoundHint) _buildBookNotFoundHint(),
              if (_showBookNotFoundHint) const SizedBox(height: AppSpacing.lg),
              if (_spaceCarryoverBanner && _selectedSpaceId != null)
                _buildCarryoverSpaceBanner(),
              if (_spaceCarryoverBanner && _selectedSpaceId != null)
                const SizedBox(height: AppSpacing.lg),
              _buildBasicInfoSection(),
              const SizedBox(height: AppSpacing.lg),
              _buildExtendedInfoSection(),
              const SizedBox(height: 100),
            ],
          ),
        ),
      ),
      bottomNavigationBar: _buildSubmitButton(),
    );
  }

  /// 顶部校验汇总条（§6.1-1）：点击滚到第一个错误字段。
  Widget _buildErrorSummaryBar() {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      // U10：汇总条可点击，补 button 语义供读屏识别。
      button: true,
      child: Material(
      color: scheme.errorContainer,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: _scrollToFirstError,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
          child: Row(
            children: [
              Icon(Icons.error_outline, size: 20, color: scheme.onErrorContainer),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  '有 ${_fieldErrors.length} 项需要修改',
                  style: AppText.bodyMedium(context).copyWith(color: scheme.onErrorContainer, fontWeight: FontWeight.w500),
                ),
              ),
              Icon(Icons.arrow_upward_outlined, size: 18, color: scheme.onErrorContainer),
            ],
          ),
        ),
      ),
      ),
    );
  }

  /// 位置沿用提示条（P1-3）：warning 提示点 + surfaceContainerLow 底，
  /// 「取消固定」清空位置并解除钉住，改为用户手动选择。
  Widget _buildCarryoverSpaceBanner() {
    final spaceProvider = context.read<SpaceProvider>();
    final space = spaceProvider.spaces
        .where((s) => s.id == _selectedSpaceId)
        .firstOrNull;
    final name = space?.name ?? '上一件的位置';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 6),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: AppColors.of(context).warning,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              '位置沿用「$name」',
              style: AppText.bodySmall(context),
            ),
          ),
          TextButton(
            onPressed: () {
              setState(() {
                _spaceCarryoverBanner = false;
                _pinnedSpace = false;
                _selectedSpaceId = null;
              });
            },
            style: TextButton.styleFrom(
              // U10：命中区 ≥48dp（契约 §5.2），避免紧凑密度下点不中。
              minimumSize: const Size(64, 48),
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            ),
            child: Text(
              '取消固定',
              style: AppText.labelSmall(context).copyWith(
                color: AppColors.of(context).warning,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBasicInfoSection() {
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '基本信息',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: AppSpacing.lg),
            _buildCoverSection(),
            const SizedBox(height: AppSpacing.lg),
            _buildNameField(),
            const SizedBox(height: AppSpacing.lg),
            _buildLocationSelector(),
            const SizedBox(height: AppSpacing.lg),
            _buildCategorySelector(),
            const SizedBox(height: AppSpacing.lg),
            _buildSubcategorySelector(),
            const SizedBox(height: AppSpacing.lg),
            _buildQuantitySection(),
            const SizedBox(height: AppSpacing.lg),
            _buildLowStockReminderSection(),
            const SizedBox(height: AppSpacing.lg),
            _buildPriceSection(),
            const SizedBox(height: AppSpacing.lg),
            _buildTagSection(),
            const SizedBox(height: AppSpacing.lg),
            _buildNoteField(),
          ],
        ),
      ),
    );
  }

  Widget _buildNameField() {
    return TextFormField(
      key: _nameFieldKey,
      controller: _nameController,
      decoration: InputDecoration(
        hintText: '物品名称',
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        prefixIcon: const Icon(Icons.inventory_2_outlined),
        errorText: _fieldErrors['name'],
        // 契约 §6.1：错误文本 error 色 ≥14sp
        errorStyle: AppText.bodyMedium(context),
      ),
      onChanged: (_) => _clearFieldError('name'),
      validator: (value) {
        if (value == null || value.isEmpty) {
          return '请输入物品名称';
        }
        return null;
      },
    );
  }

  Widget _buildCategorySelector() {
    return Consumer2<CategoryProvider, HouseProvider>(
      builder: (context, categoryProvider, houseProvider, _) {
        final currentHouse = houseProvider.currentHouse;
        if (currentHouse == null) return const SizedBox();

        return Column(
          key: _categoryFieldKey,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('分类 *', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: categoryProvider.categories.map((category) {
                final isSelected = _selectedCategory == category.name;
                return FilterChip(
                  label: Text(category.name),
                  selected: isSelected,
                  showCheckmark: false,
                  onSelected: (selected) {
                    setState(() {
                      if (selected) {
                        if (category.name != _selectedCategory) {
                          _selectedSubcategoryId = null;
                        }
                        _selectedCategory = category.name;
                        _selectedCategoryId = category.id;
                        categoryProvider.loadSubcategories(category.id);
                      }
                    });
                    _clearFieldError('category');
                  },
                );
              }).toList(),
            ),
            if (_fieldErrors['category'] != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                _fieldErrors['category']!,
                style: AppText.bodyMedium(context).copyWith(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _buildSubcategorySelector() {
    return Consumer2<CategoryProvider, HouseProvider>(
      builder: (context, categoryProvider, houseProvider, _) {
        if (_selectedCategoryId == null || _selectedCategoryId!.isEmpty) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('二级分类（选填）', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
              const SizedBox(height: AppSpacing.sm),
              Text('请先选择分类', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ],
          );
        }

        final subcategories = categoryProvider.getSubcategoriesForCategory(_selectedCategoryId!);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('二级分类（选填）', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                const Spacer(),
                TextButton.icon(
                  onPressed: () async {
                    final newName = await _showAddSubcategoryDialog(context, categoryProvider, houseProvider.currentHouse);
                    if (newName != null && newName.isNotEmpty) {
                      // Auto-select the newly added subcategory
                      final subs = categoryProvider.getSubcategoriesForCategory(_selectedCategoryId!);
                      final newSub = subs.firstWhereOrNull((s) => s.name == newName);
                      setState(() {
                        _selectedSubcategoryId = newSub?.id;
                      });
                    }
                  },
                  icon: const Icon(Icons.add_outlined, size: 16),
                  label: const Text('添加'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            if (subcategories.isEmpty)
              Text('暂无二级分类', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant))
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: subcategories.map((subcategory) {
                  final isSelected = _selectedSubcategoryId == subcategory.id;
                  return FilterChip(
                    label: Text(subcategory.name),
                    selected: isSelected,
                    showCheckmark: false,
                    onSelected: (selected) {
                      setState(() {
                        _selectedSubcategoryId = selected ? subcategory.id : null;
                      });
                    },
                  );
                }).toList(),
              ),
          ],
        );
      },
    );
  }

  Future<String?> _showAddSubcategoryDialog(
    BuildContext context,
    CategoryProvider categoryProvider,
    models.House? currentHouse,
  ) async {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('添加二级分类'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            hintText: '请输入二级分类名称',
          ),
          autofocus: true,
          onSubmitted: (value) {
            if (value.trim().isNotEmpty) {
              Navigator.pop(context, value.trim());
            }
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              final name = controller.text.trim();
              if (name.isEmpty) return;

              if (currentHouse != null && _selectedCategoryId != null) {
                try {
                  await categoryProvider.addSubcategory(
                    categoryId: _selectedCategoryId!,
                    name: name,
                  );
                } catch (e) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: const Text('添加失败，请稍后重试'),
                      backgroundColor: Theme.of(context).colorScheme.error,
                    ),
                  );
                  return;
                }
              }
              if (context.mounted) Navigator.pop(context, name);
            },
            child: const Text('添加'),
          ),
        ],
      ),
    );
  }

  Widget _buildLocationSelector() {
    return Consumer2<SpaceProvider, HouseProvider>(
      builder: (context, spaceProvider, houseProvider, _) {
        final currentHouse = houseProvider.currentHouse;
        if (currentHouse == null) {
          return const SizedBox();
        }

        final spaces = spaceProvider.spaces
            .where((s) => s.houseId == currentHouse.id && s.type != 'trash')
            .toList();

        if (spaces.isEmpty) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('位置 *', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
              const SizedBox(height: AppSpacing.sm),
              Text('暂无可选空间，请先创建空间', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ],
          );
        }

        // Set default space if not selected
        if (_selectedSpaceId == null) {
          final pendingSpace = spaceProvider.getPendingSpace(currentHouse.id);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _selectedSpaceId == null) {
              setState(() {
                _selectedSpaceId = pendingSpace?.id ?? spaces.first.id;
              });
            }
          });
        }

        final selectedSpace = _selectedSpaceId != null
            ? spaceProvider.getSpaceById(_selectedSpaceId)
            : null;
        final spacePath = selectedSpace != null
            ? spaceProvider.getSpacePath(selectedSpace, includeSelf: true)
            : '请选择位置';

        return Column(
          key: _spaceFieldKey,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('位置 *', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: AppSpacing.sm),
            InkWell(
              onTap: () => showSpacePickerBottomSheet(spaceProvider, currentHouse.id),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 14),
                decoration: BoxDecoration(
                  border: Border.all(
                    color: _fieldErrors.containsKey('space')
                        ? Theme.of(context).colorScheme.error
                        : Theme.of(context).colorScheme.outlineVariant,
                  ),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.place_outlined, size: 20),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        spacePath,
                        style: AppText.bodyMedium(context).copyWith(color: selectedSpace != null ? null : Theme.of(context).colorScheme.outline),
                      ),
                    ),
                    const Icon(Icons.arrow_drop_down_outlined),
                  ],
                ),
              ),
            ),
            if (_fieldErrors['space'] != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                _fieldErrors['space']!,
                style: AppText.bodyMedium(context).copyWith(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        );
      },
    );
  }

  void _onSpaceChanged(models.Space space) {
    // Auto-fill category from space's default category
    if (space.defaultCategoryId != null && space.defaultCategoryId!.isNotEmpty) {
      final categoryProvider = context.read<CategoryProvider>();
      final currentCategory = _selectedCategory;
      // Only auto-fill if current category is "其他"
      if (currentCategory == '其他' || currentCategory == null) {
        final defaultCategory = categoryProvider.categories
            .where((c) => c.id == space.defaultCategoryId)
            .firstOrNull;
        if (defaultCategory != null) {
          setState(() {
            _selectedCategory = defaultCategory.name;
            _selectedCategoryId = defaultCategory.id;
            _selectedSubcategoryId = null;
          });
          categoryProvider.loadSubcategories(defaultCategory.id);
        }
      }
    }
  }

  Widget _buildQuantitySection() {
    return Row(
      key: _quantityFieldKey,
      children: [
        Expanded(
          flex: 3,
          child: TextFormField(
            controller: _quantityController,
            decoration: InputDecoration(
              hintText: '数量',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              prefixIcon: const Icon(Icons.numbers_outlined),
              errorText: _fieldErrors['quantity'],
              errorStyle: AppText.bodyMedium(context),
            ),
            keyboardType: TextInputType.number,
            validator: (value) {
              if (value == null || value.isEmpty) {
                return '请输入数量';
              }
              if (int.tryParse(value) == null || int.parse(value) <= 0) {
                return '请输入有效的数量';
              }
              return null;
            },
            onChanged: (value) {
              _clearFieldError('quantity');
              if (_isCalculating) return;
              _isCalculating = true;
              setState(() {
                final quantity = int.tryParse(value) ?? 0;
                final price = double.tryParse(_priceController.text);
                if (price != null && quantity > 0) {
                  _totalPriceController.text = (price * quantity).toStringAsFixed(2);
                }
              });
              _isCalculating = false;
            },
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          flex: 2,
          child: _buildUnitSelector(),
        ),
      ],
    );
  }

  final List<String> _commonUnits = ['件', '个', '瓶', '盒', '箱', '包', '袋', '罐', '支', '本', '台', '套'];

  Widget _buildUnitSelector() {
    final isInCommonUnits = _commonUnits.contains(_unitController.text);
    
    return DropdownButtonFormField<String>(
      value: isInCommonUnits ? _unitController.text : null,
      decoration: InputDecoration(
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 15),
      ),
      hint: Text(_unitController.text.isNotEmpty ? _unitController.text : '单位'),
      items: [
        ..._commonUnits.map((unit) => DropdownMenuItem<String>(
              value: unit,
              child: SizedBox(
                width: 70,
                child: Text(unit, textAlign: TextAlign.center),
              ),
            )),
        const DropdownMenuItem<String>(
          value: '_custom',
          child: SizedBox(
            width: 70,
            child: Text('自定义...', textAlign: TextAlign.center),
          ),
        ),
      ],
      onChanged: (value) async {
        if (value == '_custom') {
          final customUnit = await _showCustomUnitDialog();
          if (customUnit != null && customUnit.isNotEmpty) {
            setState(() {
              _unitController.text = customUnit;
            });
          }
        } else if (value != null) {
          setState(() {
            _unitController.text = value;
          });
        }
      },
      menuMaxHeight: 200,
      isExpanded: true,
    );
  }

  Widget _buildLowStockReminderSection() {
    return TextFormField(
      controller: _lowStockThresholdController,
      decoration: InputDecoration(
        hintText: '最低库存阈值（选填）',
        helperText: '数量小于等于该值时提醒',
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        prefixIcon: const Icon(Icons.notifications_none_outlined),
      ),
      keyboardType: TextInputType.number,
      validator: (value) {
        if (value != null && value.isNotEmpty) {
          final threshold = int.tryParse(value);
          if (threshold == null || threshold < 0) {
            return '请输入有效的非负整数';
          }
        }
        return null;
      },
    );
  }

  Future<String?> _showCustomUnitDialog() async {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('自定义单位'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            hintText: '请输入单位',
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  bool _isCalculating = false;

  Widget _buildDurationField(models.Attribute attribute, String currentValue, List<String> options, String targetDateField, String sourceDateField) {
    final valueParts = currentValue.split('|');
    final durationValue = valueParts.length > 0 ? valueParts[0] : '';
    final selectedUnit = valueParts.length > 1 ? valueParts[1] : options.first;

    void _updateTargetDate() {
      if (targetDateField.isEmpty || sourceDateField.isEmpty) return;
      
      final sourceDateAttr = _findAttributeByName(sourceDateField);
      final targetDateAttr = _findAttributeByName(targetDateField);
      
      if (sourceDateAttr == null || targetDateAttr == null) return;
      
      final sourceDateStr = _customAttributes[sourceDateAttr.id];
      if (sourceDateStr == null || sourceDateStr.isEmpty) return;
      
      final durationStr = _customAttributes[attribute.id];
      if (durationStr == null || durationStr.isEmpty) return;
      
      final durationParts = durationStr.split('|');
      if (durationParts.length < 2) return;
      
      final duration = int.tryParse(durationParts[0]);
      if (duration == null || duration <= 0) return;
      
      final durationUnit = durationParts[1];
      
      try {
        final sourceDate = DateTime.parse(sourceDateStr);
        DateTime targetDate;
        
        switch (durationUnit) {
          case '月':
            targetDate = DateTime(sourceDate.year, sourceDate.month + duration, sourceDate.day);
            break;
          case '年':
            targetDate = DateTime(sourceDate.year + duration, sourceDate.month, sourceDate.day);
            break;
          default:
            targetDate = sourceDate.add(Duration(days: duration));
        }
        
        setState(() {
          _customAttributes[targetDateAttr.id] = formatDate(targetDate);
        });
      } catch (_) {
        // 日期解析失败
      }
    }

    return Row(
      children: [
        Expanded(
          flex: 2,
          child: TextFormField(
            initialValue: durationValue,
            decoration: InputDecoration(
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
            ),
            keyboardType: TextInputType.number,
            onChanged: (value) {
              final parts = _customAttributes[attribute.id]?.split('|') ?? [];
              final currentUnit = parts.length > 1 ? parts[1] : selectedUnit;
              _customAttributes[attribute.id] = '$value|$currentUnit';
              _updateTargetDate();
            },
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          flex: 1,
          child: DropdownButtonFormField<String>(
            value: selectedUnit,
            decoration: InputDecoration(
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
            ),
            items: options.map((opt) => DropdownMenuItem<String>(
              value: opt,
              child: Text(opt),
            )).toList(),
            onChanged: (value) {
              if (value != null) {
                final parts = _customAttributes[attribute.id]?.split('|') ?? [];
                final currentDuration = parts.isNotEmpty ? parts[0] : durationValue;
                _customAttributes[attribute.id] = '$currentDuration|$value';
                _updateTargetDate();
              }
            },
          ),
        ),
      ],
    );
  }

  models.Attribute? _findAttributeByName(String name) {
    final attributeProvider = Provider.of<AttributeProvider>(context, listen: false);
    final houseProvider = Provider.of<HouseProvider>(context, listen: false);

    if (houseProvider.currentHouse == null) return null;

    return attributeProvider.attributes.firstWhere(
      (a) => a.name == name,
      orElse: () => models.Attribute(
        id: '',
        houseId: houseProvider.currentHouse!.id,
        name: '',
        type: '',
        hint: null,
        options: null,
        required: false,
        sortOrder: 0,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    );
  }

  void _tryCalculateTargetDate(String sourceDateName) {
    String? durationName;
    String? targetDateName;
    
    if (sourceDateName == '生产日期') {
      durationName = '保质期';
      targetDateName = '过期日期';
    } else if (sourceDateName == '购买日期') {
      durationName = '保修期';
      targetDateName = '过保日期';
    }
    
    if (durationName == null || targetDateName == null) return;
    
    final sourceDateAttr = _findAttributeByName(sourceDateName);
    final durationAttr = _findAttributeByName(durationName);
    final targetDateAttr = _findAttributeByName(targetDateName);
    
    if (sourceDateAttr == null || durationAttr == null || targetDateAttr == null) return;
    
    final sourceDateStr = _customAttributes[sourceDateAttr.id];
    final durationStr = _customAttributes[durationAttr.id];
    
    if (sourceDateStr == null || sourceDateStr.isEmpty) return;
    if (durationStr == null || durationStr.isEmpty) return;
    
    final durationParts = durationStr.split('|');
    if (durationParts.length < 2) return;
    
    final duration = int.tryParse(durationParts[0]);
    if (duration == null || duration <= 0) return;
    
    final durationUnit = durationParts[1];
    
    try {
      final sourceDate = DateTime.parse(sourceDateStr);
      DateTime targetDate;
      
      switch (durationUnit) {
        case '月':
          targetDate = DateTime(sourceDate.year, sourceDate.month + duration, sourceDate.day);
          break;
        case '年':
          targetDate = DateTime(sourceDate.year + duration, sourceDate.month, sourceDate.day);
          break;
        default:
          targetDate = sourceDate.add(Duration(days: duration));
      }
      
      setState(() {
        _customAttributes[targetDateAttr.id] = formatDate(targetDate);
      });
    } catch (_) {
      // 日期解析失败
    }
  }

  Widget _buildSubmitButton() {
    // 主次对调（§6.1-4）：右 = 「保存继续」FilledButton 主按钮（高频，内嵌进度），
    // 左 = 「保存返回」OutlinedButton 次按钮；提交中两按钮禁用。
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _isSubmitting ? null : () => _submitForm(stayOnPage: false),
              icon: const Icon(Icons.save_outlined),
              label: const Text('保存返回'),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: FilledButton.icon(
              onPressed: _isSubmitting ? null : () => _submitForm(stayOnPage: true),
              icon: _isSubmitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined),
              label: const Text('保存继续'),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 必填项校验（§6.1-1）：返回字段级错误（key → 提示文案），
  /// 由调用方写入 _fieldErrors 显示为 inline 文本 + 顶部汇总。
  /// 位置缺失时沿用原逻辑先尝试自动补默认空间。
  Map<String, String> _resolveAndValidateFields() {
    final errors = <String, String>{};

    // 验证物品名称
    if (_nameController.text.trim().isEmpty) {
      errors['name'] = '请输入物品名称';
    }

    // 验证分类
    if (_selectedCategory == null || _selectedCategory!.isEmpty) {
      errors['category'] = '请选择物品分类';
    }

    // 验证位置（先沿用原逻辑自动补默认空间）
    if (_selectedSpaceId == null || _selectedSpaceId!.isEmpty) {
      final houseProvider = Provider.of<HouseProvider>(context, listen: false);
      final spaceProvider = Provider.of<SpaceProvider>(context, listen: false);
      final currentHouse = houseProvider.currentHouse;

      if (currentHouse != null) {
        final pendingSpace = spaceProvider.getPendingSpace(currentHouse.id);
        if (pendingSpace != null) {
          _selectedSpaceId = pendingSpace.id;
        } else {
          final spaces = spaceProvider.spaces
              .where((s) => s.houseId == currentHouse.id && s.type != 'trash')
              .toList();
          if (spaces.isNotEmpty) {
            _selectedSpaceId = spaces.first.id;
          }
        }
      }

      if (_selectedSpaceId == null || _selectedSpaceId!.isEmpty) {
        errors['space'] = '请选择物品位置';
      }
    }

    // 验证数量
    final quantity = int.tryParse(_quantityController.text);
    if (quantity == null || quantity <= 0) {
      errors['quantity'] = '请输入有效的物品数量（大于0）';
    }

    return errors;
  }

  Future<void> _submitForm({required bool stayOnPage}) async {
    // 防止连点/异步期间二次提交：整段提交过程持锁，结束（含异常）后释放。
    if (_isSubmitting) return;
    if (!mounted) return;
    setState(() => _isSubmitting = true);

    try {
      await _submitFormLocked(stayOnPage: stayOnPage);
    } finally {
      if (mounted && _isSubmitting) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  Future<void> _submitFormLocked({required bool stayOnPage}) async {
    debugPrint('[_submitForm] _selectedSubcategoryId: $_selectedSubcategoryId');
    debugPrint('[_submitForm] _selectedCategoryId: $_selectedCategoryId');

    final fieldErrors = _resolveAndValidateFields();
    if (mounted) {
      setState(() => _fieldErrors = fieldErrors);
    }
    if (fieldErrors.isNotEmpty) {
      // inline 校验：错误已在字段下方 + 顶部汇总条，滚动到第一个错误字段，
      // 不再合并成 SnackBar（§6.1-1）
      _scrollToFirstError();
      return;
    }

    if (!_formKey.currentState!.validate()) {
      return;
    }

    final houseProvider = context.read<HouseProvider>();
    final itemProvider = context.read<ItemProvider>();
    final tagProvider = context.read<TagProvider>();
    final currentHouse = houseProvider.currentHouse;

    if (currentHouse == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先选择一个家庭')),
      );
      return;
    }

    // v1.7.7 同空间同名/同条码查重：命中弹非阻断确认框，
    // 「查看已有」跳详情并中断本次保存，「仍要添加」放行。
    final dupDecision = await guardDuplicateAdd(
      context,
      houseId: currentHouse.id,
      spaceId: _selectedSpaceId!,
      name: _nameController.text,
      barcode: widget.barcodeResult?.barcode,
    );
    if (dupDecision == DuplicateDecision.viewExisting || !mounted) return;

    // 自动同步新标签到数据库
    if (_selectedTags.isNotEmpty) {
      final existingTagNames = tagProvider.tags.map((t) => t.name).toList();
      for (final tagName in _selectedTags) {
        if (!existingTagNames.contains(tagName)) {
          await tagProvider.addTag(houseId: currentHouse.id, name: tagName);
        }
      }
    }

    // 获取过期日期和过保日期
    DateTime? expireDate;
    DateTime? warrantyExpireDate;

    if (_selectedCategory != null) {
      final expireDateAttr = _findAttributeByName('过期日期');
      final warrantyExpireDateAttr = _findAttributeByName('过保日期');

      if (expireDateAttr != null && expireDateAttr.id.isNotEmpty) {
        final expireDateStr = _customAttributes[expireDateAttr.id];
        if (expireDateStr != null && expireDateStr.isNotEmpty) {
          try {
            expireDate = DateTime.parse(expireDateStr);
          } catch (_) {
            // 解析失败时忽略
          }
        }
      }

      if (warrantyExpireDateAttr != null && warrantyExpireDateAttr.id.isNotEmpty) {
        final warrantyExpireDateStr = _customAttributes[warrantyExpireDateAttr.id];
        if (warrantyExpireDateStr != null && warrantyExpireDateStr.isNotEmpty) {
          try {
            warrantyExpireDate = DateTime.parse(warrantyExpireDateStr);
          } catch (_) {
            // 解析失败时忽略
          }
        }
      }
    }

    final finalExpireDate = expireDate ?? warrantyExpireDate;
    final expireDateSource = expireDate != null
        ? 'expire'
        : (warrantyExpireDate != null ? 'warranty' : null);

    final thresholdText = _lowStockThresholdController.text.trim();
    if (thresholdText.isNotEmpty) {
      final threshold = int.tryParse(thresholdText);
      if (threshold != null && threshold >= 0) {
        _customAttributes['_low_stock_threshold'] = threshold.toString();
      }
    }

    await itemProvider.addItem(
      houseId: currentHouse.id,
      spaceId: _selectedSpaceId!,
      name: _nameController.text,
      quantity: int.tryParse(_quantityController.text) ?? 1,
      unit: _unitController.text.isNotEmpty ? _unitController.text : '件',
      price: _priceController.text.isNotEmpty
          ? double.tryParse(_priceController.text)
          : null,
      category: _selectedCategory ?? '其他',
      categoryId: _selectedCategoryId,
      subcategoryId: _selectedSubcategoryId,
      tags: _selectedTags.isNotEmpty ? _selectedTags : null,
      imagePath: _imagePath,
      note: _noteController.text.isNotEmpty ? _noteController.text : null,
      expireDate: finalExpireDate,
      customAttributes: _customAttributes.isNotEmpty ? _customAttributes : null,
      expireDateSource: expireDateSource,
    );

    if (!mounted) return;

    // 记录本件的位置/分类，供连续录入的下一件沿用。
    // contextSpaceId（空间页上下文）不在这里更新——它整批固定。
    EntryDefaultsStore.instance.save(
      houseId: currentHouse.id,
      spaceId: _selectedSpaceId,
      category: _selectedCategory,
      categoryId: _selectedCategoryId,
      subcategoryId: _selectedSubcategoryId,
    );

    // 保存反馈（P1-6）：含物品名/数量。
    final savedName = _nameController.text.trim();
    final savedQty = int.tryParse(_quantityController.text) ?? 1;
    final savedHint = savedName.isEmpty
        ? '物品添加成功'
        : '已添加「$savedName」× $savedQty';
    // 静默保存路径（扫码/识图连续录入）经 store 传递给目标页做页面内提示
    EntryDefaultsStore.instance.lastSavedHint = savedHint;

    // 扫码/识图「保存继续」会立刻返回上一页，此时弹提示会浮在相机取景上遮挡
    final silent = stayOnPage &&
        (widget.entryMode == EntryMode.barcode ||
            widget.entryMode == EntryMode.vision);
    // 保存成功：本次因保存触发的 pop / pushReplacement 直接放行离开保护
    _justSaved = true;
    if (!silent) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(savedHint),
          duration: const Duration(milliseconds: 2500),
        ),
      );
    }

    if (stayOnPage) {
      switch (widget.entryMode) {
        case EntryMode.barcode:
          // 由录入页的扫码循环重新打开相机扫下一件
          // （savedHint 留在 store，扫码页读取后自行清空）
          Navigator.pop(context, ContinueSignal.next);
          return;
        case EntryMode.chat:
          // 回原聊天页继续描述下一件（保留聊天历史）
          Navigator.pop(context, ContinueSignal.next);
          return;
        case EntryMode.vision:
          // 回识图页继续识别下一件。本路由本来就是识图页替换出来的，
          // 直接替换即可，不要 pop（否则会回到录入入口页）。
          // 不清 store：新表单还要沿用上一件的位置/分类。
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (context) => AiVisionScanPage(successHint: savedHint),
            ),
          );
          return;
        case EntryMode.manual:
          _resetFormForContinue();
          return;
      }
    }

    // 保存返回：结束本批，清掉沿用值
    EntryDefaultsStore.instance.clear();
    if (widget.entryMode == EntryMode.vision) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (context) => AiVisionScanPage(successHint: savedHint),
        ),
      );
    } else {
      Navigator.pop(context, ContinueSignal.done);
    }
  }

  /// 手动录入的「保存继续」：原地清空表单，保留位置/分类/二级分类。
  void _resetFormForContinue() {
    final savedSpaceId = _selectedSpaceId;
    final savedCategory = _selectedCategory;
    final savedCategoryId = _selectedCategoryId;
    final savedSubcategoryId = _selectedSubcategoryId;

    _nameController.clear();
    _quantityController.text = '1';
    _unitController.text = '件';
    _priceController.clear();
    _totalPriceController.clear();
    _noteController.clear();

    setState(() {
      _selectedSpaceId = savedSpaceId;
      _selectedCategory = savedCategory;
      _selectedCategoryId = savedCategoryId;
      _selectedSubcategoryId = savedSubcategoryId;
      _selectedTags = [];
      _customAttributes = {};
      _imagePath = null;
      _localPickedFile = null;
      _lowStockThresholdController.clear();
      // 上一件是「查书未找到」时，提示卡片不能带到下一件
      _showBookNotFoundHint = false;
      _isRetryingBook = false;
      _fieldErrors = {};
    });
    _sanitizeSubcategory();
    // 表单已清空并保留沿用值，重拍基线作为下一件的「干净状态」
    _captureBaseline();
  }

}
