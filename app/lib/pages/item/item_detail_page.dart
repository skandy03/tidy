import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:collection/collection.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'dart:io';
import '../../api/api_client.dart';
import '../../api/images_api.dart';
import '../../services/image_rotate.dart';
import '../../models/models.dart' as models;
import '../../providers/item_provider.dart';
import '../../providers/space_provider.dart';
import '../../providers/attribute_provider.dart';
import '../../providers/category_provider.dart';
import '../../providers/house_provider.dart';
import '../../providers/tag_provider.dart';
import '../qr/qr_label_page.dart';
import '../../widgets/remote_image.dart';
import '../../widgets/photo_preview.dart';
import '../../widgets/space_target_selector.dart';
import '../../widgets/item_edit_shared.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../../widgets/error_state_view.dart';
import '../../theme/app_text.dart';
import '../../theme/app_spacing.dart';
part 'detail_sections/cover.dart';
part 'detail_sections/quantity_log.dart';
part 'detail_sections/move_actions.dart';

class ItemDetailPage extends StatefulWidget {
  final models.Item item;
  final bool isCopy;
  final bool isSplit;

  const ItemDetailPage({
    super.key,
    required this.item,
    this.isCopy = false,
    this.isSplit = false,
  });

  @override
  State<ItemDetailPage> createState() => _ItemDetailPageState();
}

class _ItemDetailPageState extends State<ItemDetailPage> with ItemEditShared, ItemDetailCover, ItemDetailQuantityLog, ItemDetailMoveActions {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _quantityController = TextEditingController();
  final _unitController = TextEditingController();
  final _priceController = TextEditingController();
  final _totalPriceController = TextEditingController();
  final _noteController = TextEditingController();

  String? _selectedCategory;
  String? _selectedCategoryId;
  String? _selectedSubcategoryId;
  String? _selectedSpaceId;

  // 扩展属性 Future 必须缓存：写在 build 里每次重建都重发请求，错误态也显示不出来
  // 数量流水（同样缓存，避免 rebuild 重发）
  Future<List<models.QuantityLog>>? _quantityLogsFuture;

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
    // 物品已不属于当前家庭，退出详情页回列表
    Navigator.of(context).pop();
  };

  // 薄包装器：宿主 build 内调用点保持不变
  Widget _buildTagSection() => buildTagSection();
  Widget _buildNoteField() => buildNoteField();
  Widget _buildPriceSection() => buildPriceSection();
  Widget _buildExtendedInfoSection() => buildExtendedInfoSection();
  String? _imagePath;
  // 刚拍照/选图后尚未上传完成时的本地预览文件
  File? _localPickedFile;
  final _lowStockThresholdController = TextEditingController();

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
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (!widget.isCopy && !widget.isSplit) ...[
            IconButton(
              icon: const Icon(Icons.qr_code_2_outlined),
              tooltip: '二维码标签',
              onPressed: () => _showQrLabel(context),
            ),
            if (canEdit)
              IconButton(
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
                        size: 18, color: Theme.of(context).colorScheme.onSurfaceVariant),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        '查看角色仅可浏览，编辑需要「成员」或「屋主」权限',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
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
            if (!widget.isCopy && !widget.isSplit) ...[
              ...[
                if (_buildWarrantyCard() != null) ...[
                  _buildWarrantyCard()!,
                  const SizedBox(height: AppSpacing.lg),
                ],
                _buildQuantityLogSection(),
                const SizedBox(height: AppSpacing.lg),
              ],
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
    );
  }

  void _showQrLabel(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => QrLabelPage.item(context, widget.item),
      ),
    );
  }

  /// 保修状态卡：仅当物品是保修类型（customAttributes == 'warranty'）且有到期日时显示。
  Widget? _buildWarrantyCard() {
    final item = widget.item;
    if (item.customAttributes != 'warranty' || item.expireDate == null) {
      return null;
    }
    final today = DateTime.now();
    final expire = item.expireDate!;
    final days = DateTime(expire.year, expire.month, expire.day)
        .difference(DateTime(today.year, today.month, today.day))
        .inDays;
    final bool expired = days < 0;
    // U9：与列表文案 ExpiryInfo 逐字一致（「已过保 N 天 / 今日过保 / N 天后过保」，无空格漂移）。
    final label = expired
        ? '已过保${-days}天'
        : (days == 0 ? '今日过保' : '$days天后过保');
    // P2-10：未过保是常态而非强调，用 onSurfaceVariant；只有已过保才用 error。
    // （primary 绿留给真正需要突出的语义，避免「未过保」整行变成强调色。）
    final color = expired
        ? Theme.of(context).colorScheme.error
        : Theme.of(context).colorScheme.onSurfaceVariant;

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
      ),
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Row(
          children: [
            Icon(Icons.verified_user_outlined, color: color),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('保修状态', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    '${expire.year}/${expire.month}/${expire.day} 到期',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
            Text(
              label,
              style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w600, color: color),
            ),
          ],
        ),
      ),
    );
  }

  /// 分组卡统一骨架：标题 + 内容（详情页四张分组卡共用）。
  Widget _sectionCard(String title, List<Widget> children) {
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: AppSpacing.lg),
            ...children,
          ],
        ),
      ),
    );
  }

  /// 名片头部：封面（角标圆钮）+ 名称 + 位置/分类摘要行。
  /// 进页第一眼是「这是什么、在哪、什么分类」。
  Widget _buildHeaderCard() {
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildCoverThumb(),
            const SizedBox(width: AppSpacing.lg),
            Expanded(
              // #148 P1：左对齐（漏写默认 center，chips 比标题窄被居中显右缩进），
              // 标题-chips 间距 12→8 贴近标题。
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildNameField(),
                  const SizedBox(height: AppSpacing.sm),
                  _buildSummaryLine(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 摘要行（#152-④）：位置 + 分类两枚弱化 chip（随表单实时更新，只读展示）。
  Widget _buildSummaryLine() {
    return Consumer2<SpaceProvider, CategoryProvider>(
      builder: (context, spaceProvider, categoryProvider, _) {
        final selectedSpace = _selectedSpaceId != null
            ? spaceProvider.getSpaceById(_selectedSpaceId)
            : null;
        final spacePath = selectedSpace != null
            ? spaceProvider.getSpacePath(selectedSpace, includeSelf: true)
            : '未选位置';
        final categoryName = categoryProvider.categories
                .firstWhereOrNull((c) => c.id == _selectedCategoryId)
                ?.name ??
            _selectedCategory;
        // #148 P5：摘要分类 chip 展示二级分类（对齐归属卡分类行模式）——
        // 有则「一级 / 二级」，无则只显示一级。
        final subName = _selectedSubcategoryId != null
            ? categoryProvider.subcategories
                .firstWhereOrNull((s) => s.id == _selectedSubcategoryId)
                ?.name
            : null;
        final chipCategoryText = categoryName != null && subName != null
            ? '$categoryName / $subName'
            : categoryName;
        // 真机反馈：位置/分类两枚 chip 各占一行（原 Wrap 挤在一行，
        // 长位置路径与分类并排显得局促），左缘与标题自然对齐。
        // G2a 摘要上移：标签 / 备注 / 扩展属性三条「有内容才显示」，
        // 全部来自宿主 state 缓存（initState 已加载），零额外请求。
        final summaryNote = _noteController.text.trim();
        final attributeProvider =
            context.read<AttributeProvider>();
        final summaryAttrs = <(String, String)>[];
        for (final entry in _customAttributes.entries) {
          // 过滤规则：内部键（下划线开头，如 _low_stock_threshold）与空值不上移
          if (entry.key.startsWith('_')) continue;
          final value = entry.value.trim();
          if (value.isEmpty) continue;
          final name = attributeProvider.attributes
                  .firstWhereOrNull((a) => a.id == entry.key)
                  ?.name ??
              entry.key;
          summaryAttrs.add((name, value));
        }
        summaryAttrs.sort((a, b) => a.$1.compareTo(b.$1));
        const maxAttrLines = 4;
        final attrOverflow =
            summaryAttrs.length > maxAttrLines
                ? summaryAttrs.length - maxAttrLines
                : 0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _summaryChip(Icons.place_outlined, spacePath),
            const SizedBox(height: 6),
            _summaryChip(Icons.label_outline, chipCategoryText ?? '未选分类'),
            // G2a-1 标签 pills：非空才渲染
            if (_selectedTags.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children:
                    _selectedTags.map((t) => _summaryTagPill(t)).toList(),
              ),
            ],
            // G2a-2 备注：非空才渲染，2 行截断
            if (summaryNote.isNotEmpty) ...[
              const SizedBox(height: 6),
              // v1.7.24 G4：备注行图标锚点 x=10（与胶囊图标列对齐），
              // 文字起点 x=28（10 + icon14 + gap4）。
              // v1.8.1 F6：补「备注」弱化标签，与品牌/颜色属性行同一套
              // 「label 弱化加粗 + 值常规」结构（原备注无标签，与下方属性行观感割裂）。
              Padding(
                padding: const EdgeInsets.only(left: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.note_outlined,
                        size: 14,
                        color: Theme.of(context).colorScheme.onSurfaceVariant),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(
                      child: RichText(
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        text: TextSpan(
                          style: AppText.bodySmall(context).copyWith(
                              color: Theme.of(context).colorScheme.onSurfaceVariant),
                          children: [
                            TextSpan(
                                text: '备注: ',
                                style: AppText.bodySmall(context).copyWith(fontWeight: FontWeight.w600)),
                            TextSpan(text: summaryNote),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            // G2a-3 扩展属性：只上有值项，上限 4 行，超出「…等 N 项」
            if (summaryAttrs.isNotEmpty) ...[
              const SizedBox(height: 6),
              // v1.7.24 G4：无图标的属性行（品牌/颜色等）文字缩进到 x=28，
              // 与胶囊/备注行的文字列对齐（原 x=0 明显靠左）。
              // v1.8.1 F6：label 去等宽字体（monospace 与中文行混排宽度突兀），
              // 统一为「label w600 + 值常规」——与备注行同一结构，值紧随左对齐。
              for (final (name, value) in summaryAttrs.take(maxAttrLines))
                Padding(
                  padding: const EdgeInsets.only(left: 28, top: 2),
                  child: RichText(
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    text: TextSpan(
                      style: AppText.bodySmall(context).copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant),
                      children: [
                        TextSpan(
                          text: '$name: ',
                          style: AppText.bodySmall(context).copyWith(fontWeight: FontWeight.w600),
                        ),
                        TextSpan(text: value),
                      ],
                    ),
                  ),
                ),
              if (attrOverflow > 0)
                Padding(
                  padding: const EdgeInsets.only(left: 28, top: 2),
                  child: Text(
                    '…等 $attrOverflow 项',
                    style: AppText.bodySmall(context).copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                ),
            ],
          ],
        );
      },
    );
  }

  /// G2a-1 标签胶囊：比 _summaryChip 更小一号的弱化胶囊（带 tag 图标）。
  Widget _summaryTagPill(String label) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      // v1.7.24 G4：左内边距 8 → 10，与 _summaryChip 图标列锚点对齐。
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // v1.7.24 G4：图标尺寸与摘要 chip 统一 14（原 12 显小且不齐）。
          Icon(Icons.sell_outlined, size: 14, color: cs.onSurfaceVariant),
          const SizedBox(width: AppSpacing.xs),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.bodySmall(context).copyWith(color: cs.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }

  /// 摘要 chip：图标 + 文案的弱化胶囊（不承载点击，编辑走下方分组卡）。
  Widget _summaryChip(IconData icon, String label) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: AppSpacing.xs),
      decoration: BoxDecoration(
        // v1.7.24 G3（D-2 A）：胶囊调轻——surfaceContainerHighest 显重，
        // 与首页筛选 chip 口径统一为 surfaceContainerLow。
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: cs.onSurfaceVariant),
          const SizedBox(width: AppSpacing.xs),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.bodySmall(context).copyWith(color: cs.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }

  /// 归属卡：位置选择器 + 分类行式入口（分类/二级分类收弹层）。
  Widget _buildOwnershipCard() {
    return _sectionCard('归属', [
      _buildLocationSelector(),
      const SizedBox(height: AppSpacing.lg),
      _buildCategoryRow(),
    ]);
  }

  /// 数量与价格卡：数量/单位 + 低库存阈值 + 价格。
  Widget _buildQuantityPriceCard() {
    return _sectionCard('数量与价格', [
      _buildQuantitySection(),
      const SizedBox(height: AppSpacing.lg),
      _buildLowStockReminderSection(),
      const SizedBox(height: AppSpacing.lg),
      _buildPriceSection(),
    ]);
  }

  /// 补充卡：标签 + 备注。
  Widget _buildNoteTagCard() {
    return _sectionCard('补充', [
      _buildTagSection(),
      const SizedBox(height: AppSpacing.lg),
      _buildNoteField(),
    ]);
  }

  /// 名片头部名称（#152-④）：无框 18px 大字，点击即编辑——替代旧版
  /// 「整圈描边输入框 + 骑线浮动标签」的表单感，让头部真正像一张名片。
  Widget _buildNameField() {
    return TextFormField(
      controller: _nameController,
      // 真机反馈：长标题单行截断看不到全名，放开到 3 行自动换行展示完整。
      // F10：只设 maxLines 会固定 3 行高（单行名下方 ~44px 空白）——
      // minLines:1 让单行紧凑、长名照旧最多 3 行。
      minLines: 1,
      maxLines: 3,
      decoration: const InputDecoration(
        hintText: '物品名称',
        filled: false,
        border: InputBorder.none,
        isCollapsed: true,
        contentPadding: EdgeInsets.zero,
      ),
      style: AppText.titleMedium(context).copyWith(
            fontSize: 18, // 详情页标题中间档，字阶无 18sp 档，保留覆盖
            fontWeight: FontWeight.w600,
          ),
      validator: (value) {
        if (value == null || value.isEmpty) {
          return '请输入物品名称';
        }
        return null;
      },
    );
  }

  /// 分类行式入口：显示「分类 / 二级分类」，点击弹出选择弹层。
  /// 详情页改分类是低频操作，chips 常驻占半屏不划算（录入页 chips 保留不动）。
  Widget _buildCategoryRow() {
    return Consumer2<CategoryProvider, HouseProvider>(
      builder: (context, categoryProvider, houseProvider, _) {
        final currentHouse = houseProvider.currentHouse;
        if (currentHouse == null) return const SizedBox();

        // Ensure _selectedCategory exists in current categories and sync _selectedCategoryId
        final categoryNames = categoryProvider.categories.map((c) => c.name).toList();
        if (_selectedCategory != null && !categoryNames.contains(_selectedCategory)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              setState(() {
                _selectedCategory = categoryNames.isNotEmpty ? categoryNames.first : null;
                _selectedCategoryId = categoryNames.isNotEmpty
                    ? categoryProvider.categories.first.id
                    : null;
              });
              if (_selectedCategoryId != null) {
                categoryProvider.loadSubcategories(_selectedCategoryId!);
              }
            }
          });
        } else if (_selectedCategory != null && (_selectedCategoryId == null || _selectedCategoryId!.isEmpty)) {
          // models.Category name exists but ID is not set, look it up
          final matchedCategory = categoryProvider.categories.firstWhereOrNull((c) => c.name == _selectedCategory);
          if (matchedCategory != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                setState(() {
                  _selectedCategoryId = matchedCategory.id;
                });
                categoryProvider.loadSubcategories(matchedCategory.id);
              }
            });
          }
        }

        final catName = categoryProvider.categories
                .firstWhereOrNull((c) => c.id == _selectedCategoryId)
                ?.name ??
            _selectedCategory;
        final subName = _selectedSubcategoryId != null
            ? categoryProvider.subcategories
                .firstWhereOrNull((s) => s.id == _selectedSubcategoryId)
                ?.name
            : null;
        final display = catName != null
            ? (subName != null ? '$catName / $subName' : catName)
            : '请选择分类';

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('分类 *', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: AppSpacing.sm),
            InkWell(
              onTap: () => _showCategorySheet(categoryProvider),
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 14),
                decoration: BoxDecoration(
                  border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.label_outline, size: 20),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        display,
                        style: AppText.bodyMedium(context).copyWith(color: catName != null ? null : Theme.of(context).colorScheme.outline),
                      ),
                    ),
                    const Icon(Icons.arrow_drop_down_outlined),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// 分类/二级分类选择弹层：一级分类与二级分类 chips 收拢到这里，
  /// 选完点「完成」或下滑关闭；表单行入口实时反映选择结果。
  void _showCategorySheet(CategoryProvider categoryProvider) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, sheetSetState) {
            return Consumer2<CategoryProvider, HouseProvider>(
              builder: (context, sheetCategoryProvider, sheetHouseProvider, _) {
                final subs = (_selectedCategoryId?.isNotEmpty ?? false)
                    ? sheetCategoryProvider.getSubcategoriesForCategory(_selectedCategoryId!)
                    : const [];
                return SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Center(
                          child: Container(
                            width: 36,
                            height: 4,
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.outlineVariant,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        Text('选择分类', style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: AppSpacing.lg),
                        Flexible(
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('一级分类', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                                const SizedBox(height: AppSpacing.sm),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: sheetCategoryProvider.categories.map((category) {
                                    final isSelected = _selectedCategory == category.name;
                                    return FilterChip(
                                      label: Text(category.name),
                                      selected: isSelected,
                                      showCheckmark: false,
                                      onSelected: (selected) {
                                        if (!selected) return;
                                        setState(() {
                                          if (category.name != _selectedCategory) {
                                            _selectedSubcategoryId = null;
                                          }
                                          _selectedCategory = category.name;
                                          _selectedCategoryId = category.id;
                                        });
                                        sheetSetState(() {});
                                        // 异步加载完成后由 Consumer 自动刷新弹层里的二级分类
                                        sheetCategoryProvider.loadSubcategories(category.id);
                                      },
                                    );
                                  }).toList(),
                                ),
                                if (subs.isNotEmpty) ...[
                                  const SizedBox(height: AppSpacing.lg),
                                  Row(
                                    children: [
                                      Text('二级分类（选填）', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                                      const Spacer(),
                                      TextButton.icon(
                                        onPressed: () async {
                                          final newName = await _showAddSubcategoryDialog(sheetContext, sheetCategoryProvider, sheetHouseProvider.currentHouse);
                                          if (newName != null && newName.isNotEmpty) {
                                            final subsAfter = sheetCategoryProvider.getSubcategoriesForCategory(_selectedCategoryId!);
                                            final newSub = subsAfter.firstWhereOrNull((s) => s.name == newName);
                                            setState(() {
                                              _selectedSubcategoryId = newSub?.id;
                                            });
                                            sheetSetState(() {});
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
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: subs.map((subcategory) {
                                      final isSelected = _selectedSubcategoryId == subcategory.id;
                                      return FilterChip(
                                        label: Text(subcategory.name),
                                        selected: isSelected,
                                        showCheckmark: false,
                                        onSelected: (selected) {
                                          setState(() {
                                            _selectedSubcategoryId = selected ? subcategory.id : null;
                                          });
                                          sheetSetState(() {});
                                        },
                                      );
                                    }).toList(),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            onPressed: () => Navigator.pop(sheetContext),
                            child: const Text('完成'),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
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

        final selectedSpace = _selectedSpaceId != null
            ? spaceProvider.getSpaceById(_selectedSpaceId)
            : null;
        final spacePath = selectedSpace != null
            ? spaceProvider.getSpacePath(selectedSpace, includeSelf: true)
            : '请选择位置';

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('位置 *', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: AppSpacing.sm),
            InkWell(
              onTap: () => showSpacePickerBottomSheet(spaceProvider, currentHouse.id),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 14),
                decoration: BoxDecoration(
                  border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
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

  Future<bool> _showMoveConfirmDialog(String targetSpaceName) async {
    return await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('移动物品'),
        content: Text('确定将物品移动到 "$targetSpaceName" 吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确定'),
          ),
        ],
      ),
    ) ?? false;
  }

  Widget _buildQuantitySection() {
    final maxQuantity = widget.isSplit ? widget.item.quantity - 1 : null;
    return Row(
      children: [
        Expanded(
          flex: 3,
          child: TextFormField(
            controller: _quantityController,
            decoration: InputDecoration(
              hintText: widget.isSplit ? '拆分数量（最大${maxQuantity}）' : '数量',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              prefixIcon: const Icon(Icons.numbers_outlined),
            ),
            keyboardType: TextInputType.number,
            validator: (value) {
              if (value == null || value.isEmpty) {
                return '请输入数量';
              }
              final qty = int.tryParse(value);
              if (qty == null || qty <= 0) {
                return '请输入有效的数量';
              }
              if (widget.isSplit) {
                if (qty >= widget.item.quantity) {
                  return '拆分数量必须小于原数量（${widget.item.quantity}）';
                }
                if (qty > maxQuantity!) {
                  return '拆分数量不能超过$maxQuantity';
                }
              }
              return null;
            },
            onChanged: (value) {
              // #148 P3：数量改动实时重算总价（此前只 setState 不重算，
              // 总价要等保存后才正确）；单价/总价互算沿用 mixin 同款防重入 guard。
              if (_isCalculating) return;
              _isCalculating = true;
              setState(() {
                final price = double.tryParse(_priceController.text);
                final quantity = int.tryParse(value) ?? 0;
                if (price != null && quantity > 0) {
                  _totalPriceController.text =
                      (price * quantity).toStringAsFixed(2);
                } else {
                  _totalPriceController.clear();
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
      final durationValue = durationParts.length > 0 ? durationParts[0] : '';
      final selectedUnit = durationParts.length > 1 ? durationParts[1] : '天';
      
      final duration = int.tryParse(durationValue);
      if (duration == null || duration <= 0) return;
      
      try {
        final sourceDate = DateTime.parse(sourceDateStr);
        DateTime targetDate;
        
        switch (selectedUnit) {
          case '天':
            targetDate = sourceDate.add(Duration(days: duration));
            break;
          case '月':
            targetDate = sourceDate.add(Duration(days: duration * 30));
            break;
          case '年':
            targetDate = sourceDate.add(Duration(days: duration * 365));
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
              _customAttributes[attribute.id] = '$value|$selectedUnit';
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
                _customAttributes[attribute.id] = '$durationValue|$value';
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
    final durationValue = durationParts.length > 0 ? durationParts[0] : '';
    final durationUnit = durationParts.length > 1 ? durationParts[1] : '天';
    
    final duration = int.tryParse(durationValue);
    if (duration == null || duration <= 0) return;
    
    try {
      final sourceDate = DateTime.parse(sourceDateStr);
      DateTime targetDate;
      
      switch (durationUnit) {
        case '天':
          targetDate = sourceDate.add(Duration(days: duration));
          break;
        case '月':
          targetDate = sourceDate.add(Duration(days: duration * 30));
          break;
        case '年':
          targetDate = sourceDate.add(Duration(days: duration * 365));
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

  /// 物品在回收站且服务端记住了原位置 → 显示「恢复到原位置」按钮。
  bool get _isInRecycleWithOriginal {
    if (widget.isCopy || widget.isSplit) return false;
    if ((widget.item.originalSpaceId ?? '').isEmpty) return false;
    final spaceProvider = Provider.of<SpaceProvider>(context, listen: false);
    final current = spaceProvider.getSpaceById(widget.item.spaceId);
    return current?.type == 'recycle';
  }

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
    final newQuantity = int.tryParse(_quantityController.text) ?? 1;

    // 最低库存阈值
    final thresholdText = _lowStockThresholdController.text.trim();
    if (thresholdText.isNotEmpty) {
      final threshold = int.tryParse(thresholdText);
      if (threshold != null && threshold >= 0) {
        _customAttributes['_low_stock_threshold'] = threshold.toString();
      }
    } else {
      _customAttributes.remove('_low_stock_threshold');
    }
    _customAttributes.remove('_low_stock_reminder');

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
      );
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('物品已复制')),
        );
        Navigator.pop(context);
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
          creatorId: widget.item.creatorId,
          modifierId: 'user',
          createdAt: widget.item.createdAt,
          updatedAt: DateTime.now(),
        );
        await itemProvider.updateItem(updatedItem, expireDate: widget.item.expireDate);
      }
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('物品已拆分，剩余 $remainingQuantity 个')),
        );
        Navigator.pop(context);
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
      creatorId: widget.item.creatorId,
      modifierId: 'user',
      createdAt: widget.item.createdAt,
      updatedAt: DateTime.now(),
    );

    await itemProvider.updateItem(updatedItem, customAttributes: _customAttributes, expireDate: finalExpireDate, subcategoryId: _selectedSubcategoryId, expireDateSource: expireDateSource);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('修改已保存')),
      );
      Navigator.pop(context);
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
    if (confirmed != true || !mounted) return;

    final itemProvider = Provider.of<ItemProvider>(context, listen: false);
    if (isInSpecialSpace) {
      await itemProvider.permanentDeleteItem(widget.item);
    } else {
      await itemProvider.deleteItem(widget.item);
    }
    if (mounted) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isInSpecialSpace ? '物品已彻底删除' : '物品已移至回收站'),
        ),
      );
    }
  }

  Future<void> _launchUrl(String url) async {
    var uri = Uri.tryParse(url);
    if (uri == null || (!uri.hasScheme)) {
      uri = Uri.tryParse('https://$url');
    }
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('无法打开链接: $url')),
        );
      }
    }
  }
}
