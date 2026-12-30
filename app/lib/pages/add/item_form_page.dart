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
import '../../widgets/error_state_view.dart';
import '../../widgets/budgeted_file_image.dart';
import '../../widgets/danger_confirm_dialog.dart';
import 'package:http/http.dart' as http;
import '../../services/ai_gateway.dart';
import '../../services/ai_candidate_chain.dart';
import '../../domain/ai_prefill_snapshot.dart';
import '../../services/barcode_service.dart';
import '../../services/book_local_fallback.dart';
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
import '../../providers/family_ai_provider.dart';
import '../../models/models.dart' as models;
import '../../widgets/item_edit_shared.dart';
import 'barcode_scanner_page.dart';
import 'ai_vision_scan_page.dart';
import '../../services/image_rotate.dart';
import '../../utils/remote_image_guard.dart';
import '../../utils/space_path.dart';
import 'ai_chat_page.dart';
import 'entry_mode.dart';
import 'entry_defaults_store.dart';
import 'item_template_store.dart';
import '../profile/ai_settings_page.dart';
import '../../theme/app_text.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_shape.dart';
import '../../../theme/data_palette.dart';
import '../../theme/app_icon_size.dart';
import '../../widgets/filter_chip.dart';
part 'form_sections/cover_book.dart';
part 'form_sections/ai_prefill.dart';
part 'form_sections/vision_flow.dart';
part 'form_sections/basic_fields.dart';
part 'form_sections/quantity_fields.dart';
part 'form_sections/submit_flow.dart';

/// v1.14.2 R24⑤：模板「只填空字段」——用户已显式选择追踪模式时不覆盖。
bool shouldApplyTemplateTrackingMode(bool touched, String? templateMode) =>
    !touched && (templateMode == 'serial' || templateMode == 'qty');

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

class _ItemFormPageState extends State<ItemFormPage> with ItemEditShared, ItemFormCoverBook, ItemAiPrefill, ItemFormVisionFlow, ItemFormBasicFields, ItemFormQuantityFields, ItemFormSubmitFlow {
  @override
  final _formKey = GlobalKey<FormState>();
  @override
  final _nameController = TextEditingController();
  @override
  final _quantityController = TextEditingController(text: '1');
  @override
  final _unitController = TextEditingController(text: '件');
  @override
  final _priceController = TextEditingController();
  @override
  final _totalPriceController = TextEditingController();
  @override
  final _noteController = TextEditingController();

  @override
  String? _selectedCategory;
  @override
  String? _selectedCategoryId;
  @override
  String? _selectedSubcategoryId;
  @override
  String? _selectedSpaceId;
  // v1.13.1 批次 2：选填折叠组默认收起；模板/预填/校验命中时自动展开。
  @override
  bool _moreDetailsExpanded = false;
  @override
  List<String> _selectedTags = [];
  @override
  Map<String, String> _customAttributes = {};

  // v1.11.0 C2：计数方式（'qty' 按数量 / 'serial' 逐件，§2.2 A6）。
  @override
  String _trackingMode = 'qty';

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
  @override
  Widget _buildTagSection() => buildTagSection();
  @override
  Widget _buildNoteField() => buildNoteField();
  @override
  Widget _buildPriceSection() => buildPriceSection();
  Widget _buildExtendedInfoSection() => buildExtendedInfoSection();

  @override
  String? _imagePath;
  // 刚拍照/选图后尚未上传成功时的本地预览文件
  @override
  File? _localPickedFile;
  @override
  bool _isRotatingCover = false;
  @override
  bool _isCroppingCover = false; // v1.9.4 I11：表单封面裁剪中

  // ISBN 查书兜底状态
  bool _showBookNotFoundHint = false;
  @override
  bool _isRetryingBook = false;
  // v1.15.0 V5：封面上传状态机（null=空闲 / processing / uploading / failed）
  @override
  String? _coverUploadState;

  // 防重复提交：保存按钮在 await addItem 期间仍可点击，连点会写出两条记录。
  @override
  bool _isSubmitting = false;
  @override
  final _lowStockThresholdController = TextEditingController();

  // ---- inline 校验（§6.1-1）：字段级错误，提交时写入，修改对应字段时清除 ----
  @override
  Map<String, String> _fieldErrors = {};
  @override
  final _nameFieldKey = GlobalKey();
  @override
  final _spaceFieldKey = GlobalKey();
  @override
  final _categoryFieldKey = GlobalKey();
  @override
  final _quantityFieldKey = GlobalKey();

  // ---- 未保存离开保护（§6.1-2）----
  /// 表单基线签名：默认值/沿用值应用完成后快照一次；
  /// 保存继续重置表单后重新快照。扫码/AI 预填不重新快照 → 预填内容受离开保护。
  @override
  String? _baselineSignature;
  /// 刚保存成功：本次离开是保存后的正常返回，不再弹确认。
  @override
  bool _justSaved = false;




  /// 未保存离开确认：取消按钮默认焦点，主按钮「放弃修改」用 error 色（不可恢复）。

  /// 滚动到第一个有错误的字段（布局顺序：名称 → 位置 → 分类 → 数量）。

  @override
  void _clearFieldError(String key) {
    if (_fieldErrors.containsKey(key)) {
      setState(() => _fieldErrors.remove(key));
    }
  }

  /// 折叠组内已填写的选填项数量（二级分类/追踪模式/低库存提醒/价格/标签/备注）。
  /// v1.13.3：封面已提为独立卡（常态可见），不再计入折叠项。
  @override
  int _filledOptionalCount() {
    var n = 0;
    if (_selectedSubcategoryId != null && _selectedSubcategoryId!.isNotEmpty) n++;
    if (_trackingMode != 'qty') n++;
    if (_lowStockThresholdController.text.trim().isNotEmpty) n++;
    if (_priceController.text.trim().isNotEmpty) n++;
    if (_selectedTags.isNotEmpty) n++;
    if (_noteController.text.trim().isNotEmpty) n++;
    return n;
  }

  @override
  void _expandMoreDetails() {
    if (!_moreDetailsExpanded && mounted) {
      setState(() => _moreDetailsExpanded = true);
    }
  }

  /// 位置是否已确定（空间页上下文 / 沿用上一件 / AI 识别），
  /// 已确定时不再让后续结果或默认逻辑覆盖。
  @override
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
  @override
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

  /// v1.11.9 改动 1：套用快速录入模板。
  ///
  /// 只填**当前为空**的字段，不覆盖用户已输入内容；分类套上后触发二级分类联动
  /// （对齐 [basic_fields] 选分类时的 `loadSubcategories`）。
  /// 模板里的品牌/储藏方式/保质期/保修月数在表单无独立控件，按
  /// [ai_prefill] 的既有约定以文本形式并入备注（表单不新增控件）。
  Future<void> _applyTemplate(BuildContext context) async {
    final store = ItemTemplateStore();
    final templates = await store.listTemplates();
    if (!mounted || !context.mounted) return;
    if (templates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('暂无模板，可先在物品详情页「另存为模板」')),
      );
      return;
    }

    // v1.13.3：弹层内管理模板（重命名 / 删除），StatefulBuilder 局部刷新留在弹层继续套用。
    var shown = List<Map<String, dynamic>>.from(templates);
    Map<String, dynamic>? picked = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          title: Text('选择模板', style: AppText.titleLarge(context)),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.6,
            ),
            child: SizedBox(
              width: double.maxFinite,
              // v1.13.14 第 6 项：模板列表改懒加载（此前一次性构造全部模板行）
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: shown.length,
                itemBuilder: (context, index) {
                  final t = shown[index];
                  return ListTile(
                    key: ValueKey('tpl-${t['name'] ?? index}'),
                    title: Text(t['name'] as String? ?? '未命名'),
                    subtitle: Text(_templateSummary(t)),
                    onTap: () => Navigator.pop(dialogCtx, t),
                    trailing: PopupMenuButton<String>(
                      icon: const Icon(Icons.more_vert_outlined,
                          size: AppIconSize.md),
                      onSelected: (action) async {
                        final name = t['name'] as String? ?? '';
                        if (action == 'rename') {
                          await _renameTemplate(dialogCtx, setDialogState,
                              store, name, (fresh) => shown = fresh);
                        } else if (action == 'delete') {
                          final ok =
                              await _confirmDeleteTemplate(dialogCtx, name);
                          if (ok != true) return;
                          await store.deleteTemplate(name);
                          final fresh = await store.listTemplates();
                          if (dialogCtx.mounted) {
                            setDialogState(() => shown = fresh);
                          }
                          if (fresh.isEmpty && dialogCtx.mounted) {
                            Navigator.pop(dialogCtx);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                    content: Text(
                                        '暂无模板，可先在物品详情页「另存为模板」')),
                              );
                            }
                          }
                        }
                      },
                      itemBuilder: (ctx) => [
                        const PopupMenuItem(
                          value: 'rename',
                          child: Text('重命名'),
                        ),
                        PopupMenuItem(
                          value: 'delete',
                          child: Text(
                            '删除',
                            style: TextStyle(
                                color:
                                    Theme.of(dialogCtx).colorScheme.error),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    if (picked == null || !mounted || !context.mounted) return;

    // ---- 备注补充行：模板里无独立控件的字段（品牌/储藏/保质期/保修）----
    final extraNote = <String>[];
    final brand = picked['brand'] as String?;
    if (brand != null && brand.isNotEmpty) extraNote.add('品牌: $brand');
    final storage = picked['storage_method'] as String?;
    if (storage != null && storage.isNotEmpty) extraNote.add('储藏方式: $storage');
    final shelf = picked['shelf_life'];
    if (shelf is int && shelf > 0) extraNote.add('保质期: $shelf 天');
    final warranty = picked['warranty_months'];
    if (warranty is int && warranty > 0) extraNote.add('保修: $warranty 个月');

    final optionalBefore = _filledOptionalCount();
    setState(() {
      if (_nameController.text.trim().isEmpty) {
        final n = picked['name'] as String?;
        if (n != null && n.isNotEmpty) _nameController.text = n;
      }
      if (_unitController.text.trim().isEmpty) {
        final u = picked['unit'] as String?;
        if (u != null && u.isNotEmpty) _unitController.text = u;
      }
      if (_priceController.text.trim().isEmpty) {
        final p = picked['price'];
        if (p is num) _priceController.text = p.toString();
      }
      if (_noteController.text.trim().isEmpty) {
        final n = picked['note'] as String?;
        final buf = <String>[];
        if (n != null && n.isNotEmpty) buf.add(n);
        buf.addAll(extraNote);
        if (buf.isNotEmpty) _noteController.text = buf.join('\n');
      } else if (extraNote.isNotEmpty) {
        _noteController.text = '${_noteController.text}\n${extraNote.join('\n')}';
      }
      if (_selectedTags.isEmpty) {
        final tags = picked['tags'] as String?;
        if (tags != null && tags.isNotEmpty) {
          _selectedTags = tags.split(',').where((t) => t.trim().isNotEmpty).toList();
        }
      }
      if (_customAttributes.isEmpty) {
        final attrs = picked['custom_attributes'];
        if (attrs is String && attrs.isNotEmpty) {
          try {
            final decoded = jsonDecode(attrs);
            if (decoded is Map<String, dynamic>) {
              _customAttributes = {for (final e in decoded.entries) e.key: e.value.toString()};
            }
          } catch (_) {
            // 模板属性解析失败不阻塞套用
          }
        }
      }
      if (_selectedCategoryId == null || _selectedCategoryId!.isEmpty) {
        final cid = picked['category_id'] as String?;
        final cname = picked['category'] as String?;
        if (cid != null && cid.isNotEmpty && cname != null && cname.isNotEmpty) {
          _selectedCategoryId = cid;
          _selectedCategory = cname;
          _selectedSubcategoryId = picked['subcategory_id'] as String?;
          context.read<CategoryProvider>().loadSubcategories(cid);
        }
      }
      final tm = picked['tracking_mode'] as String?;
      if (shouldApplyTemplateTrackingMode(_trackingModeTouched, tm)) _trackingMode = tm!;
    });
    if (_filledOptionalCount() > optionalBefore) _expandMoreDetails();
    if (!context.mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已套用模板「${picked['name'] ?? ''}」，只填空字段')),
    );
  }

  /// v1.13.3：重命名模板（弹层内，不关「选择模板」窗）。
  Future<void> _renameTemplate(
    BuildContext dialogCtx,
    StateSetter setDialogState,
    ItemTemplateStore store,
    String oldName,
    void Function(List<Map<String, dynamic>>) onFresh,
  ) async {
    final controller = TextEditingController(text: oldName);
    controller.selection = TextSelection.collapsed(offset: oldName.length);
    final newName = await showDialog<String>(
      context: dialogCtx,
      builder: (ctx) => AlertDialog(
        title: const Text('重命名模板'),
        content: TextFormField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: '模板名称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (newName == null || !dialogCtx.mounted) return;
    final trimmed = newName.trim();
    if (trimmed.isEmpty || trimmed == oldName) return;
    final ok = await store.renameTemplate(oldName, trimmed);
    if (!dialogCtx.mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(dialogCtx).showSnackBar(
        const SnackBar(content: Text('已有同名模板')),
      );
      return;
    }
    final fresh = await store.listTemplates();
    if (dialogCtx.mounted) setDialogState(() => onFresh(fresh));
  }

  /// v1.13.3：删除模板二次确认（复用既有危险确认组件）。
  Future<bool?> _confirmDeleteTemplate(BuildContext dialogCtx, String name) {
    return showActionConfirmDialog(
      context: dialogCtx,
      title: '删除模板',
      message: '确定删除模板「$name」？不影响已录入物品',
      confirmLabel: '删除',
      danger: true,
    );
  }

  /// 模板摘要（用于选择列表副标题）。
  String _templateSummary(Map<String, dynamic> t) {
    final parts = <String>[];
    final cat = t['category'] as String?;
    if (cat != null && cat.isNotEmpty) parts.add(cat);
    final unit = t['unit'] as String?;
    if (unit != null && unit.isNotEmpty) parts.add(unit);
    if (t['price'] is num) parts.add('¥${t['price']}');
    return parts.isEmpty ? '字段预设' : parts.join(' · ');
  }




  @override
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
          if (discard && mounted && context.mounted) {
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
              // v1.13.1 批次 2：套用模板前置到表单顶部（只填空字段，不覆盖已输入）。
              Align(
                alignment: Alignment.centerRight,
                child: Tooltip(
                  message: '套用模板（只填空字段）',
                  child: TextButton.icon(
                    onPressed: () => _applyTemplate(context),
                    icon: const Icon(Icons.bookmark_outlined, size: AppIconSize.sm),
                    label: const Text('套用模板'),
                  ),
                ),
              ),
              // v1.13.3：封面提到表单最上面（「套用模板」工具行之后、基本信息卡之前）。
              _buildCoverCard(),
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

  /// 位置沿用提示条（P1-3）：warning 提示点 + surfaceContainerLow 底，
  /// 「取消固定」清空位置并解除钉住，改为用户手动选择。













  @override
  bool _isCalculating = false;

  // v1.13.14 第 6 项：表单 7 个 controller 此前从未释放（反复进出录入页持续泄漏）。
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





  /// 必填项校验（§6.1-1）：返回字段级错误（key → 提示文案），
  /// 由调用方写入 _fieldErrors 显示为 inline 文本 + 顶部汇总。
  /// 位置缺失时沿用原逻辑先尝试自动补默认空间。



  /// 手动录入的「保存继续」：原地清空表单，保留位置/分类/二级分类。

}
