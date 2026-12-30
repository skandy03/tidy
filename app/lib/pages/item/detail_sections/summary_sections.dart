// v1.9.12 P1-b：归属卡/数量价格卡/补充卡等全部静态展示分节（含头部名片与保修卡）。。
// part of item_detail_page.dart（同一 library）；方法体逐行原样搬移，逻辑零变化。
part of '../item_detail_page.dart';

mixin DetailSummarySections on State<ItemDetailPage> {
  // ==== 宿主 State 私有字段（同库字段满足以下抽象声明）====
  Map<String, String> get _customAttributes;
  TextEditingController get _noteController;
  String? get _selectedCategory;
  String? get _selectedCategoryId;
  String? get _selectedSpaceId;
  String? get _selectedSubcategoryId;
  List<String> get _selectedTags;
  int? get _documentCount;
  TextEditingController get _quantityController;
  // ==== 跨分节 / 宿主方法（with 装配时由实现满足）====
  Widget _buildCategoryRow();
  Widget _buildCoverThumb();
  Widget _buildLocationSelector();
  Widget _buildLowStockReminderSection();
  Widget _buildNameField();
  Widget _buildNoteField();
  Widget _buildPriceSection();
  Widget _buildQuantitySection();
  Widget _buildTrackingModeSection();
  Widget _buildTagSection();
  Widget? _usageIncrementTrailing();
  void _showQrLabel(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => QrLabelPage.item(context, widget.item),
      ),
    );
  }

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
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Row(
          children: [
            Icon(Icons.verified_user_outlined, size: AppIconSize.md, color: color),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('保修状态', style: AppText.titleMedium(context)),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    '${expire.year}/${expire.month}/${expire.day} 到期',
                    style: AppText.bodySmall(context).copyWith(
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

  Widget _sectionCard(String title, List<Widget> children, {Widget? trailing}) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (trailing == null)
              Text(title, style: AppText.titleMedium(context))
            else
              Row(
                children: [
                  Text(title, style: AppText.titleMedium(context)),
                  const Spacer(),
                  trailing,
                ],
              ),
            const SizedBox(height: AppSpacing.lg),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _buildHeaderCard() {
    return Card(
      margin: EdgeInsets.zero,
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
            // v1.15.3 D3：完整位置路径常显——长路径最多两行折行，
            // 超出两行再省略，Tooltip 兜底全文；1.3×/1.6× 不溢出。
            Tooltip(
              message: spacePath,
              child: _summaryChip(
                Icons.place_outlined,
                spacePath,
                maxLines: 2,
              ),
            ),
            const SizedBox(height: 6),
            _summaryChip(Icons.label_outline, chipCategoryText ?? '未选分类'),
            // v1.13.2 批次 2：有附件才显示，复用附件区加载回调，零额外请求
            if (_documentCount != null && _documentCount! > 0) ...[
              const SizedBox(height: 6),
              _summaryChip(Icons.attach_file_outlined, '附件 $_documentCount'),
            ],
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
                        size: AppIconSize.badge,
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
          Icon(Icons.sell_outlined, size: AppIconSize.badge, color: cs.onSurfaceVariant),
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

  Widget _summaryChip(IconData icon, String label, {int maxLines = 1}) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: AppSpacing.xs),
      // v1.15.3 D3：长路径折行时胶囊随内容增高，避免右缘溢出
      constraints: const BoxConstraints(maxWidth: double.infinity),
      decoration: BoxDecoration(
        // v1.7.24 G3（D-2 A）：胶囊调轻——surfaceContainerHighest 显重，
        // 与首页筛选 chip 口径统一为 surfaceContainerLow。
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: AppIconSize.badge, color: cs.onSurfaceVariant),
          const SizedBox(width: AppSpacing.xs),
          Flexible(
            child: Text(
              label,
              maxLines: maxLines,
              overflow: TextOverflow.ellipsis,
              style: AppText.bodySmall(context).copyWith(color: cs.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOwnershipCard() {
    return _sectionCard('归属', [
      _buildLocationSelector(),
      const SizedBox(height: AppSpacing.lg),
      _buildCategoryRow(),
    ]);
  }

  Widget _buildQuantityPriceCard() {
    return _sectionCard('数量与价格', [
      // v1.15.0 V1：数量三元关系（总计 / 可用 / 借出）——纯呈现层，不改 schema
      if (!widget.isCopy && !widget.isSplit) ...[
        _buildQuantityTripleRow(),
        const SizedBox(height: AppSpacing.md),
      ],
      _buildQuantitySection(),
      const SizedBox(height: AppSpacing.lg),
      _buildTrackingModeSection(),
      const SizedBox(height: AppSpacing.lg),
      _buildLowStockReminderSection(),
      const SizedBox(height: AppSpacing.lg),
      _buildPriceSection(),
    ], trailing: _usageIncrementTrailing());
  }

  /// v1.15.0 V1：数量三元行「总计 N · 可用 M · 借出 K」。
  ///
  /// - 总计取当前输入框（未保存的改动实时反映），回落原物品数量；
  /// - 借出 K 件可点（K > 0 时）→ 直达借出归还列表；
  /// - 借出模块关闭时只显示「总计 / 可用」两段（借出区整块隐藏，口径一致）。
  Widget _buildQuantityTripleRow() {
    final cs = Theme.of(context).colorScheme;
    final sp = context.watch<SettingsProvider>();
    final loanProvider = Provider.of<LoanProvider?>(context);
    final typedTotal = int.tryParse(_quantityController.text);
    final total = (typedTotal != null && typedTotal > 0) ? typedTotal : widget.item.quantity;
    final triple = itemQuantityTriple(
      total: total,
      loans: sp.enableLoans ? (loanProvider?.loans ?? const <models.ItemLoan>[]) : const <models.ItemLoan>[],
      itemId: widget.item.id,
    );
    final baseStyle = AppText.bodySmall(context).copyWith(color: cs.onSurfaceVariant);
    return Semantics(
      label: '数量合计：总计 ${triple.total}，可用 ${triple.available}，借出 ${triple.borrowed}',
      child: Row(
        children: [
          Icon(Icons.inventory_2_outlined, size: AppIconSize.badge, color: cs.onSurfaceVariant),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Text(
              '总计 ${triple.total} · 可用 ${triple.available}'
              '${sp.enableLoans ? ' · ' : ''}',
              style: baseStyle,
            ),
          ),
          if (sp.enableLoans)
            triple.hasBorrowed
                ? InkWell(
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const LoanListPage()),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '借出 ${triple.borrowed} 件',
                            style: AppText.bodySmall(context).copyWith(
                              color: cs.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Icon(Icons.chevron_right_outlined, size: AppIconSize.badge, color: cs.primary),
                        ],
                      ),
                    ),
                  )
                : Text('借出 0 件', style: baseStyle),
        ],
      ),
    );
  }

  Widget _buildNoteTagCard() {
    return _sectionCard('补充', [
      _buildTagSection(),
      const SizedBox(height: AppSpacing.lg),
      _buildNoteField(),
    ]);
  }
}
