import 'package:flutter/material.dart';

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
import 'package:http/http.dart' as http;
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
import '../../widgets/error_state_view.dart';
import 'barcode_scanner_page.dart';
import 'ai_vision_scan_page.dart';
import 'ai_chat_page.dart';
import 'entry_mode.dart';
import 'entry_defaults_store.dart';
import '../profile/category_edit_page.dart';
import '../profile/ai_settings_page.dart';
import '../../theme/app_text.dart';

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

class _ItemFormPageState extends State<ItemFormPage> {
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

  String? _imagePath;
  // 刚拍照/选图后尚未上传成功时的本地预览文件
  File? _localPickedFile;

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

  // 扩展属性 Future 必须缓存：写在 build 里每次重建都重发请求，错误态也显示不出来
  Future<List<models.Attribute>>? _extAttributesFuture;
  String? _extAttributesCategoryId;

  Future<List<models.Attribute>> _extAttributes(
      AttributeProvider provider, String categoryId) {
    if (_extAttributesFuture == null || _extAttributesCategoryId != categoryId) {
      _extAttributesCategoryId = categoryId;
      _extAttributesFuture = provider.getAttributesForCategory(categoryId);
    }
    return _extAttributesFuture!;
  }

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

  Future<void> _applyBarcodeResult(BarcodeScanResult result) async {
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
  }

  Future<void> _applyVisionResult(VisionScanResult result) async {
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
  }

  Future<void> _applyChatResult(VisionScanResult result) async {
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
  }

  Future<void> _downloadAndSetImage(String imageUrl) async {
    try {
      // 图书封面来自主服务 /api/books/covers/（JWT 鉴权）；
      // 仅当 URL 属于主服务时附加 token，绝不把 token 发给第三方图床。
      final headers = <String, String>{};
      final base = ApiClient.instance.baseUrl;
      if (base.isNotEmpty && imageUrl.startsWith(base)) {
        final token = ApiClient.instance.token;
        if (token.isNotEmpty) headers['Authorization'] = 'Bearer $token';
      }
      final response = await http
          .get(Uri.parse(imageUrl), headers: headers)
          .timeout(const Duration(seconds: 15));
      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        final appDir = await getApplicationDocumentsDirectory();
        final tempFileName = 'temp_${DateTime.now().millisecondsSinceEpoch}.jpg';
        final tempPath = '${appDir.path}/$tempFileName';
        final tempFile = File(tempPath);
        await tempFile.writeAsBytes(response.bodyBytes);

        final fileName = '${DateTime.now().millisecondsSinceEpoch}.jpg';
        final targetPath = '${appDir.path}/$fileName';
        await _compressAndSaveImage(tempPath, targetPath);

        if (await tempFile.exists()) {
          await tempFile.delete();
        }

        final targetFile = File(targetPath);
        final exists = await targetFile.exists();
        final length = exists ? await targetFile.length() : 0;
        debugPrint('图片下载压缩: $imageUrl -> $targetPath (exists=$exists, size=$length)');
        if (mounted && exists && length > 0) {
          // 先本地预览，再上传服务器
          setState(() {
            _localPickedFile = targetFile;
          });
          try {
            final imagesApi = ImagesApi(ApiClient.instance);
            final serverFile = await imagesApi.uploadImage(targetFile);
            if (mounted) {
              setState(() {
                _imagePath = serverFile;
              });
            }
          } catch (e) {
            debugPrint('图片上传失败: $e');
          }
        }
      } else {
        debugPrint('图片下载失败: statusCode=${response.statusCode}, bodyLength=${response.bodyBytes.length}');
      }
    } catch (e) {
      debugPrint('图片下载异常: $e');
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
              leading: const Icon(Icons.camera_alt),
              title: const Text('拍照'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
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
          SnackBar(content: Text('图片处理失败：$e')),
        );
      }
      return null;
    }
  }

  Future<void> _startAiVisionRecognition(String imagePath) async {
    final aiProvider = context.read<AiProviderProvider>();
    final categoryProvider = context.read<CategoryProvider>();

    final visionModel = aiProvider.getModel(aiProvider.defaultVisionModelId);
    if (visionModel == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('识图模型不存在，请重新配置')),
        );
      }
      return;
    }

    final provider = aiProvider.getProvider(visionModel.providerId);
    if (provider == null || aiProvider.getEffectiveApiKey(provider).isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('提供商未配置 API Key，请先配置')),
        );
      }
      return;
    }

    bool dialogOpen = true;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => const AlertDialog(
        content: Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: 16),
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
        'model': visionModel.modelId,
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

      final response = await http.post(url, headers: headers, body: body).timeout(const Duration(seconds: 60));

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
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('识别完成')),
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
          SnackBar(content: Text('识别失败：$e')),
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
            icon: const Icon(Icons.qr_code_scanner),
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
            padding: const EdgeInsets.all(16),
            children: [
              if (_fieldErrors.isNotEmpty) _buildErrorSummaryBar(),
              if (_fieldErrors.isNotEmpty) const SizedBox(height: 16),
              if (_showBookNotFoundHint) _buildBookNotFoundHint(),
              if (_showBookNotFoundHint) const SizedBox(height: 16),
              if (_spaceCarryoverBanner && _selectedSpaceId != null)
                _buildCarryoverSpaceBanner(),
              if (_spaceCarryoverBanner && _selectedSpaceId != null)
                const SizedBox(height: 16),
              _buildBasicInfoSection(),
              const SizedBox(height: 16),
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
    return Material(
      color: scheme.errorContainer,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _scrollToFirstError,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Icon(Icons.error_outline, size: 20, color: scheme.onErrorContainer),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '有 ${_fieldErrors.length} 项需要修改',
                  style: AppText.bodyMedium(context).copyWith(color: scheme.onErrorContainer, fontWeight: FontWeight.w500),
                ),
              ),
              Icon(Icons.arrow_upward, size: 18, color: scheme.onErrorContainer),
            ],
          ),
        ),
      ),
    );
  }

  static String _clipText(String text, int max) =>
      text.length <= max ? text : text.substring(0, max);

  void _showBookSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _buildBookNotFoundHint() {
    return Card(
      color: AppColors.of(context).warning.withValues(alpha: 0.12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '未查到这本书的信息，已填好 ISBN。可改书名重查，或手动补书名后保存。',
              style: AppText.bodySmall(context),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                TextButton.icon(
                  onPressed: _isRetryingBook ? null : _retryBookByTitle,
                  icon: const Icon(Icons.search),
                  label: const Text('按书名重查'),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: _aiDescribeBook,
                  icon: const Icon(Icons.auto_awesome),
                  label: const Text('AI 描述录入'),
                ),
              ],
            ),
            if (_isRetryingBook)
              const LinearProgressIndicator(minHeight: 2),
          ],
        ),
      ),
    );
  }

  Future<void> _aiDescribeBook() async {
    await Clipboard.setData(ClipboardData(text: _nameController.text));
    if (!mounted) return;
    // pushReplacement: AiChatPage pushes a form again on completion.
    await Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (context) => const AiChatPage()),
    );
  }

  Future<void> _retryBookByTitle() async {
    final initial = _nameController.text;
    final controller = TextEditingController(text: initial);
    controller.selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('按书名重查'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '书名',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('搜索'),
          ),
        ],
      ),
    );
    if (title == null || title.isEmpty) return;

    setState(() => _isRetryingBook = true);
    try {
      final api = BooksApi(
        const BookMainTransport(),
        sourceConfig: context.read<SettingsProvider>().bookSourceConfig,
      );
      final candidates = await api.search(title);
      if (!mounted) return;
      if (candidates.isEmpty) {
        setState(() => _isRetryingBook = false);
        _showBookSnack('没搜到，表单内容已保留');
        return;
      }

      BookLookup? book;
      if (candidates.length == 1) {
        book = await api.fetchBySubject(candidates.first.subjectId);
      } else {
        book = await _pickBookCandidate(context, candidates, api);
      }
      if (!mounted) return;
      setState(() => _isRetryingBook = false);
      if (book == null || !book.found) {
        _showBookSnack('没搜到，表单内容已保留');
        return;
      }
      await _applyBookLookup(book);
    } on BookSvcUnavailable catch (_) {
      if (mounted) setState(() => _isRetryingBook = false);
      _showBookSnack('查书服务未连接');
    } catch (e) {
      if (mounted) setState(() => _isRetryingBook = false);
      _showBookSnack('重查失败：$e');
    }
  }

  Future<BookLookup?> _pickBookCandidate(
    BuildContext context,
    List<BookCandidate> candidates,
    BooksApi api,
  ) async {
    return showModalBottomSheet<BookLookup>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('选择版本', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: candidates.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (_, index) {
                  final candidate = candidates[index];
                  return ListTile(
                    leading: candidate.coverUrl.isNotEmpty
                        ? CachedNetworkImage(
                            imageUrl: candidate.coverUrl,
                            httpHeaders: const {'Referer': 'https://m.douban.com/'},
                            width: 36,
                            height: 50,
                            fit: BoxFit.cover,
                            cacheManager: AppImageCacheManager.instance,
                            placeholder: (_, __) => const Icon(Icons.book),
                            errorWidget: (_, __, ___) => const Icon(Icons.book),
                          )
                        : const Icon(Icons.book),
                    title: Text(candidate.title),
                    subtitle: Text(candidate.subtitle),
                    onTap: () async {
                      final result = await api.fetchBySubject(candidate.subjectId);
                      if (ctx.mounted) Navigator.pop(ctx, result);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _applyBookLookup(BookLookup book) async {
    if (book.title.isNotEmpty) _nameController.text = book.title;

    final attributeProvider = context.read<AttributeProvider>();
    // Drop stale book fields from the first scan so a retry cannot duplicate them.
    final noteParts = _noteController.text
        .split('\n')
        .where((line) =>
            !line.startsWith('描述:') &&
            !line.startsWith('作者:') &&
            !line.startsWith('出版社:'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();

    final categoryId = _selectedCategoryId;
    if (categoryId != null && categoryId.isNotEmpty) {
      // Category may have changed from 其他 to 书籍; re-read its attributes.
      final attributes = await attributeProvider.getAttributesForCategory(categoryId);
      final attrByName = {for (final attr in attributes) attr.name: attr};
      final fields = <String, String>{
        '作者': book.authors.join('、'),
        '出版社': book.publisher,
        '描述': _clipText(book.intro, 200),
      };
      final matched = <String>{};
      for (final entry in fields.entries) {
        if (entry.value.isEmpty) continue;
        final attr = attrByName[entry.key];
        if (attr != null) {
          _customAttributes[attr.id] = entry.value;
          matched.add(entry.key);
        }
      }
      for (final entry in fields.entries) {
        if (entry.value.isNotEmpty && !matched.contains(entry.key)) {
          noteParts.add('${entry.key}: ${entry.value}');
        }
      }
    } else {
      if (book.authors.isNotEmpty) noteParts.add('作者: ${book.authors.join('、')}');
      if (book.publisher.isNotEmpty) noteParts.add('出版社: ${book.publisher}');
      if (book.intro.isNotEmpty) noteParts.add('描述: ${_clipText(book.intro, 200)}');
    }
    _noteController.text = noteParts.join('\n');

    if (book.coverUrl != null && book.coverUrl!.isNotEmpty) {
      await _downloadAndSetImage(book.coverUrl!);
    }
    // 重查路径同样应用二级分类提示
    await _applySubcategoryHint(book.subcategory);
    if (mounted) setState(() => _showBookNotFoundHint = false);
  }

  /// 二级分类 match-or-create：已存在同名则选中，不存在则自动创建（与 AI 识别一致）。
  Future<void> _applySubcategoryHint(String hint) async {
    if (hint.isEmpty) return;
    final categoryId = _selectedCategoryId;
    if (categoryId == null || categoryId.isEmpty) return;
    final categoryProvider = context.read<CategoryProvider>();
    final existing = categoryProvider.getSubcategoriesForCategory(categoryId);
    final matched = existing.firstWhereOrNull((s) => s.name == hint);
    if (matched != null) {
      if (mounted) setState(() => _selectedSubcategoryId = matched.id);
      return;
    }
    final currentHouse = context.read<HouseProvider>().currentHouse;
    if (currentHouse == null) return;
    await categoryProvider.addSubcategory(categoryId: categoryId, name: hint);
    final refreshed = categoryProvider.getSubcategoriesForCategory(categoryId);
    final created = refreshed.firstWhereOrNull((s) => s.name == hint);
    if (created != null && mounted) {
      setState(() => _selectedSubcategoryId = created.id);
    }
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
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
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
          const SizedBox(width: 8),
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
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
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
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '基本信息',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 16),
            _buildCoverSection(),
            const SizedBox(height: 16),
            _buildNameField(),
            const SizedBox(height: 16),
            _buildLocationSelector(),
            const SizedBox(height: 16),
            _buildCategorySelector(),
            const SizedBox(height: 16),
            _buildSubcategorySelector(),
            const SizedBox(height: 16),
            _buildQuantitySection(),
            const SizedBox(height: 16),
            _buildLowStockReminderSection(),
            const SizedBox(height: 16),
            _buildPriceSection(),
            const SizedBox(height: 16),
            _buildTagSection(),
            const SizedBox(height: 16),
            _buildNoteField(),
          ],
        ),
      ),
    );
  }

  Widget _buildCoverSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('封面'),
        const SizedBox(height: 8),
        Container(
          width: 100,
          height: 100,
          decoration: BoxDecoration(
            border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(12),
          ),
          child: _localPickedFile != null
              ? ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.file(_localPickedFile!, fit: BoxFit.cover),
                )
              : _imagePath != null
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: RemoteImage(
                        imageFile: _imagePath,
                        tier: ImageTier.thumb,
                        width: 100,
                        height: 100,
                      ),
                    )
                  : IconButton(
                  icon: Icon(Icons.add_a_photo, size: 40, color: Theme.of(context).colorScheme.outline),
                  onPressed: () => _showImagePicker(),
                ),
        ),
        if (_imagePath != null || _localPickedFile != null)
          TextButton(
            onPressed: () => setState(() {
              _imagePath = null;
              _localPickedFile = null;
            }),
            child: const Text('移除封面'),
          ),
      ],
    );
  }

  /// AI 识图 / 扫码流程产出的本地图片：先本地预览，再上传服务器
  Future<void> _adoptLocalImage(String path, {bool deleteAfterUpload = false}) async {
    final file = File(path);
    if (!await file.exists()) return;
    setState(() => _localPickedFile = file);
    try {
      final imagesApi = ImagesApi(ApiClient.instance);
      final serverFile = await imagesApi.uploadImage(file);
      if (mounted) {
        setState(() => _imagePath = serverFile);
      }
      // 拍照来源（AI识图/扫码拍照）：上传成功后删除本地副本，预览回退服务器图
      if (deleteAfterUpload) {
        try {
          if (mounted) setState(() => _localPickedFile = null);
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('图片上传失败: $e');
      if (mounted) {
        setState(() => _imagePath = path);
      }
    }
  }

  Future<void> _showImagePicker() async {
    final picker = ImagePicker();
    final source = await showDialog<ImageSource>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('选择图片来源'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, ImageSource.camera),
            child: const Text('相机'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, ImageSource.gallery),
            child: const Text('相册'),
          ),
        ],
      ),
    );

    if (source != null) {
      final pickedFile = await picker.pickImage(source: source);
      if (pickedFile != null) {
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

        // 先用本地文件预览，再上传服务器
        setState(() {
          _localPickedFile = File(targetPath);
        });
        try {
          final imagesApi = ImagesApi(ApiClient.instance);
          final serverFile = await imagesApi.uploadImage(File(targetPath));
          if (mounted) {
            setState(() {
              _imagePath = serverFile;
            });
          }
          // 拍照来源：上传成功后删除本地压缩副本，预览回退服务器图
          if (source == ImageSource.camera) {
            try {
              if (mounted) setState(() => _localPickedFile = null);
              final f = File(targetPath);
              if (await f.exists()) await f.delete();
            } catch (_) {}
          }
        } catch (e) {
          debugPrint('图片上传失败: $e');
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('图片上传失败，请检查服务器连接')),
            );
          }
        }
      }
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

  Widget _buildNameField() {
    return TextFormField(
      key: _nameFieldKey,
      controller: _nameController,
      decoration: InputDecoration(
        labelText: '物品名称 *',
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        prefixIcon: const Icon(Icons.inventory_2),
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
            const SizedBox(height: 8),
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
              const SizedBox(height: 8),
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
              const SizedBox(height: 8),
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
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('添加'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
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
            labelText: '二级分类名称',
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
                      content: Text('添加失败：$e'),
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
              const SizedBox(height: 8),
              Text('暂无可选空间，请先创建空间', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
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
            const SizedBox(height: 8),
            InkWell(
              onTap: () => _showSpacePickerBottomSheet(spaceProvider, currentHouse.id),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                decoration: BoxDecoration(
                  border: Border.all(
                    color: _fieldErrors.containsKey('space')
                        ? Theme.of(context).colorScheme.error
                        : Theme.of(context).colorScheme.outlineVariant,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.place, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        spacePath,
                        style: TextStyle(
                          color: selectedSpace != null ? null : Theme.of(context).colorScheme.outline,
                        ),
                      ),
                    ),
                    const Icon(Icons.arrow_drop_down),
                  ],
                ),
              ),
            ),
            if (_fieldErrors['space'] != null) ...[
              const SizedBox(height: 8),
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

  void _showSpacePickerBottomSheet(SpaceProvider spaceProvider, String houseId) {
    final allSpaces = spaceProvider.getAllSpacesExceptSpecial(houseId);
    final pendingSpace = spaceProvider.getPendingSpace(houseId);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => DraggableScrollableSheet(
        initialChildSize: 0.5,
        minChildSize: 0.3,
        maxChildSize: 0.8,
        expand: false,
        builder: (context, scrollController) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  Text('选择位置', style: AppText.titleLarge(context)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                controller: scrollController,
                padding: const EdgeInsets.all(8),
                children: [
                  if (pendingSpace != null)
                    ListTile(
                      dense: true,
                      contentPadding: const EdgeInsets.only(left: 16, right: 16),
                      leading: Icon(
                        _selectedSpaceId == pendingSpace.id ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                        color: _selectedSpaceId == pendingSpace.id ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.outline,
                      ),
                      title: Text(
                        '待整理',
                        style: TextStyle(
                          fontWeight: _selectedSpaceId == pendingSpace.id ? FontWeight.bold : FontWeight.normal,
                        ),
                      ),
                      trailing: Icon(Icons.inbox, size: 18, color: Theme.of(context).colorScheme.outline),
                      onTap: () {
                        setState(() {
                          _selectedSpaceId = pendingSpace.id;
                          _onSpaceChanged(pendingSpace);
                          _spaceCarryoverBanner = false;
                        });
                        _clearFieldError('space');
                        Navigator.pop(context);
                      },
                    ),
                  ..._buildSpaceTreeItems(allSpaces, null, spaceProvider, 0, context),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildSpaceTreeItems(List<models.Space> allSpaces, String? parentId, SpaceProvider spaceProvider, int level, BuildContext sheetContext) {
    final children = allSpaces.where((s) => s.parentId == parentId).toList();
    return children.map((space) {
      final subChildren = allSpaces.where((s) => s.parentId == space.id).toList();
      final isSelected = _selectedSpaceId == space.id;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.only(left: 16.0 * level + 16, right: 16),
            leading: Icon(
              isSelected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
              color: isSelected ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.outline,
            ),
            title: Text(
              space.name,
              style: TextStyle(
                fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
              ),
            ),
            trailing: subChildren.isNotEmpty
                ? Icon(Icons.folder, size: 18, color: Theme.of(context).colorScheme.outline)
                : null,
            onTap: () {
              setState(() {
                _selectedSpaceId = space.id;
                _onSpaceChanged(space);
                _spaceCarryoverBanner = false;
              });
              _clearFieldError('space');
              Navigator.pop(sheetContext);
            },
          ),
          ..._buildSpaceTreeItems(allSpaces, space.id, spaceProvider, level + 1, sheetContext),
        ],
      );
    }).toList();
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
              labelText: '数量 *',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              prefixIcon: const Icon(Icons.numbers),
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
        const SizedBox(width: 12),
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
        labelText: '单位',
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 15),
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
        labelText: '最低库存阈值（选填）',
        hintText: '数量小于等于该值时提醒',
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        prefixIcon: const Icon(Icons.notifications_none),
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
            labelText: '单位',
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

  Widget _buildPriceSection() {
    return Column(
      children: [
        TextFormField(
          controller: _priceController,
          decoration: InputDecoration(
            labelText: '单价（选填，不填则归入等待估值）',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            prefixIcon: const Icon(Icons.attach_money),
            prefixText: '¥ ',
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (value) {
            if (_isCalculating) return;
            _isCalculating = true;
            setState(() {
              final price = double.tryParse(value);
              final quantity = int.tryParse(_quantityController.text) ?? 1;
              if (price != null) {
                _totalPriceController.text = (price * quantity).toStringAsFixed(2);
              } else {
                _totalPriceController.clear();
              }
            });
            _isCalculating = false;
          },
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _totalPriceController,
          decoration: InputDecoration(
            labelText: '总价（选填）',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            prefixIcon: const Icon(Icons.money),
            prefixText: '¥ ',
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (value) {
            if (_isCalculating) return;
            _isCalculating = true;
            setState(() {
              final total = double.tryParse(value);
              final quantity = int.tryParse(_quantityController.text) ?? 1;
              if (total != null && quantity > 0) {
                _priceController.text = (total / quantity).toStringAsFixed(2);
              } else {
                _priceController.clear();
              }
            });
            _isCalculating = false;
          },
        ),
      ],
    );
  }

  Widget _buildTagSection() {
    return Consumer2<TagProvider, HouseProvider>(
      builder: (context, tagProvider, houseProvider, _) {
        final currentHouse = houseProvider.currentHouse;
        if (currentHouse != null && tagProvider.tags.isEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            tagProvider.loadTags();
          });
        }

        final tags = tagProvider.tags;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('标签（选填）', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                const Spacer(),
                TextButton.icon(
                  onPressed: () => _showAddTagDialog(tagProvider, currentHouse),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('添加'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: tags.map((tag) {
                final isSelected = _selectedTags.contains(tag.name);
                return FilterChip(
                  label: Text(tag.name),
                  selected: isSelected,
                  showCheckmark: false,
                  onSelected: (selected) {
                    setState(() {
                      if (selected) {
                        if (!_selectedTags.contains(tag.name)) {
                          _selectedTags.add(tag.name);
                        }
                      } else {
                        _selectedTags.remove(tag.name);
                      }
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

  Future<void> _showAddTagDialog(TagProvider tagProvider, models.House? currentHouse) async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('添加新标签'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            labelText: '标签名称',
            hintText: '请输入标签名称',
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
            onPressed: () {
              if (controller.text.trim().isNotEmpty) {
                Navigator.pop(context, controller.text.trim());
              }
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );

    if (result != null && result.isNotEmpty && currentHouse != null) {
      setState(() {
        if (!_selectedTags.contains(result)) {
          _selectedTags.add(result);
        }
      });
      await tagProvider.addTag(houseId: currentHouse.id, name: result);
    }
  }

  Widget _buildNoteField() {
    return TextFormField(
      controller: _noteController,
      decoration: InputDecoration(
        labelText: '备注',
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        prefixIcon: const Icon(Icons.note),
      ),
      maxLines: 2,
    );
  }

  Widget _buildExtendedInfoSection() {
    return Consumer3<AttributeProvider, CategoryProvider, HouseProvider>(
      builder: (context, attributeProvider, categoryProvider, houseProvider, _) {
        final currentHouse = houseProvider.currentHouse;
        if (currentHouse == null) return const SizedBox();

        final category = categoryProvider.categories.firstWhere(
          (c) => c.name == _selectedCategory,
          orElse: () => models.Category(id: '', houseId: currentHouse.id, name: '其他', icon: null, sortOrder: 0, createdAt: DateTime.now()),
        );

        return FutureBuilder<List<models.Attribute>>(
          future: _extAttributes(attributeProvider, category.id),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: ErrorStateView(
                  compact: true,
                  expand: false,
                  message: '未能加载扩展属性',
                  detail: snapshot.error.toString(),
                  onRetry: () => setState(() {
                    _extAttributesFuture = null;
                    _extAttributesCategoryId = null;
                  }),
                ),
              );
            }
            if (!snapshot.hasData) {
              return const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                ),
              );
            }

            final attributes = snapshot.data!;
            
            if (attributes.isEmpty) {
              return const SizedBox();
            }

            return Card(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '扩展信息',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        IconButton(
                          icon: const Icon(Icons.edit, size: 18),
                          tooltip: '编辑分类',
                          onPressed: () {
                            final categoryProvider = context.read<CategoryProvider>();
                            final category = categoryProvider.categories.firstWhereOrNull(
                              (c) => c.id == _selectedCategoryId,
                            );
                            if (category != null) {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => CategoryEditPage(category: category),
                                ),
                              );
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    ...attributes.map((attr) => _buildAttributeField(attr)),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildAttributeField(models.Attribute attribute) {
    final options = attribute.options?.split(';') ?? [];
    final currentValue = _customAttributes[attribute.id] ?? '';

    return Padding(
      key: ValueKey('attr_${attribute.id}_$currentValue'),
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(attribute.name),
          if (attribute.hint != null)
            Text(attribute.hint!, style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 8),
          _buildAttributeInput(attribute, currentValue, options),
        ],
      ),
    );
  }

  Widget _buildAttributeInput(models.Attribute attribute, String currentValue, List<String> options) {
    switch (attribute.type) {
      case 'number':
        return TextFormField(
          initialValue: currentValue,
          decoration: InputDecoration(
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (value) => _customAttributes[attribute.id] = value,
        );
      case 'duration':
        if (attribute.name == '保质期') {
          return _buildDurationField(attribute, currentValue, options, '过期日期', '生产日期');
        } else if (attribute.name == '保修期') {
          return _buildDurationField(attribute, currentValue, options, '过保日期', '购买日期');
        }
        return _buildDurationField(attribute, currentValue, options, '', '');
      case 'date':
        return InkWell(
          onTap: () async {
            final date = await showDatePicker(
              context: context,
              initialDate: currentValue.isNotEmpty
                  ? DateTime.parse(currentValue)
                  : DateTime.now(),
              firstDate: DateTime.now().subtract(const Duration(days: 365 * 10)),
              lastDate: DateTime.now().add(const Duration(days: 365 * 10)),
            );
            if (date != null) {
              setState(() {
                _customAttributes[attribute.id] = _formatDate(date);
                _tryCalculateTargetDate(attribute.name);
              });
            }
          },
          child: InputDecorator(
            decoration: InputDecoration(
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  currentValue.isNotEmpty ? currentValue : '请选择',
                  style: TextStyle(color: currentValue.isNotEmpty ? null : Theme.of(context).colorScheme.onSurfaceVariant),
                ),
                const Icon(Icons.calendar_today),
              ],
            ),
          ),
        );
      case 'select':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: options.map((opt) {
                final isSelected = currentValue == opt;
                return FilterChip(
                  label: Text(opt),
                  selected: isSelected,
                  showCheckmark: false,
                  onSelected: (selected) {
                    setState(() {
                      if (selected) {
                        _customAttributes[attribute.id] = opt;
                      } else {
                        _customAttributes.remove(attribute.id);
                      }
                    });
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 4),
            TextButton.icon(
              onPressed: () => _showAddAttributeOptionDialog(attribute),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('添加选项'),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
            ),
          ],
        );
      case 'multi_select':
        final selectedValues = currentValue.isNotEmpty ? currentValue.split(';') : <String>[];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: options.map((opt) {
                final isSelected = selectedValues.contains(opt);
                return FilterChip(
                  label: Text(opt),
                  selected: isSelected,
                  showCheckmark: false,
                  onSelected: (selected) {
                    setState(() {
                      if (selected) {
                        selectedValues.add(opt);
                      } else {
                        selectedValues.remove(opt);
                      }
                      if (selectedValues.isNotEmpty) {
                        _customAttributes[attribute.id] = selectedValues.join(';');
                      } else {
                        _customAttributes.remove(attribute.id);
                      }
                    });
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 4),
            TextButton.icon(
              onPressed: () => _showAddAttributeOptionDialog(attribute),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('添加选项'),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
            ),
          ],
        );
      case 'link':
        return TextFormField(
          initialValue: currentValue,
          decoration: InputDecoration(
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            prefixIcon: const Icon(Icons.link),
            hintText: '请输入链接地址',
          ),
          keyboardType: TextInputType.url,
          maxLines: 1,
          onChanged: (value) => _customAttributes[attribute.id] = value,
        );
      case 'text':
        return TextFormField(
          initialValue: currentValue,
          decoration: InputDecoration(
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          minLines: 2,
          maxLines: null,
          onChanged: (value) => _customAttributes[attribute.id] = value,
        );
      default:
        return TextFormField(
          initialValue: currentValue,
          decoration: InputDecoration(
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          maxLines: 1,
          onChanged: (value) => _customAttributes[attribute.id] = value,
        );
    }
  }

  Future<void> _showAddAttributeOptionDialog(models.Attribute attribute) async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('添加${attribute.name}选项'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            labelText: '选项名称',
            hintText: '请输入选项名称',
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
            onPressed: () {
              if (controller.text.trim().isNotEmpty) {
                Navigator.pop(context, controller.text.trim());
              }
            },
            child: const Text('添加'),
          ),
        ],
      ),
    );

    if (result != null && result.isNotEmpty) {
      final attributeProvider = context.read<AttributeProvider>();
      final currentOptions = attribute.options ?? '';
      final newOptions = currentOptions.isEmpty ? result : '$currentOptions;$result';
      await attributeProvider.updateAttributeOptions(attribute.id, newOptions);
      setState(() {});
    }
  }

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
          _customAttributes[targetDateAttr.id] = _formatDate(targetDate);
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
                borderRadius: BorderRadius.circular(12),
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
        const SizedBox(width: 8),
        Expanded(
          flex: 1,
          child: DropdownButtonFormField<String>(
            value: selectedUnit,
            decoration: InputDecoration(
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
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
        _customAttributes[targetDateAttr.id] = _formatDate(targetDate);
      });
    } catch (_) {
      // 日期解析失败
    }
  }

  Widget _buildSubmitButton() {
    // 主次对调（§6.1-4）：右 = 「保存继续」FilledButton 主按钮（高频，内嵌进度），
    // 左 = 「保存返回」OutlinedButton 次按钮；提交中两按钮禁用。
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _isSubmitting ? null : () => _submitForm(stayOnPage: false),
              icon: const Icon(Icons.save),
              label: const Text('保存返回'),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton.icon(
              onPressed: _isSubmitting ? null : () => _submitForm(stayOnPage: true),
              icon: _isSubmitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save),
              label: const Text('保存继续'),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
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

  String _formatDate(DateTime date) {
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }
}
