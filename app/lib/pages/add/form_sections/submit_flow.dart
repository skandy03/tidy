// v1.9.12 P1-b：草稿保护/校验/提交/连续录入链路。
// part of item_form_page.dart（同一 library）；方法体逐行原样搬移，逻辑零变化。
part of '../item_form_page.dart';

mixin ItemFormSubmitFlow on State<ItemFormPage> {
  // ==== 跨分节（折叠组校验联动）====
  // ignore: unused_element
  void _expandMoreDetails();
  // ==== 宿主 State 私有字段（同库字段满足抽象声明）====
  String? get _baselineSignature;
  set _baselineSignature(String? v);
  GlobalKey get _categoryFieldKey;
  Map<String, String> get _customAttributes;
  set _customAttributes(Map<String, String> v);
  Map<String, String> get _fieldErrors;
  set _fieldErrors(Map<String, String> v);
  String? get _imagePath;
  set _imagePath(String? v);
  set _isRetryingBook(bool v);
  set _coverUploadState(String? v);
  bool get _isSubmitting;
  set _isSubmitting(bool v);
  bool get _justSaved;
  set _justSaved(bool v);
  File? get _localPickedFile;
  set _localPickedFile(File? v);
  TextEditingController get _lowStockThresholdController;
  TextEditingController get _nameController;
  GlobalKey get _nameFieldKey;
  TextEditingController get _noteController;
  set _pinnedSpace(bool v);
  TextEditingController get _priceController;
  TextEditingController get _quantityController;
  GlobalKey get _quantityFieldKey;
  String? get _selectedCategory;
  set _selectedCategory(String? v);
  String? get _selectedCategoryId;
  set _selectedCategoryId(String? v);
  String? get _selectedSpaceId;
  set _selectedSpaceId(String? v);
  String? get _selectedSubcategoryId;
  set _selectedSubcategoryId(String? v);
  List<String> get _selectedTags;
  set _selectedTags(List<String> v);
  String get _trackingMode;
  set _showBookNotFoundHint(bool v);
  set _spaceCarryoverBanner(bool v);
  GlobalKey get _spaceFieldKey;
  GlobalKey<FormState> get _formKey;
  TextEditingController get _totalPriceController;
  TextEditingController get _unitController;
  // ==== 跨分节 / 宿主方法（analyzer 不追踪 part 间调用，ignore unused）====
  // ignore: unused_element
  models.Attribute? _findAttributeByName(String name);
  // ignore: unused_element
  void _sanitizeSubcategory();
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

  void _scrollToFirstError() {
    // 校验报错前先展开选填折叠组，保证折叠组内错误（如后续扩展字段）可见。
    if (_fieldErrors.isNotEmpty) _expandMoreDetails();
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
              Icon(Icons.error_outline, size: AppIconSize.md, color: scheme.onErrorContainer),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  '有 ${_fieldErrors.length} 项需要修改',
                  style: AppText.bodyMedium(context).copyWith(color: scheme.onErrorContainer, fontWeight: FontWeight.w500),
                ),
              ),
              Icon(Icons.arrow_upward_outlined, size: AppIconSize.sm, color: scheme.onErrorContainer),
            ],
          ),
        ),
      ),
      ),
    );
  }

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

  /// v1.13.11 第 13 项：封面下载图先落本地、保存动作触发时才上传服务端。
  /// 已有服务端文件直接复用；上传失败不阻断保存（图片是可选字段），本次不带图。
  Future<String?> _ensureCoverUploaded() async {
    final existing = _imagePath;
    if (existing != null && existing.isNotEmpty) return existing;
    final local = _localPickedFile;
    if (local == null) return null;
    // v1.15.0 V5：保存触发的上传同样走状态机（失败不阻断保存，仅本次不带图）
    if (mounted) setState(() => _coverUploadState = 'uploading');
    try {
      final serverFile = await ImagesApi(ApiClient.instance).uploadImage(local);
      _imagePath = serverFile;
      if (mounted) setState(() => _coverUploadState = null);
      return serverFile;
    } catch (e) {
      debugPrint('封面上传失败: $e');
      if (mounted) setState(() => _coverUploadState = 'failed');
      return null;
    }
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
    // v1.13.15 M9：viewExisting 与 cancel（点遮罩/返回）都中断本次保存
    if (dupDecision != DuplicateDecision.proceed || !mounted) return;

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

    // v1.13.11 第 13 项：封面图在保存这一刻才上传（此前下载即上传，白占存储）
    final coverImagePath = await _ensureCoverUploaded();

    await itemProvider.addItem(
      houseId: currentHouse.id,
      spaceId: _selectedSpaceId!,
      name: _nameController.text,
      quantity: _trackingMode == 'serial'
          ? 1
          : (int.tryParse(_quantityController.text) ?? 1),
      unit: _unitController.text.isNotEmpty ? _unitController.text : '件',
      price: _priceController.text.isNotEmpty
          ? double.tryParse(_priceController.text)
          : null,
      category: _selectedCategory ?? '其他',
      categoryId: _selectedCategoryId,
      subcategoryId: _selectedSubcategoryId,
      tags: _selectedTags.isNotEmpty ? _selectedTags : null,
      imagePath: coverImagePath,
      note: _noteController.text.isNotEmpty ? _noteController.text : null,
      expireDate: finalExpireDate,
      customAttributes: _customAttributes.isNotEmpty ? _customAttributes : null,
      expireDateSource: expireDateSource,
      trackingMode: _trackingMode,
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
    // v1.13.14 第 2 项：补上位置路径，写清「已存入 客厅 / 储物间 / 箱A」
    final savedName = _nameController.text.trim();
    // v1.15.4 A3：逐件模式提示同样按 1 计（服务端强存 1，避免提示与实存不一致）
    final savedQty = _trackingMode == 'serial'
        ? 1
        : (int.tryParse(_quantityController.text) ?? 1);
    final savedSpaceProvider = context.read<SpaceProvider>();
    final savedLocation = _selectedSpaceId == null
        ? ''
        : formatSpacePath(savedSpaceProvider.spaces, _selectedSpaceId,
            separator: ' / ');
    final savedHint = savedName.isEmpty
        ? (savedLocation.isEmpty ? '物品添加成功' : '已存入 $savedLocation')
        : (savedLocation.isEmpty
            ? '已添加「$savedName」× $savedQty'
            : '已添加「$savedName」× $savedQty，已存入 $savedLocation');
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
