import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:collection/collection.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:http/http.dart' as http;
import '../../utils/external_link.dart';
import '../../domain/item_quantity.dart';
import 'dart:io';
import '../../api/api_client.dart';
import '../../api/images_api.dart';
import '../../api/items_api.dart' show ItemConflictException;
import '../../services/image_rotate.dart';
import '../../models/models.dart' as models;
import '../../providers/item_provider.dart';
import '../../providers/space_provider.dart';
import '../../providers/attribute_provider.dart';
import '../../providers/category_provider.dart';
import '../../providers/house_provider.dart';
import '../../providers/tag_provider.dart';
import '../../providers/loan_provider.dart';
import '../../providers/settings_provider.dart';
import '../qr/qr_label_page.dart';
import '../loan/loan_create_sheet.dart';
import '../loan/loan_detail_page.dart';
import '../loan/loan_list_page.dart';
import '../add/item_template_store.dart';
import '../../widgets/remote_image.dart';
import '../../widgets/photo_preview.dart';
import '../../widgets/space_target_selector.dart';
import '../../widgets/item_edit_shared.dart';
import '../../widgets/item_documents_section.dart';
import '../../widgets/item_maintenance_section.dart';
import '../../widgets/unsaved_guard.dart';
import '../../utils/maintenance_cycle.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/budgeted_file_image.dart';
import '../../theme/app_text.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_icon_size.dart';
import 'detail_sections/usage_increment_button.dart';
import '../../widgets/filter_chip.dart';
part 'detail_sections/cover.dart';
part 'detail_sections/quantity_log.dart';
part 'detail_sections/move_actions.dart';
part 'detail_sections/summary_sections.dart';
part 'detail_sections/category_fields.dart';
part 'detail_sections/location_fields.dart';
part 'detail_sections/quantity_fields.dart';
part 'detail_sections/save_flow.dart';

class ItemDetailPage extends StatefulWidget {
  final models.Item item;
  final bool isCopy;
  final bool isSplit;

  /// v1.15.3 B5：有图网格卡→详情封面 Hero 飞行 tag（带来源前缀防双 Tab 冲突）；
  /// null 或物品无图时不飞。
  final String? heroTag;

  const ItemDetailPage({
    super.key,
    required this.item,
    this.isCopy = false,
    this.isSplit = false,
    this.heroTag,
  });

  @override
  State<ItemDetailPage> createState() => _ItemDetailPageState();
}

class _ItemDetailPageState extends State<ItemDetailPage> with ItemEditShared, ItemDetailCover, ItemDetailQuantityLog, ItemDetailMoveActions, DetailSummarySections, DetailCategoryFields, DetailLocationFields, DetailQuantityFields, DetailSaveFlow, UnsavedGuard<ItemDetailPage> {
  @override
  final _formKey = GlobalKey<FormState>();
  @override
  final _nameController = TextEditingController();
  @override
  final _quantityController = TextEditingController();
  @override
  final _unitController = TextEditingController();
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

  // v1.11.0 C2：计数方式（'qty' 按数量 / 'serial' 逐件，§2.2 A6）。
  @override
  String _trackingMode = 'qty';

  // 扩展属性 Future 必须缓存：写在 build 里每次重建都重发请求，错误态也显示不出来
  // 数量流水（同样缓存，避免 rebuild 重发）
  @override
  Future<List<models.QuantityLog>>? _quantityLogsFuture;

  @override
  List<String> _selectedTags = [];
  @override
  Map<String, String> _customAttributes = {};

  // v1.13.2 批次 2：附件区加载回调计数（null = 未加载；仅在 >0 时头部显示胶囊）
  @override
  int? _documentCount;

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
  bool get attributeFieldHasKey => false;
  @override
  Future<void> Function(String url)? get onOpenTextLink => _launchUrl;
  @override
  Widget Function(models.Attribute attribute, String currentValue, List<String> options,
      String targetDateField, String sourceDateField) get durationFieldBuilder => _buildDurationField;
  @override
  void Function(String sourceDateName) get targetDateHook => _tryCalculateTargetDate;
  @override
  Future<void> Function(models.Space space) get onSpacePicked => (space) async {
    // 详情页位置切换需二次确认（移动语义），确认后才落字段
    final confirmed = await _showMoveConfirmDialog(space.name);
    if (confirmed) {
      setState(() {
        _selectedSpaceId = space.id;
        _onSpaceChanged(space);
      });
    }
  };

  @override
  bool get allowCrossHousePick => true;

  @override
  Future<void> Function(models.Space space, models.House targetHouse)?
      get onCrossHouseSpacePicked => (space, targetHouse) async {
    // H1 跨家庭转移：确认条已防误触，这里直接走 move 端点（服务端 house_id 跟目标空间走）
    final itemProvider = context.read<ItemProvider>();
    await itemProvider.moveItem(widget.item, space.id, targetHouseId: targetHouse.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已转移到「${targetHouse.name}」· ${space.name}')),
    );
    // 物品已不属于当前家庭，退出详情页回列表（已提交，不再走未保存拦截）
    leavePage();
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
  // 刚拍照/选图后尚未上传完成时的本地预览文件
  @override
  File? _localPickedFile;
  @override
  final _lowStockThresholdController = TextEditingController();

  @override
  bool _isCalculating = false;

  @override
  void initState() {
    super.initState();
    _nameController.text = widget.item.name;
    _quantityController.text = (widget.isCopy || widget.isSplit) ? '1' : widget.item.quantity.toString();
    _unitController.text = widget.item.unit;
    _priceController.text = widget.item.price?.toString() ?? '';
    if (widget.item.price != null) {
      _totalPriceController.text = (widget.item.price! * widget.item.quantity).toStringAsFixed(2);
    }
    _noteController.text = widget.item.note ?? '';
    _selectedCategory = widget.item.category ?? '其他';
    _selectedCategoryId = widget.item.categoryId;
    _selectedSubcategoryId = widget.item.subcategoryId;
    _selectedSpaceId = widget.item.spaceId;
    _trackingMode = widget.item.trackingMode;
    _selectedTags = widget.item.tags != null 
        ? (widget.item.tags!.split(',').where((t) => t.isNotEmpty).toList()) 
        : [];
    _imagePath = widget.item.imagePath;
    _localPickedFile = null;
    
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final categoryProvider = context.read<CategoryProvider>();
      if (_selectedCategoryId != null && _selectedCategoryId!.isNotEmpty) {
        categoryProvider.loadSubcategories(_selectedCategoryId!);
      }
    });
    
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final itemProvider = context.read<ItemProvider>();
      final attrs = await itemProvider.getItemAttributes(widget.item.id);
      if (mounted) {
        setState(() {
          _customAttributes = attrs;
          _lowStockThresholdController.text = attrs['_low_stock_threshold'] ?? '';
        });
        // v1.15.0 A2：属性装载完成后打基线快照（此后的修改才算「未保存」）
        captureUnsavedBaseline();
      }
    });

    if (!widget.isCopy && !widget.isSplit) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          _quantityLogsFuture =
              context.read<ItemProvider>().getQuantityLogs(widget.item.id);
        });
      });
    }
  }

  // ---- v1.15.0 A2：未保存修改离开保护（G11）----
  /// 详情页可编辑状态的快照；任一字段变化都算「未保存」。
  @override
  String unsavedSignature() {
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
      _trackingMode,
      _selectedTags.join('|'),
      attrs.map((e) => '${e.key}=${e.value}').join('|'),
      _imagePath,
      _localPickedFile?.path,
    ].join('§');
  }

  @override
  void dispose() {
    _nameController.dispose();
    _quantityController.dispose();
    _unitController.dispose();
    _priceController.dispose();
    _noteController.dispose();
    _lowStockThresholdController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String title = '物品详情';
    if (widget.isCopy) {
      title = '复制物品';
    } else if (widget.isSplit) {
      title = '拆分物品';
    }
    // v6 5.4：查看角色只读态——隐藏删除/移动/保存写入口，顶部只读横幅。
    // 编辑控件仍保留（服务端 403 二次裁决，App 已透传中文报错）。
    final canEdit = context.watch<HouseProvider>().canEdit;
    // v1.15.0 A2：脏态返回先弹确认（含周期维护区块登记的未保存状态）
    return guardPop(
      child: Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (!widget.isCopy && !widget.isSplit) ...[
            IconButton(
              icon: const Icon(Icons.qr_code_2_outlined),
              tooltip: '二维码标签',
              onPressed: () => _showQrLabel(context),
            ),
            // v1.11.9 改动 1：另存为模板（字段预设，非物品副本）
            if (canEdit)
              IconButton(
                icon: const Icon(Icons.bookmark_add_outlined),
                tooltip: '另存为模板',
                onPressed: () => _saveAsTemplate(context),
              ),
            if (canEdit)
              IconButton(
                tooltip: '删除物品',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _showDeleteDialog(context),
              ),
          ],
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          children: [
            if (!canEdit)
              Container(
                margin: const EdgeInsets.only(bottom: AppSpacing.lg),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Row(
                  children: [
                    Icon(Icons.visibility_outlined,
                        size: AppIconSize.sm, color: Theme.of(context).colorScheme.onSurfaceVariant),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        '查看角色仅可浏览，编辑需要「成员」或「屋主」权限',
                        style: AppText.bodySmall(context).copyWith(
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                      ),
                    ),
                  ],
                ),
              ),
            _buildHeaderCard(),
            const SizedBox(height: AppSpacing.lg),
            _buildOwnershipCard(),
            const SizedBox(height: AppSpacing.lg),
            _buildQuantityPriceCard(),
            const SizedBox(height: AppSpacing.lg),
            _buildNoteTagCard(),
            const SizedBox(height: AppSpacing.lg),
            _buildExtendedInfoSection(),
            const SizedBox(height: AppSpacing.lg),
            // v1.11.5 B3 批：借出/归还卡移到扩展信息卡之后——展示类信息（价格/补充/扩展）
            // 连续在前，借还操作沉到其后；守卫（!isCopy && !isSplit）与自带 SizedBox 一起平移，
            // 复制/拆分场景仍不显示该卡。纯顺序调整，零逻辑变更。
            if (!widget.isCopy && !widget.isSplit) ...[
              _buildLoanSection(),
              const SizedBox(height: AppSpacing.lg),
            ],
            if (!widget.isCopy && !widget.isSplit) ...[
              // v1.13.2 批次 2（方案 A）：静态配置（保修 → 周期维护）→
              // 动态历史（数量流水，纯只读）→ 资料（附件）；「使用+1」已迁至数量与价格卡。
              ...[
                if (_buildWarrantyCard() != null) ...[
                  _buildWarrantyCard()!,
                  const SizedBox(height: AppSpacing.lg),
                ],
                // v1.12.0 D2：周期维护 / 电池提醒独立区（动态属性，不随物品保存提交）
                ItemMaintenanceSection(item: widget.item, canEdit: canEdit),
                const SizedBox(height: AppSpacing.lg),
                _buildQuantityLogSection(),
                const SizedBox(height: AppSpacing.lg),
              ],
              // v1.12.0 改动 1：文档附件独立增删，不随物品保存提交
              ItemDocumentsSection(
                itemId: widget.item.id,
                canEdit: canEdit,
                onCountChanged: (n) {
                  if (mounted && n != _documentCount) {
                    setState(() => _documentCount = n);
                  }
                },
              ),
              const SizedBox(height: AppSpacing.lg),
            ],
            if (!widget.isCopy && !widget.isSplit && canEdit) ...[
              if (_isInRecycleWithOriginal) ...[
                _buildRestoreToOriginalButton(),
                const SizedBox(height: AppSpacing.sm),
              ],
              _buildMoveButton(),
              const SizedBox(height: AppSpacing.sm),
              _buildMoveToOtherHouseButton(),
              const SizedBox(height: AppSpacing.lg),
            ],
            const SizedBox(height: 100),
          ],
        ),
      ),
      bottomNavigationBar: canEdit ? _buildSubmitButton() : null,
      ),
    );
  }


  /// 保修状态卡：仅当物品是保修类型（customAttributes == 'warranty'）且有到期日时显示。

  /// 分组卡统一骨架：标题 + 内容（详情页四张分组卡共用）。

  /// 名片头部：封面（角标圆钮）+ 名称 + 位置/分类摘要行。
  /// 进页第一眼是「这是什么、在哪、什么分类」。

  /// 摘要行（#152-④）：位置 + 分类两枚弱化 chip（随表单实时更新，只读展示）。

  /// G2a-1 标签胶囊：比 _summaryChip 更小一号的弱化胶囊（带 tag 图标）。

  /// 摘要 chip：图标 + 文案的弱化胶囊（不承载点击，编辑走下方分组卡）。

  /// 归属卡：位置选择器 + 分类行式入口（分类/二级分类收弹层）。

  /// 数量与价格卡：数量/单位 + 低库存阈值 + 价格。

  /// 补充卡：标签 + 备注。

  /// 名片头部名称（#152-④）：无框 18px 大字，点击即编辑——替代旧版
  /// 「整圈描边输入框 + 骑线浮动标签」的表单感，让头部真正像一张名片。

  /// 分类行式入口：显示「分类 / 二级分类」，点击弹出选择弹层。
  /// 详情页改分类是低频操作，chips 常驻占半屏不划算（录入页 chips 保留不动）。

  /// 分类/二级分类选择弹层：一级分类与二级分类 chips 收拢到这里，
  /// 选完点「完成」或下滑关闭；表单行入口实时反映选择结果。










  /// v1.11.0 C2：物品详情页「借出/归还」区块。
  ///
  /// - 模块开关 [SettingsProvider.enableLoans] 关闭时整块不渲染；
  /// - 该物品有 active 借出 → 逐条显示借用人/剩余数量/到期，点击进借出详情；
  /// - 无 active 借出且可编辑 → 显示「借出」按钮（预选本物品）。
  Widget _buildLoanSection() {
    final sp = context.watch<SettingsProvider>();
    if (!sp.enableLoans) return const SizedBox.shrink();
    final house = context.watch<HouseProvider>().currentHouse;
    if (house == null) return const SizedBox.shrink();
    final loanProvider = context.watch<LoanProvider>();
    final activeLoans = loanProvider.loans
        .where((l) => l.itemId == widget.item.id && l.isActive)
        .toList();
    final canEdit = context.watch<HouseProvider>().canEdit;
    final theme = Theme.of(context);

    final Widget content;
    if (activeLoans.isNotEmpty) {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final loan in activeLoans) ...[
            _LoanRow(loan: loan),
            if (loan != activeLoans.last)
              const Divider(height: AppSpacing.lg),
          ],
        ],
      );
    } else {
      content = canEdit
          ? Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                onPressed: () async {
                  final created = await showLoanCreateSheet(context,
                      houseId: house.id, preselectedItem: widget.item);
                  if (created != null && mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                          content: Text(
                              '已借出「${created.itemName ?? widget.item.name}」')),
                    );
                  }
                },
                icon: const Icon(Icons.arrow_outward_outlined, size: AppIconSize.sm),
                label: const Text('借出'),
                // v1.16 V1-1c：tonal 保留 secondaryContainer，不被 filled 主题改实心。
                style: FilledButton.styleFrom(
                  backgroundColor: theme.colorScheme.secondaryContainer,
                  foregroundColor: theme.colorScheme.onSecondaryContainer,
                ),
              ),
            )
          : Text(
              '当前无借出',
              style: AppText.bodySmall(context)
                  .copyWith(color: theme.colorScheme.onSurfaceVariant),
            );
    }

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.swap_horiz_outlined,
                    size: AppIconSize.md, color: theme.colorScheme.primary),
                const SizedBox(width: AppSpacing.sm),
                Text('借出 / 归还', style: AppText.titleMedium(context)),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            content,
          ],
        ),
      ),
    );
  }

  @override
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


  /// 物品在回收站且服务端记住了原位置 → 显示「恢复到原位置」按钮。
  bool get _isInRecycleWithOriginal {
    if (widget.isCopy || widget.isSplit) return false;
    if ((widget.item.originalSpaceId ?? '').isEmpty) return false;
    final spaceProvider = Provider.of<SpaceProvider>(context, listen: false);
    final current = spaceProvider.getSpaceById(widget.item.spaceId);
    return current?.type == 'recycle';
  }




}

/// v1.11.0 C2：借出行（物品详情页）——借用人 + 已借/待还 + 到期，点击进借出详情。
class _LoanRow extends StatelessWidget {
  final models.ItemLoan loan;
  const _LoanRow({required this.loan});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => LoanDetailPage(loanId: loan.id)),
      ),
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        child: Row(
          children: [
            CircleAvatar(
              radius: 14,
              backgroundColor: theme.colorScheme.tertiaryContainer,
              child: Icon(
                Icons.person_outline,
                size: AppIconSize.xs,
                color: theme.colorScheme.onTertiaryContainer,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    loan.borrowerNameSnapshot,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.bodyMedium(context).copyWith(
                        fontWeight: FontWeight.w500),
                  ),
                  Text(
                    '已借 ${loan.quantity} · 待还 ${loan.remaining}'
                    '${loan.dueDate != null ? ' · 到期 ${_fmtLoanDate(loan.dueDate!)}' : ''}',
                    style: AppText.bodySmall(context).copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            // v1.11.8 N-P3-7：chevron_right 改 outlined。
            Icon(Icons.chevron_right_outlined,
                color: theme.colorScheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

String _fmtLoanDate(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
