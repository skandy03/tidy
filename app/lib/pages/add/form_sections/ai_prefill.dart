// G4 AI 三种预填（barcode/vision/chat apply）逻辑。
// part of item_form_page.dart（同一 library）；方法体逐行搬移，逻辑零变化。
// 依赖封面/书籍链路的成员由 ItemFormCoverBook 提供（on 约束）。
part of '../item_form_page.dart';

/// AI 识别结果预填：仅表单页使用的区块。
mixin ItemAiPrefill on ItemFormCoverBook {
  // ==== 宿主 State 私有成员 ====
  bool get _pinnedSpace;
  String? get selectedCategory;
  String? get selectedCategoryId;
  String? get selectedSpaceId;
  // v1.15.0 R17：其余字段（_imagePath / _localPickedFile / _customAttributes 读）
  // 已由 on 约束的 ItemFormCoverBook 声明，这里只补缺的 getter / setter。
  String? get _selectedSubcategoryId;
  List<String> get _selectedTags;
  set _selectedTags(List<String> v);
  set _customAttributes(Map<String, String> v);
  set _selectedCategory(String? v);
  set _selectedSpaceId(String? v);
  TextEditingController get _priceController;
  TextEditingController get _quantityController;
  TextEditingController get _totalPriceController;
  TextEditingController get _unitController;

  void _sanitizeSubcategory();
  void _onSpaceChanged(models.Space space);

  // v1.14.0 F1：AI/扫码预填覆盖前快照 + 来源提示 + 一键撤销
  Map<String, String>? _aiPrefillBefore;

  /// v1.15.0 R17：快照扩为全字段（含二级分类 / 标签 / 动态属性 / 封面引用），
  /// 撤销按字段级还原；旧快照缺键时宽容回落空值。
  Map<String, String> _aiPrefillSnapshot() => {
        'name': _nameController.text,
        'quantity': _quantityController.text,
        'unit': _unitController.text,
        'price': _priceController.text,
        'totalPrice': _totalPriceController.text,
        'note': _noteController.text,
        'category': selectedCategory ?? '',
        'categoryId': selectedCategoryId ?? '',
        'space': selectedSpaceId ?? '',
        'subcategoryId': _selectedSubcategoryId ?? '',
        'tags': encodeAiPrefillTags(_selectedTags),
        'customAttributes': encodeAiPrefillAttrs(_customAttributes),
        'image': _imagePath ?? '',
      };

  /// v1.15.0 R17：按字段级还原到快照（撤销动作与「二次预填前先撤销」共用）。
  void _restoreAiPrefill(Map<String, String> before) {
    _nameController.text = before['name'] ?? '';
    _quantityController.text = before['quantity'] ?? '';
    _unitController.text = before['unit'] ?? '';
    _priceController.text = before['price'] ?? '';
    _totalPriceController.text = before['totalPrice'] ?? '';
    _noteController.text = before['note'] ?? '';
    final subId = before['subcategoryId'] ?? '';
    final image = before['image'] ?? '';
    setState(() {
      _selectedCategory = before['category'];
      _selectedCategoryId = before['categoryId'];
      _selectedSpaceId = before['space'];
      _selectedSubcategoryId = subId.isEmpty ? null : subId;
      _selectedTags = decodeAiPrefillTags(before['tags'] ?? '');
      _customAttributes = decodeAiPrefillAttrs(before['customAttributes'] ?? '');
      _imagePath = image.isEmpty ? null : image;
      // 封面引用按字段级还原：本地待上传文件一并清掉，避免与还原后的引用不一致
      _localPickedFile = null;
    });
  }

  /// v1.15.0 R17：开始一次新的预填——若上一次预填尚未撤销，先字段级还原，
  /// 再取快照，避免快照链丢失用户原始值。
  void _beginAiPrefill() {
    if (_aiPrefillBefore != null) {
      _restoreAiPrefill(_aiPrefillBefore!);
    }
    _aiPrefillBefore = _aiPrefillSnapshot();
  }

  void _showAiPrefillUndo(Map<String, String>? before, String source) {
    if (before == null || !mounted) return;
    final changed = _aiPrefillSnapshot().entries
        .where((e) => e.value != before[e.key])
        .length;
    if (changed == 0) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已按$source填入 $changed 个字段（来源：$source，请核对）'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () => _restoreAiPrefill(before),
        ),
      ),
    );
  }
  // ==== 折叠组联动（命中选填字段时自动展开）====
  // ignore: unused_element
  int _filledOptionalCount();
  // ignore: unused_element
  void _expandMoreDetails();

  // ignore: unused_element — 被其它分节 mixin 调用
  Future<void> _applyBarcodeResult(BarcodeScanResult result) async {
    _beginAiPrefill();
    final categoryProvider = context.read<CategoryProvider>();
    final attributeProvider = context.read<AttributeProvider>();

    setState(() {
      _showBookNotFoundHint = result.category == '书籍' && !result.found;
    });

    if (result.name != null && result.name!.isNotEmpty) {
      _nameController.text = result.name!;
    } else {
      _nameController.text = result.barcode;
    }

    if (result.price != null) {
      _priceController.text = result.price.toString();
      _totalPriceController.text = result.price.toString();
    }

    if (result.category != null && result.category!.isNotEmpty) {
      final matchedCategory = categoryProvider.categories.firstWhere(
        (c) => c.name == result.category,
        orElse: () => models.Category(id: '', houseId: '', name: '', icon: null, sortOrder: 0, createdAt: DateTime.now()),
      );
      if (matchedCategory.id.isNotEmpty) {
        setState(() {
          _selectedCategory = matchedCategory.name;
          _selectedCategoryId = matchedCategory.id;
        });
      }
    }

    // 书籍扫码：查书返回的二级分类提示（如"小说"）match-or-create
    if (result.subcategory != null && result.subcategory!.isNotEmpty) {
      await _applySubcategoryHint(result.subcategory!);
    }

    final categoryId = _selectedCategoryId;
    if (categoryId != null && categoryId.isNotEmpty) {
      final attributes = await attributeProvider.getAttributesForCategory(categoryId);

      final attributeNameMap = <String, models.Attribute>{};
      for (final attr in attributes) {
        attributeNameMap[attr.name] = attr;
      }

      final barcodeFieldMap = <String, String?>{
        '品牌': result.brand,
        '厂商': result.manufacturer,
        '规格': result.spec,
        '条形码': result.barcode,
        '描述': result.description == null ? null : _clipText(result.description!, 200),
        '作者': result.authors,
        '出版社': result.publisher,
      };

      final matchedFieldNames = <String>{};
      for (final entry in barcodeFieldMap.entries) {
        if (entry.value != null && entry.value!.isNotEmpty) {
          final attr = attributeNameMap[entry.key];
          if (attr != null) {
            _customAttributes[attr.id] = entry.value!;
            matchedFieldNames.add(entry.key);
          }
        }
      }

      final remarkParts = <String>[];
      for (final entry in barcodeFieldMap.entries) {
        if (!matchedFieldNames.contains(entry.key) &&
            entry.value != null &&
            entry.value!.isNotEmpty) {
          remarkParts.add('${entry.key}: ${entry.value}');
        }
      }
      if (result.category != null && result.category!.isNotEmpty) {
        final categoryAttr = attributeNameMap['分类'];
        if (categoryAttr == null) {
          remarkParts.add('分类: ${result.category}');
        }
      }
      if (result.imageUrl != null && result.imageUrl!.isNotEmpty) {
        remarkParts.add('图片: ${result.imageUrl}');
      }

      if (remarkParts.isNotEmpty) {
        _noteController.text = remarkParts.join('\n');
      }
    } else {
      final noteParts = <String>[];
      if (result.brand != null && result.brand!.isNotEmpty) {
        noteParts.add('品牌: ${result.brand}');
      }
      if (result.manufacturer != null && result.manufacturer!.isNotEmpty) {
        noteParts.add('厂商: ${result.manufacturer}');
      }
      if (result.spec != null && result.spec!.isNotEmpty) {
        noteParts.add('规格: ${result.spec}');
      }
      noteParts.add('条码: ${result.barcode}');
      if (result.description != null && result.description!.isNotEmpty) {
        noteParts.add('备注: ${result.description}');
      }
      if (result.category != null && result.category!.isNotEmpty) {
        noteParts.add('分类: ${result.category}');
      }
      if (result.imageUrl != null && result.imageUrl!.isNotEmpty) {
        noteParts.add('图片: ${result.imageUrl}');
      }
      _noteController.text = noteParts.join('\n');
    }

    // Use the dedicated coverUrl for books: reusing imageUrl would write
    // "图片: http://...:8631/..." into every book's remark as a dead link.
    final coverUrl = result.coverUrl ?? result.imageUrl;
    if (coverUrl != null && coverUrl.isNotEmpty) {
      await _downloadAndSetImage(coverUrl);
    }

    _sanitizeSubcategory();
    setState(() {});
    if (_filledOptionalCount() > 0) _expandMoreDetails();
    _showAiPrefillUndo(_aiPrefillBefore, '扫码');
    _aiPrefillBefore = null;
  }

  // ignore: unused_element — 被其它分节 mixin 调用
  Future<void> _applyVisionResult(VisionScanResult result) async {
    _beginAiPrefill();
    final categoryProvider = context.read<CategoryProvider>();
    final attributeProvider = context.read<AttributeProvider>();

    // 设置名称
    if (result.name.isNotEmpty) {
      _nameController.text = result.name;
    }

    // 设置单价
    if (result.price != null) {
      _priceController.text = result.price.toString();
      _totalPriceController.text = result.price.toString();
    }

    // 设置封面图片
    if (result.imagePath.isNotEmpty) {
      await _adoptLocalImage(result.imagePath,
          deleteAfterUpload: result.imageFromCamera);
    }

    // 匹配分类
    if (result.category.isNotEmpty) {
      final matchedCategory = categoryProvider.categories.firstWhere(
        (c) => c.name == result.category,
        orElse: () => models.Category(
          id: '',
          houseId: '',
          name: '',
          icon: null,
          sortOrder: 0,
          createdAt: DateTime.now(),
        ),
      );
      if (matchedCategory.id.isNotEmpty) {
        setState(() {
          _selectedCategory = matchedCategory.name;
          _selectedCategoryId = matchedCategory.id;
        });
      } else {
        // 不属于现有分类，默认"其他"
        final otherCategory = categoryProvider.categories.firstWhere(
          (c) => c.name == '其他',
          orElse: () => models.Category(
            id: '',
            houseId: '',
            name: '其他',
            icon: null,
            sortOrder: 0,
            createdAt: DateTime.now(),
          ),
        );
        if (otherCategory.id.isNotEmpty) {
          setState(() {
            _selectedCategory = '其他';
            _selectedCategoryId = otherCategory.id;
          });
        }
      }
    }

    // 匹配二级分类，不存在则自动创建
    if (result.subcategory.isNotEmpty && _selectedCategoryId != null) {
      final subcategories = categoryProvider.getSubcategoriesForCategory(_selectedCategoryId!);
      final matchedSub = subcategories.firstWhereOrNull(
        (s) => s.name == result.subcategory,
      );
      if (matchedSub != null) {
        setState(() {
          _selectedSubcategoryId = matchedSub.id;
        });
      } else {
        // 自动创建新的二级分类
        if (!mounted) return;
        final currentHouse = context.read<HouseProvider>().currentHouse;
        if (currentHouse != null) {
          await categoryProvider.addSubcategory(
            categoryId: _selectedCategoryId!,
            name: result.subcategory,
          );
          final newSubs = categoryProvider.getSubcategoriesForCategory(_selectedCategoryId!);
          final newSub = newSubs.firstWhereOrNull((s) => s.name == result.subcategory);
          if (newSub != null) {
            setState(() {
              _selectedSubcategoryId = newSub.id;
            });
          }
        }
      }
    }

    // 填充扩展属性
    final categoryId = _selectedCategoryId;
    if (categoryId != null && categoryId.isNotEmpty) {
      final attributes = await attributeProvider.getAttributesForCategory(categoryId);
      final attributeNameMap = <String, models.Attribute>{};
      for (final attr in attributes) {
        attributeNameMap[attr.name] = attr;
      }

      final fieldMap = <String, String?>{
        '品牌': result.brand.isNotEmpty ? result.brand : null,
        '厂商': result.manufacturer.isNotEmpty ? result.manufacturer : null,
        '规格': result.spec.isNotEmpty ? result.spec : null,
        '颜色': result.color.isNotEmpty ? result.color : null,
      };

      final matchedFieldNames = <String>{};
      for (final entry in fieldMap.entries) {
        if (entry.value != null && entry.value!.isNotEmpty) {
          final attr = attributeNameMap[entry.key];
          if (attr != null) {
            _customAttributes[attr.id] = entry.value!;
            matchedFieldNames.add(entry.key);
          }
        }
      }

      // 未匹配到的属性和描述写入备注
      final remarkParts = <String>[];
      for (final entry in fieldMap.entries) {
        if (!matchedFieldNames.contains(entry.key) && entry.value != null && entry.value!.isNotEmpty) {
          remarkParts.add('${entry.key}: ${entry.value}');
        }
      }
      if (result.description.isNotEmpty) {
        remarkParts.add(result.description);
      }
      if (remarkParts.isNotEmpty) {
        _noteController.text = remarkParts.join('\n');
      }
    } else {
      // 没有分类时，所有信息写入备注
      final noteParts = <String>[];
      if (result.brand.isNotEmpty) noteParts.add('品牌: ${result.brand}');
      if (result.manufacturer.isNotEmpty) noteParts.add('厂商: ${result.manufacturer}');
      if (result.spec.isNotEmpty) noteParts.add('规格: ${result.spec}');
      if (result.color.isNotEmpty) noteParts.add('颜色: ${result.color}');
      if (result.description.isNotEmpty) noteParts.add(result.description);
      if (noteParts.isNotEmpty) {
        _noteController.text = noteParts.join('\n');
      }
    }

    _sanitizeSubcategory();
    setState(() {});
    if (_filledOptionalCount() > 0) _expandMoreDetails();
    _showAiPrefillUndo(_aiPrefillBefore, 'AI 视觉');
    _aiPrefillBefore = null;
  }

  Future<void> _applyChatResult(VisionScanResult result) async {
    _beginAiPrefill();
    final categoryProvider = context.read<CategoryProvider>();
    final attributeProvider = context.read<AttributeProvider>();
    final spaceProvider = context.read<SpaceProvider>();
    final houseProvider = context.read<HouseProvider>();

    // 设置名称
    if (result.name.isNotEmpty) {
      _nameController.text = result.name;
    }

    // 设置数量
    if (result.quantity != null && result.quantity! > 0) {
      _quantityController.text = result.quantity.toString();
    }

    // 设置单位
    if (result.unit != null && result.unit!.isNotEmpty) {
      _unitController.text = result.unit!;
    }

    // 设置单价
    if (result.price != null) {
      _priceController.text = result.price.toString();
      final quantity = result.quantity ?? 1;
      _totalPriceController.text = (result.price! * quantity).toStringAsFixed(2);
    }

    // 匹配位置/空间
    // 空间页上下文或已确定的位置优先：AI 识别出的位置不得覆盖
    if (!_pinnedSpace &&
        result.location != null &&
        result.location!.isNotEmpty) {
      final currentHouse = houseProvider.currentHouse;
      if (currentHouse != null) {
        final allSpaces = spaceProvider.getAllSpacesExceptSpecial(currentHouse.id);
        // 精确匹配或模糊匹配空间名称
        models.Space? matchedSpace;
        try {
          matchedSpace = allSpaces.firstWhere((s) => s.name == result.location);
        } catch (_) {
          // 模糊匹配：空间名称包含用户描述的位置
          try {
            matchedSpace = allSpaces.firstWhere(
              (s) => s.name.contains(result.location!) || result.location!.contains(s.name),
            );
          } catch (_) {}
        }
        if (matchedSpace != null) {
          setState(() {
            _selectedSpaceId = matchedSpace!.id;
          });
          _onSpaceChanged(matchedSpace);
        }
      }
    }

    // 匹配分类
    if (result.category.isNotEmpty) {
      final matchedCategory = categoryProvider.categories.firstWhere(
        (c) => c.name == result.category,
        orElse: () => models.Category(
          id: '',
          houseId: '',
          name: '',
          icon: null,
          sortOrder: 0,
          createdAt: DateTime.now(),
        ),
      );
      if (matchedCategory.id.isNotEmpty) {
        setState(() {
          _selectedCategory = matchedCategory.name;
          _selectedCategoryId = matchedCategory.id;
        });
      } else {
        final otherCategory = categoryProvider.categories.firstWhere(
          (c) => c.name == '其他',
          orElse: () => models.Category(
            id: '',
            houseId: '',
            name: '其他',
            icon: null,
            sortOrder: 0,
            createdAt: DateTime.now(),
          ),
        );
        if (otherCategory.id.isNotEmpty) {
          setState(() {
            _selectedCategory = '其他';
            _selectedCategoryId = otherCategory.id;
          });
        }
      }
    }

    // 设置封面图片
    if (result.imagePath.isNotEmpty) {
      await _adoptLocalImage(result.imagePath,
          deleteAfterUpload: result.imageFromCamera);
    }

    // 匹配二级分类
    if (result.subcategory.isNotEmpty && _selectedCategoryId != null) {
      final subcategories = categoryProvider.getSubcategoriesForCategory(_selectedCategoryId!);
      final matchedSub = subcategories.firstWhereOrNull(
        (s) => s.name == result.subcategory,
      );
      if (matchedSub != null) {
        setState(() {
          _selectedSubcategoryId = matchedSub.id;
        });
      } else {
        final currentHouse = houseProvider.currentHouse;
        if (currentHouse != null) {
          await categoryProvider.addSubcategory(
            categoryId: _selectedCategoryId!,
            name: result.subcategory,
          );
          final newSubs = categoryProvider.getSubcategoriesForCategory(_selectedCategoryId!);
          final newSub = newSubs.firstWhereOrNull((s) => s.name == result.subcategory);
          if (newSub != null) {
            setState(() {
              _selectedSubcategoryId = newSub.id;
            });
          }
        }
      }
    }

    // 填充扩展属性
    final categoryId = _selectedCategoryId;
    if (categoryId != null && categoryId.isNotEmpty) {
      final attributes = await attributeProvider.getAttributesForCategory(categoryId);
      final attributeNameMap = <String, models.Attribute>{};
      for (final attr in attributes) {
        attributeNameMap[attr.name] = attr;
      }

      // 将保质期/保修期字符串转换为 "数值|单位" 格式，适配 _buildDurationField
      String? formatDuration(String? value) {
        if (value == null || value.isEmpty) return null;
        final match = RegExp(r'(\d+)\s*(?:个)?\s*(天|月|年)').firstMatch(value);
        if (match != null) {
          return '${match.group(1)}|${match.group(2)}';
        }
        return value;
      }

      final fieldMap = <String, String?>{
        '品牌': result.brand.isNotEmpty ? result.brand : null,
        '厂商': result.manufacturer.isNotEmpty ? result.manufacturer : null,
        '规格': result.spec.isNotEmpty ? result.spec : null,
        '颜色': result.color.isNotEmpty ? result.color : null,
        '生产日期': result.productionDate,
        '保质期': formatDuration(result.shelfLife),
        '过期日期': result.expireDate,
        '购买日期': result.purchaseDate,
        '保修期': formatDuration(result.warrantyPeriod),
        '过保日期': result.warrantyExpireDate,
      };

      final matchedFieldNames = <String>{};
      for (final entry in fieldMap.entries) {
        if (entry.value != null && entry.value!.isNotEmpty) {
          final attr = attributeNameMap[entry.key];
          if (attr != null) {
            _customAttributes[attr.id] = entry.value!;
            matchedFieldNames.add(entry.key);
          }
        }
      }

      final remarkParts = <String>[];
      for (final entry in fieldMap.entries) {
        if (!matchedFieldNames.contains(entry.key) && entry.value != null && entry.value!.isNotEmpty) {
          remarkParts.add('${entry.key}: ${entry.value}');
        }
      }
      if (result.description.isNotEmpty) {
        remarkParts.add(result.description);
      }
      if (remarkParts.isNotEmpty) {
        _noteController.text = remarkParts.join('\n');
      }
    } else {
      final noteParts = <String>[];
      if (result.brand.isNotEmpty) noteParts.add('品牌: ${result.brand}');
      if (result.manufacturer.isNotEmpty) noteParts.add('厂商: ${result.manufacturer}');
      if (result.spec.isNotEmpty) noteParts.add('规格: ${result.spec}');
      if (result.color.isNotEmpty) noteParts.add('颜色: ${result.color}');
      if (result.productionDate != null) noteParts.add('生产日期: ${result.productionDate}');
      if (result.shelfLife != null) noteParts.add('保质期: ${result.shelfLife}');
      if (result.expireDate != null) noteParts.add('过期日期: ${result.expireDate}');
      if (result.purchaseDate != null) noteParts.add('购买日期: ${result.purchaseDate}');
      if (result.warrantyPeriod != null) noteParts.add('保修期: ${result.warrantyPeriod}');
      if (result.warrantyExpireDate != null) noteParts.add('过保日期: ${result.warrantyExpireDate}');
      if (result.description.isNotEmpty) noteParts.add(result.description);
      if (noteParts.isNotEmpty) {
        _noteController.text = noteParts.join('\n');
      }
    }

    _sanitizeSubcategory();
    setState(() {});
    if (_filledOptionalCount() > 0) _expandMoreDetails();
    _showAiPrefillUndo(_aiPrefillBefore, 'AI 聊天');
    _aiPrefillBefore = null;
  }
}
