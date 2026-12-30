// v1.9.12 P1-b：保存提交与删除确认链路。。
// part of item_detail_page.dart（同一 library）；方法体逐行原样搬移，逻辑零变化。
part of '../item_detail_page.dart';

mixin DetailSaveFlow on State<ItemDetailPage> {
  // ==== 宿主 State 私有字段（同库字段满足以下抽象声明）====
  Map<String, String> get _customAttributes;
  GlobalKey<FormState> get _formKey;
  String? get _imagePath;
  TextEditingController get _lowStockThresholdController;
  TextEditingController get _nameController;
  TextEditingController get _noteController;
  TextEditingController get _priceController;
  TextEditingController get _quantityController;
  String? get _selectedCategory;
  String? get _selectedCategoryId;
  String? get _selectedSpaceId;
  String? get _selectedSubcategoryId;
  List<String> get _selectedTags;
  TextEditingController get _unitController;
  String get _trackingMode;
  // ==== 跨分节 / 宿主方法（with 装配时由实现满足）====
  models.Attribute? _findAttributeByName(String name);
  // v1.15.0 A2：来自 UnsavedGuard 混入（part 间 analyzer 不追踪组合，显式声明）
  // ignore: unused_element
  void leavePage([Object? result]);
  Widget _buildSubmitButton() {
    String buttonText = '保存修改';
    if (widget.isCopy) {
      buttonText = '复制物品';
    } else if (widget.isSplit) {
      buttonText = '拆分物品';
    }
    
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: _saveChanges,
          icon: const Icon(Icons.save_outlined),
          label: Text(buttonText),
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _saveChanges() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    debugPrint('[_saveChanges] _selectedSubcategoryId: $_selectedSubcategoryId');
    debugPrint('[_saveChanges] _selectedCategoryId: $_selectedCategoryId');
    debugPrint('[_saveChanges] widget.item.subcategoryId: ${widget.item.subcategoryId}');

    final itemProvider = context.read<ItemProvider>();
    final tagProvider = context.read<TagProvider>();

    // 自动同步新标签到数据库
    if (_selectedTags.isNotEmpty) {
      final existingTagNames = tagProvider.tags.map((t) => t.name).toList();
      for (final tagName in _selectedTags) {
        if (!existingTagNames.contains(tagName)) {
          await tagProvider.addTag(houseId: widget.item.houseId, name: tagName);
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
          }
        }
      }
      
      if (warrantyExpireDateAttr != null && warrantyExpireDateAttr.id.isNotEmpty) {
        final warrantyExpireDateStr = _customAttributes[warrantyExpireDateAttr.id];
        if (warrantyExpireDateStr != null && warrantyExpireDateStr.isNotEmpty) {
          try {
            warrantyExpireDate = DateTime.parse(warrantyExpireDateStr);
          } catch (_) {
          }
        }
      }
    }

    final finalExpireDate = expireDate ?? warrantyExpireDate;
    final expireDateSource = expireDate != null
        ? 'expire'
        : (warrantyExpireDate != null ? 'warranty' : null);
    final newQuantity = _trackingMode == 'serial'
        ? 1
        : (int.tryParse(_quantityController.text) ?? 1);

    // 最低库存阈值：merge 语义下「不发键=保留」，清空/无效输入必须显式传空值才删除（§四.1）
    final thresholdText = _lowStockThresholdController.text.trim();
    final threshold = thresholdText.isEmpty ? null : int.tryParse(thresholdText);
    _customAttributes['_low_stock_threshold'] =
        (threshold != null && threshold >= 0) ? threshold.toString() : '';
    _customAttributes['_low_stock_reminder'] = '';

    // v1.12.0 D2 写路径保全：_customAttributes 来自摘要区（已过滤下划线键），
    // 详情保存会用整表 replaceAttributes，因此必须把维护键原样补回，
    // 否则用户一点「保存修改」就把周期维护/电池提醒计划抹掉。
    // 复制模式不继承原物品的维护计划。
    if (!widget.isCopy) {
      final existing = await itemProvider.getItemAttributes(widget.item.id);
      final merged = mergeMaintenanceKeys(existing, _customAttributes);
      _customAttributes
        ..clear()
        ..addAll(merged);
    }

    // 复制模式：创建新物品，原物品不变
    if (widget.isCopy) {
      await itemProvider.addItem(
        houseId: widget.item.houseId,
        spaceId: _selectedSpaceId ?? widget.item.spaceId,
        name: _nameController.text,
        quantity: newQuantity,
        unit: _unitController.text.isNotEmpty ? _unitController.text : '件',
        price: _priceController.text.isNotEmpty
            ? double.tryParse(_priceController.text)
            : null,
        category: _selectedCategory ?? widget.item.category,
        categoryId: _selectedCategoryId,
        subcategoryId: _selectedSubcategoryId,
        tags: _selectedTags.isNotEmpty ? _selectedTags : null,
        imagePath: _imagePath,
        note: _noteController.text.isNotEmpty ? _noteController.text : null,
        expireDate: finalExpireDate,
        customAttributes: _customAttributes.isNotEmpty ? _customAttributes : null,
        expireDateSource: expireDateSource,
        trackingMode: _trackingMode,
      );
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('物品已复制')),
        );
        leavePage();
      }
      return;
    }

    // 拆分模式：创建新物品，原物品数量减少
    if (widget.isSplit) {
      await itemProvider.addItem(
        houseId: widget.item.houseId,
        spaceId: _selectedSpaceId ?? widget.item.spaceId,
        name: _nameController.text,
        quantity: newQuantity,
        unit: _unitController.text.isNotEmpty ? _unitController.text : '件',
        price: _priceController.text.isNotEmpty
            ? double.tryParse(_priceController.text)
            : null,
        category: _selectedCategory ?? widget.item.category,
        categoryId: _selectedCategoryId,
        subcategoryId: _selectedSubcategoryId,
        tags: _selectedTags.isNotEmpty ? _selectedTags : null,
        imagePath: _imagePath,
        note: _noteController.text.isNotEmpty ? _noteController.text : null,
        expireDate: finalExpireDate,
        customAttributes: _customAttributes.isNotEmpty ? _customAttributes : null,
        expireDateSource: expireDateSource,
        trackingMode: widget.item.trackingMode,
      );
      
      // 减少原物品数量
      final remainingQuantity = widget.item.quantity - newQuantity;
      if (remainingQuantity > 0) {
        final updatedItem = models.Item(
          id: widget.item.id,
          houseId: widget.item.houseId,
          spaceId: widget.item.spaceId,
          name: widget.item.name,
          quantity: remainingQuantity,
          unit: widget.item.unit,
          price: widget.item.price,
          category: widget.item.category,
          categoryId: widget.item.categoryId,
          tags: widget.item.tags,
          imagePath: widget.item.imagePath,
          note: widget.item.note,
          trackingMode: widget.item.trackingMode,
          creatorId: widget.item.creatorId,
          modifierId: 'user',
          createdAt: widget.item.createdAt,
          // v1.13.8 第 1 项：CAS 基准沿用原记录 updatedAt，不再用 DateTime.now()
          updatedAt: widget.item.updatedAt,
        );
        await itemProvider.updateItem(updatedItem, expireDate: widget.item.expireDate);
      }
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('物品已拆分，剩余 $remainingQuantity 个')),
        );
        leavePage();
      }
      return;
    }

    // 普通模式：直接更新物品
    final tagsStr = _selectedTags.isNotEmpty ? _selectedTags.join(',') : null;
    
    final updatedItem = models.Item(
      id: widget.item.id,
      houseId: widget.item.houseId,
      spaceId: _selectedSpaceId ?? widget.item.spaceId,
      name: _nameController.text,
      quantity: newQuantity,
      unit: _unitController.text.isNotEmpty ? _unitController.text : '件',
      price: _priceController.text.isNotEmpty
          ? double.tryParse(_priceController.text)
          : null,
      category: _selectedCategory ?? widget.item.category,
      categoryId: _selectedCategoryId,
      subcategoryId: _selectedSubcategoryId ?? widget.item.subcategoryId,
      tags: tagsStr,
      imagePath: _imagePath,
      note: _noteController.text.isNotEmpty ? _noteController.text : null,
      trackingMode: _trackingMode,
      creatorId: widget.item.creatorId,
      modifierId: 'user',
      createdAt: widget.item.createdAt,
      // v1.13.8 第 1 项：CAS 基准沿用原记录 updatedAt，不再用 DateTime.now()
      updatedAt: widget.item.updatedAt,
    );

    // v1.13.7：CAS 冲突（409）→ 提示已被他人修改并保留表单草稿，不自动覆盖
    try {
      await itemProvider.updateItem(updatedItem, customAttributes: _customAttributes, expireDate: finalExpireDate, subcategoryId: _selectedSubcategoryId, expireDateSource: expireDateSource, trackingMode: _trackingMode);
    } on ItemConflictException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('该物品已被其他成员修改，请刷新后重新编辑')),
        );
      }
      return;
    }

    if (mounted) {
      // v1.15.0 V1：数量有变更时 SnackBar 带「前 → 后」，避免「改没改成」无感知
      final qtyChanged = newQuantity != widget.item.quantity;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(qtyChanged
              ? '修改已保存 · 数量 ${widget.item.quantity} → $newQuantity'
              : '修改已保存'),
        ),
      );
      leavePage();
    }
  }

  /// v1.11.9 改动 1：把当前物品另存为「快速录入模板」。
  /// 模板只取字段预设子集（经 [ItemTemplateStore.toTemplateMap]），
  /// 排除 id/空间/归属/时间戳/图片路径，不依赖网络、纯本机。
  Future<void> _saveAsTemplate(BuildContext context) async {
    final store = ItemTemplateStore();
    final tpl = store.toTemplateMap(widget.item);
    if (tpl['name'] == null || (tpl['name'] as String).isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('物品名称为空，无法保存为模板')),
        );
      }
      return;
    }
    final name = tpl['name'] as String;
    // 同名覆盖前确认（避免误覆盖已有模板）。
    final existing = await store.listTemplates();
    final dup = existing.any((t) => (t['name'] as String? ?? '') == name);
    if (!context.mounted) return;
    if (dup && mounted) {
      final overwrite = await showActionConfirmDialog(
        context: context,
        title: '覆盖模板',
        message: '已有同名模板「$name」，是否覆盖？',
        confirmLabel: '覆盖',
      );
      if (overwrite != true || !mounted) return;
    }
    await store.saveTemplate(tpl);
    if (mounted && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已保存为模板「$name」，可在录入页套用')),
      );
    }
  }

  Future<void> _showDeleteDialog(BuildContext context) async {
    final spaceProvider = Provider.of<SpaceProvider>(context, listen: false);
    final space = spaceProvider.spaces.firstWhereOrNull((s) => s.id == widget.item.spaceId);
    final isInSpecialSpace = space != null && (space.type == 'recycle' || space.type == 'trash');

    // 统一确认框（U2）：取消默认焦点、确认按钮具名；确认与执行分离。
    final confirmed = await showActionConfirmDialog(
      context: context,
      title: isInSpecialSpace ? '彻底删除' : '删除物品',
      message: isInSpecialSpace
          ? '「${widget.item.name}」将被彻底删除，此操作无法撤销。'
          : '「${widget.item.name}」将移至回收站。',
      confirmLabel: isInSpecialSpace ? '彻底删除' : '移至回收站',
      danger: isInSpecialSpace,
    );
    if (confirmed != true || !mounted || !context.mounted) return;

    final itemProvider = Provider.of<ItemProvider>(context, listen: false);
    if (isInSpecialSpace) {
      await itemProvider.permanentDeleteItem(widget.item);
    } else {
      await itemProvider.deleteItem(widget.item);
    }
    if (mounted && context.mounted) {
      leavePage();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isInSpecialSpace ? '物品已彻底删除' : '物品已移至回收站'),
        ),
      );
    }
  }

  /// v1.13.13 第 5 项：统一走外链闸（协议白名单 http/https/mailto + 公网禁明文）；
  /// 无协议的裸地址仍按 https 补全（原行为）。
  Future<void> _launchUrl(String url) async {
    final reason = await openExternalUrl(url, assumeHttps: true);
    if (reason != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$reason: $url')),
      );
    }
  }
}
