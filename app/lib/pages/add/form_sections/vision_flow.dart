// v1.9.12 P1-b：AI 识图与扫码录入链路。
// part of item_form_page.dart（同一 library）；方法体逐行原样搬移，逻辑零变化。
part of '../item_form_page.dart';

mixin ItemFormVisionFlow on State<ItemFormPage> {
  // ==== 宿主 State 私有字段（同库字段满足抽象声明）====
  String? get _imagePath;
  set _imagePath(String? v);
  TextEditingController get _nameController;
  // ==== 跨分节 / 宿主方法（analyzer 不追踪 part 间调用，ignore unused）====
  // ignore: unused_element
  Future<void> _applyBarcodeResult(BarcodeScanResult result);
  // ignore: unused_element
  Future<void> _applyVisionResult(VisionScanResult result);
  // ignore: unused_element
  Future<void> _compressAndSaveImage(String sourcePath, String targetPath);
  // ignore: unused_element
  VisionScanResult? _parseAiVisionResponse(String content, String source);
  Future<void> _navigateToAiVision(BuildContext context) async {
    final aiProvider = context.read<AiProviderProvider>();
    final family = context.read<FamilyAiProvider>();
    // v1.11.1（坑 D）：按识图线路勾选组候选链，不再用 effectiveVisionModelId 硬判决。
    final candidates = AiCandidateChain.build(
      task: AiCandidateTask.vision,
      aiProvider: aiProvider,
      family: family,
    );
    if (candidates.isEmpty) {
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(AiCandidateChain.emptyReason(
              task: AiCandidateTask.vision,
              ai: aiProvider,
              family: family,
            )),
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
    final family = context.read<FamilyAiProvider>();
    final categoryProvider = context.read<CategoryProvider>();

    // v1.11.1（坑 D）：按识图线路勾选组候选链，不再用 effectiveVisionModelId 硬判决。
    final candidates = AiCandidateChain.build(
      task: AiCandidateTask.vision,
      aiProvider: aiProvider,
      family: family,
    );
    if (candidates.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AiCandidateChain.emptyReason(
              task: AiCandidateTask.vision,
              ai: aiProvider,
              family: family,
            )),
          ),
        );
      }
      return;
    }
    final houseId = context.read<HouseProvider>().currentHouse?.id;

    bool dialogOpen = true;
    // 回落后对话框文案实时更新（坑 C：最坏 3 分钟，不显示档位用户会以为卡死）。
    final progressText = ValueNotifier<String>('正在识别物品...');
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => ValueListenableBuilder<String>(
        valueListenable: progressText,
        builder: (context, text, _) => AlertDialog(
          content: Row(
            children: [
              const CircularProgressIndicator(),
              const SizedBox(width: AppSpacing.lg),
              Expanded(child: Text(text)),
            ],
          ),
        ),
      ),
    ).then((_) => dialogOpen = false);

    try {
      final imageBytes = await File(imagePath).readAsBytes();
      final base64Image = base64Encode(imageBytes);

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

      // 候选按 (provider, modelId, type) 重建请求：vision 链候选均为 vision 型，
      // body 结构一致（带 base64 图）；但 provider 可能本机/家庭，url + headers 不同。
      Uri urlBuilder(AiCandidate c) {
        final baseUrl = c.provider.apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
        final apiPath = c.provider.apiPath.startsWith('/') ? c.provider.apiPath : '/${c.provider.apiPath}';
        return Uri.parse('$baseUrl$apiPath');
      }
      Map<String, String> headersBuilder(AiCandidate c) {
        final headers = <String, String>{
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${aiProvider.getEffectiveApiKey(c.provider)}',
        };
        if (c.provider.customHeaders.isNotEmpty && c.provider.customHeaders != '{}') {
          try {
            final custom = jsonDecode(c.provider.customHeaders) as Map<String, dynamic>;
            custom.forEach((k, v) => headers[k] = v.toString());
          } catch (_) {}
        }
        return headers;
      }
      String bodyBuilder(AiCandidate c) => jsonEncode({
            'model': c.modelId,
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

      VisionScanResult? lastResult;
      final client = http.Client();
      final response = await AiGateway.postCompletionWithFallback(
        candidates: candidates,
        houseId: houseId,
        client: client,
        timeout: const Duration(seconds: 60),
        urlBuilder: urlBuilder,
        headersBuilder: headersBuilder,
        bodyBuilder: bodyBuilder,
        parseOk: (r) {
          if (r.statusCode != 200) return false;
          lastResult = _parseAiVisionResponse(_extractVisionContent(r.body), imagePath);
          return lastResult != null;
        },
        enabled: aiProvider.fallbackEnabled,
        onAttempt: (i, total, c) {
          if (i > 0) {
            progressText.value = '正在尝试备用源 ${i + 1}/$total（${_visionSourceLabel(c)}）...';
          }
        },
      ).whenComplete(client.close);

      if (dialogOpen && mounted) {
        dialogOpen = false;
        Navigator.pop(context);
      }

      if (response.statusCode != 200 || lastResult == null) {
        if (response.statusCode == 200) {
          throw Exception('识别结果解析失败，请重试');
        }
        String errorMsg = 'HTTP ${response.statusCode}';
        try {
          final errorBody = jsonDecode(response.body) as Map<String, dynamic>;
          final msg = errorBody['error']?['message'] ?? errorBody['message'] ?? '';
          if (msg.isNotEmpty) errorMsg = msg;
        } catch (_) {}
        throw Exception(errorMsg);
      }

      final result = lastResult!;
      if (mounted) {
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
    } finally {
      progressText.dispose();
    }
  }

  /// 从 OpenAI 兼容响应体取 `choices[0].message.content`（解析失败返回空串）。
  String _extractVisionContent(String body) {
    try {
      final decoded = jsonDecode(body) as Map<String, dynamic>;
      return decoded['choices']?[0]?['message']?['content'] as String? ?? '';
    } catch (_) {
      return '';
    }
  }

  /// 候选的实际来源标签（坑 D：角标显示实际来源，配置态不能代替）。
  String _visionSourceLabel(AiCandidate c) =>
      c.provider.apiKey.isEmpty ? '家庭公用' : c.provider.name.split('/').first;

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
}
