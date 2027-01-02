import 'package:flutter/material.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:provider/provider.dart';

import '../domain/expiry_semantics.dart';
import '../models/models.dart';
import '../providers/attribute_provider.dart';
import '../providers/item_provider.dart';
import '../providers/loan_provider.dart';
import '../providers/settings_provider.dart';
import '../theme/app_text.dart';
import '../theme/status_vocabulary.dart';
import '../theme/app_spacing.dart';
import '../theme/card_density.dart';
import '../theme/app_shape.dart';
import '../pages/item/item_detail_page.dart';
import 'category_icon.dart';
import 'highlight_text.dart';
import 'item_thumbnail.dart';
import 'photo_preview.dart';
import 'remote_image.dart';
import '../../theme/data_palette.dart';
import '../theme/app_icon_size.dart';
import '../utils/money_format.dart';

/// G2 物品卡统一：home_tab / space_tab 双份实现去重（~1000 行 → 本文件单份）。
///
/// 纯搬移契约：
/// - 视觉与交互树以 home_tab 版本为准，两页差异通过参数注入：
///   列表副标题（home=位置路径 / space=分类）、网格元信息行、滑动 ActionPane
///   （space 有回收站/垃圾桶专用动作）、返回详情后的刷新回调。
/// - 原两份实现仅有的漂移（价格卡副标题色 outline vs onSurfaceVariant、
///   网格选择角标未选色）统一取 home 版（onSurfaceVariant）。
/// - 不改任何交互逻辑：选择模式、长按入多选、点击进详情、滑动动作均原样。

/// 价格模式卡的「购买日期/使用次数」扩展数据（原双份实现逐行一致）。
/// v1.13.8 第 7 项：同步读属性定义与 _itemAttributes 缓存，
/// 不在 build 阶段发 getItemAttributes 请求（每次 build 一次网络往返）。
Map<String, dynamic> getPriceItemCardData(Item item,
    AttributeProvider attributeProvider, ItemProvider itemProvider) {

  final purchaseDateAttr = attributeProvider.attributes.firstWhere(
    (a) => a.name == '购买日期',
    orElse: () => Attribute(
      id: '',
      houseId: '',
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
  final usageCountAttr = attributeProvider.attributes.firstWhere(
    (a) => a.name == '使用次数',
    orElse: () => Attribute(
      id: '',
      houseId: '',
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

  final attrs = itemProvider.attributesOf(item.id);
  final result = <String, dynamic>{};

  if (purchaseDateAttr.id.isNotEmpty && attrs.containsKey(purchaseDateAttr.id)) {
    final dateStr = attrs[purchaseDateAttr.id];
    if (dateStr != null && dateStr.isNotEmpty) {
      try {
        final purchaseDate = DateTime.parse(dateStr);
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final purchaseDay = DateTime(purchaseDate.year, purchaseDate.month, purchaseDate.day);
        final daysOwned = today.difference(purchaseDay).inDays;
        if (daysOwned >= 0) {
          result['hasPurchaseDate'] = true;
          result['daysOwned'] = daysOwned;
        }
      } catch (_) {}
    }
  }

  if (usageCountAttr.id.isNotEmpty && attrs.containsKey(usageCountAttr.id)) {
    final countStr = attrs[usageCountAttr.id];
    if (countStr != null && countStr.isNotEmpty) {
      final count = int.tryParse(countStr);
      if (count != null && count >= 0) {
        result['hasUsageCount'] = true;
        result['usageCount'] = count;
      }
    }
  }

  return result;
}

/// 卡片尾部的过期状态文案（原双份实现逐行一致）。
/// v1.7.24 G5（D-3 A）：未设过期日期（unknown 档，视觉文案为「—」）时
/// 返回 null，调用处不渲染，避免卡片尾部出现看不懂的孤立横线。
Widget? itemPropertyValue(BuildContext context, Item item) {
  final threshold = context.read<SettingsProvider>().expiringThresholdDays;
  final info = ExpiryInfo.ofItem(item, threshold: threshold);
  if (info.level == ExpiryLevel.unknown) return null;
  return AppText.expiry(
    context,
    info.label,
    level: info.level,
    semanticsLabel: info.semanticsLabel,
  );
}

/// 借出中角标（v1.11.0 C2）：该物品在当前家庭有 active 借出时返回胶囊，
/// 否则返回 null（调用处按 null 不渲染，不留空位）。
///
/// 数据来自 [LoanProvider]（切家由 HouseProvider 触发重载）；用可空 Provider
/// 查找，测试或脱离 MultiProvider 的场景返回 null 而不是抛 ProviderNotFound。
Widget? loanStatusChip(BuildContext context, Item item) {
  final sp = context.watch<SettingsProvider>();
  if (!sp.enableLoans) return null;
  final loanProvider = Provider.of<LoanProvider?>(context);
  if (loanProvider == null) return null;
  final onLoan =
      loanProvider.loans.any((l) => l.itemId == item.id && l.isActive);
  if (!onLoan) return null;
  // v1.15.0 V7：文案 / 图标 / 颜色三要素统一取自状态词表（禁止再写死字面量）。
  const spec = StatusVocabulary.loaned;
  final fg = StatusVocabulary.foreground(context, spec.tone);
  return Semantics(
    label: spec.semantics,
    child: Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
      decoration: BoxDecoration(
        color: StatusVocabulary.background(context, spec.tone),
        // AppRadius.pill：状态徽章语义（文档注明 pill 用于 Chip/状态徽章）。
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(spec.icon,
              // v1.11.8 N-P3-3：11 off-grid → AppIconSize.micro(12)（4pt 栅格，与徽章内小图标档一致）。
              size: AppIconSize.micro, color: fg),
          const SizedBox(width: AppSpacing.xs),
          Text(
            spec.label,
            style: AppText.labelSmall(context).copyWith(color: fg),
          ),
        ],
      ),
    ),
  );
}

/// v1.15.0 V3：每行至多一个状态标记——优先级「借出中 > 过期文案」。
///
/// 列表卡把该标记放副标题行，trailing 让给右侧数量（×N）；
/// 网格卡借出中是左上角叠加徽章，此时不再同时渲染过期文案行。
Widget? itemRowStatusMark(BuildContext context, Item item) {
  final loanChip = loanStatusChip(context, item);
  if (loanChip != null) return loanChip;
  return itemPropertyValue(context, item);
}

/// 搜索态「所在空间路径」微标（v1.13.1 批次 2）：L2 底 + 文件夹小图标
/// + AppText.labelSmall，点击直达空间；仅搜索态渲染，常态不占空间。
Widget searchLocationBadge(
  BuildContext context,
  String path,
  VoidCallback onTap,
) {
  final cs = Theme.of(context).colorScheme;
  return Semantics(
    button: true,
    label: '所在位置：$path，点击直达空间',
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.xs),
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xs, vertical: AppSpacing.xs),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(AppRadius.xs),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.folder_outlined, size: AppIconSize.micro, color: cs.onSurfaceVariant),
            const SizedBox(width: AppSpacing.xs),
            Flexible(
              // v1.15.0 V4：空间路径命中词同样局部高亮（复用既有 badge）
              child: HighlightText(
                path,
                query: Provider.of<ItemProvider?>(context, listen: false)
                        ?.searchQuery ??
                    '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.labelSmall(context)
                    .copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 列表卡缩略图（原双份实现逐行一致）。
Widget itemCardImage(BuildContext context, Item item) {
  final hasImage = item.imagePath != null && item.imagePath!.isNotEmpty;
  final spec = CardDensitySpec.of(context);
  // v1.15.3 B4：紧凑档禁缩略图单独点击（整卡进详情）；舒适档命中扩 48dp
  // 且视觉尺寸不变（透明覆盖层不改变 Stack 的 40x40 视觉布局）。
  Widget thumb = ItemThumbnail(
    imagePath: item.imagePath,
    category: item.category,
    size: spec.thumbnailSize,
  );
  if (spec == CardDensitySpec.comfortable && hasImage) {
    thumb = Stack(
      alignment: Alignment.center,
      children: [
        thumb,
        Align(
          widthFactor: 0,
          heightFactor: 0,
          child: SizedBox(
            width: 48,
            height: 48,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => showPhotoPreview(context, item.imagePath!),
            ),
          ),
        ),
      ],
    );
  }
  return thumb;
}

/// 显示模式判定（原双份实现逐行一致；displayMode 为所在页的当前模式）。
String itemCardDisplayMode(Item item, String displayMode) {
  if (displayMode != 'default') return displayMode;
  // v1.15.0 CARD-EN2（裁决 H①）：默认模式不再自动进价格分支——
  // 只有显式 displayMode='price' 才渲染价格卡；有过期日期仍走过期文案，否则默认卡。
  if (item.expireDate != null) return 'expire';
  return 'default';
}

/// 列表物品卡：选择模式 ListTile / 常规 ListTile / 价格模式三态。
Widget itemListCard({
  required BuildContext context,
  required Item item,
  required String displayMode,
  required bool isSelectionMode,
  required bool isSelected,
  required bool isExpired,

  /// 列表副标题：home = 位置路径，space = 分类名。
  required String subtitle,
  required ActionPane? startActionPane,
  required ActionPane? endActionPane,
  required VoidCallback onToggleSelection,
  required VoidCallback onLongPress,
  required Future<void> Function() onDetailClosed,

  /// 搜索态空间路径微标（仅 itemProvider.searchQuery 非空时传入）。
  String? searchLocationPath,
  VoidCallback? onLocationTap,
}) {
  // v1.15.0 V3：列表行唯一状态标记（借出中 > 过期文案）；原 loanChip 求值并入此处。
  final statusMark = itemRowStatusMark(context, item);
  // v1.15.0 V4：搜索词用于名称局部高亮
  final searchQuery =
      Provider.of<ItemProvider?>(context, listen: false)?.searchQuery ?? '';
  final locationBadge = searchLocationPath != null && onLocationTap != null
      ? searchLocationBadge(context, searchLocationPath, onLocationTap)
      : null;
  if (itemCardDisplayMode(item, displayMode) == 'price' &&
      !isSelectionMode) {
    return _priceListCard(
      context: context,
      item: item,
      isExpired: isExpired,
      startActionPane: startActionPane,
      endActionPane: endActionPane,
      onLongPress: onLongPress,
      onDetailClosed: onDetailClosed,
      locationBadge: locationBadge,
    );
  }

  if (isSelectionMode) {
    final theme = Theme.of(context);
    final density = CardDensitySpec.of(context);
    return Card(
      margin: EdgeInsets.only(bottom: density.cardSpacing),
      color: isSelected
          ? theme.colorScheme.primary
              .withValues(alpha: AppDataPalette.tintSoft)
          : null,
      shape: AppShape.card(
        BorderRadius.circular(AppRadius.lg),
        side: BorderSide(
          color: isSelected ? theme.colorScheme.primary : Colors.transparent,
          width: 1.5,
        ),
      ),
      child: ListTile(
        leading: Checkbox(
          value: isSelected,
          onChanged: (value) => onToggleSelection(),
        ),
        title: HighlightText(
          item.name,
          query: searchQuery,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        // v1.15.0 V3：每行至多一个状态标记（借出中 > 过期文案）
        subtitle: Row(
          children: [
            Flexible(
              child: locationBadge ??
                  Text(
                    subtitle,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.bodySmall(context),
                  ),
            ),
            if (statusMark != null) ...[
              const SizedBox(width: AppSpacing.sm),
              statusMark,
            ],
          ],
        ),
        trailing: Text(
          '×${item.quantity}',
          style: AppText.bodySmall(context).copyWith(
              color: Theme.of(context).colorScheme.secondary,
              fontWeight: FontWeight.w500),
        ),
        onTap: onToggleSelection,
      ),
    );
  }

  // v1.9.4 I6：卡片 12dp 间距移到 Slidable 外层——按钮区（SizedBox.expand）
  // 只撑满 Slidable 高度，卡片 margin 留在外层才与卡片本体等高。
  final density = CardDensitySpec.of(context);
  return Padding(
    padding: EdgeInsets.only(bottom: density.cardSpacing),
    child: Slidable(
      groupTag: 'tidy_item_cards',
      startActionPane: startActionPane,
      endActionPane: endActionPane,
      // F1：Card 白底放进 SlideSquish 内一起压缩——白底留在 Slidable 直接子层时
      // 按钮区会被全宽白底遮住（贴着看像按钮浮在内容上、宽度变宽）。
      child: SlideSquish(
        child: Card(
          margin: EdgeInsets.zero,
          shape: AppShape.card(BorderRadius.circular(AppRadius.lg)),
          child: ListTile(
            minTileHeight: density == CardDensitySpec.comfortable
                ? null
                : density.listMinHeight,
            leading: itemCardImage(context, item),
          title: HighlightText(
            item.name,
            query: searchQuery,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          // v1.15.0 V3：每行至多一个状态标记（借出中 > 过期文案），
          // 数量（×N）移到行尾右侧。
          subtitle: Row(
            children: [
              Flexible(
                child: locationBadge ??
                    Text(
                      subtitle,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.bodySmall(context),
                    ),
              ),
              if (statusMark != null) ...[
                const SizedBox(width: AppSpacing.sm),
                statusMark,
              ],
            ],
          ),
          trailing: Text(
            '×${item.quantity}',
            style: AppText.bodySmall(context).copyWith(
                color: Theme.of(context).colorScheme.secondary,
                fontWeight: FontWeight.w500),
          ),
          onTap: () async {
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => ItemDetailPage(item: item),
              ),
            );
            // 返回后刷新数据
            await onDetailClosed();
          },
            onLongPress: onLongPress,
          ),
        ),
      ),
    ),
  );
}

Widget _priceListCard({
  required BuildContext context,
  required Item item,
  required bool isExpired,
  required ActionPane? startActionPane,
  required ActionPane? endActionPane,
  required VoidCallback onLongPress,
  required Future<void> Function() onDetailClosed,
  Widget? locationBadge,
}) {
  final totalPrice = (item.price ?? 0) * item.quantity;
  final attributeProvider = context.read<AttributeProvider>();
  final itemProvider = context.read<ItemProvider>();
  final loanChip = loanStatusChip(context, item);

  final data = getPriceItemCardData(item, attributeProvider, itemProvider);
    final hasPurchaseDate = data['hasPurchaseDate'] == true;
    final hasUsageCount = data['hasUsageCount'] == true;
    final daysOwned = data['daysOwned'] as int? ?? 0;
    final usageCount = data['usageCount'] as int? ?? 0;

    final List<String> subtitleLines = [];
    if (hasPurchaseDate) {
      final dailyCost = daysOwned > 0 ? totalPrice / daysOwned : totalPrice;
      subtitleLines.add('${formatCurrency(dailyCost)} × $daysOwned天');
    }
    if (hasUsageCount) {
      final costPerUse = usageCount > 0 ? totalPrice / usageCount : totalPrice;
      subtitleLines.add('${formatCurrency(costPerUse)} × $usageCount次');
    }
    if (subtitleLines.isEmpty) {
      // v1.13.15 M12：未估价不显示 ¥0.00；已估价统一走 formatCurrency（千分位+两位小数）
      final price = item.price;
      subtitleLines.add(
          '${price == null ? '未估价' : formatCurrency(price)} × ${item.quantity}件');
    }

    // v1.9.4 I6：同普通列表卡——12dp 间距外移到 Slidable 外层，按钮与卡片等高
    final density = CardDensitySpec.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: density.cardSpacing),
      child: Slidable(
        groupTag: 'tidy_item_cards',
        startActionPane: startActionPane,
        endActionPane: endActionPane,
        // F1：Card 白底放进 SlideSquish 内一起压缩（理由同上）。
        child: SlideSquish(
          child: Card(
            margin: EdgeInsets.zero,
            shape: AppShape.card(BorderRadius.circular(AppRadius.lg)),
            child: InkWell(
          onTap: () async {
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => ItemDetailPage(item: item),
              ),
            );
            await onDetailClosed();
          },
          onLongPress: onLongPress,
          customBorder: AppShape.card(BorderRadius.circular(AppRadius.lg)),
          child: Padding(
            padding: EdgeInsets.all(density.cardSpacing),
            child: Row(
              children: [
                itemCardImage(context, item),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      HighlightText(
                        item.name,
                        query: Provider.of<ItemProvider?>(context,
                                    listen: false)
                                ?.searchQuery ??
                            '',
                        style: AppText.titleMedium(context)
                            .copyWith(fontWeight: FontWeight.w500),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      ...subtitleLines.map((line) => Text(
                            line,
                            style: AppText.bodySmall(context).copyWith(
                              color:
                                  Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                          )),
                      if (locationBadge != null) ...[
                        const SizedBox(height: AppSpacing.xs),
                        locationBadge,
                      ],
                      if (loanChip != null) ...[
                        const SizedBox(height: AppSpacing.xs),
                        loanChip,
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                // v1.8.4 D 组：价格不参与 flex（原先 Flexible 默认 flex:1 与
                // 标题 Expanded 平分空间 → 标题被压半宽、价格停在行中段）。
                // 现改为非 flex 固定块：标题 Expanded 独占剩余宽度，价格贴右缘。
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '¥${formatMoney(totalPrice)}',
                    style: AppText.titleMedium(context).copyWith(
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.primary),
                    maxLines: 1,
                  ),
                ),
              ],
            ),
          ),
            ),
          ),
        ),
      ),
    );
}

/// 网格物品卡：价格模式 FutureBuilder / 常规两态 + 卡体。
Widget itemGridCard({
  required BuildContext context,
  required Item item,
  required String displayMode,

  /// 网格元信息行：home = '$spacePath  ×N'，space = '×N'。
  required String metaText,

  /// 常规模式下元信息行之外的副标题行：home = []，space = [分类]。
  required List<String> defaultSubLines,
  required bool isSelectionMode,
  required bool isSelected,
  required bool isExpired,
  required ActionPane? startActionPane,
  required ActionPane? endActionPane,
  required VoidCallback onToggleSelection,
  required VoidCallback onLongPress,
  required Future<void> Function() onDetailClosed,
  String? searchLocationPath,
  VoidCallback? onLocationTap,
  /// v1.15.3 B5：来源前缀 Hero tag（如 home-grid-$id / space-grid-$id）。
  String? heroTag,
}) {
  final locationBadge = searchLocationPath != null && onLocationTap != null
      ? searchLocationBadge(context, searchLocationPath, onLocationTap)
      : null;
  if (itemCardDisplayMode(item, displayMode) == 'price') {
    final totalPrice = (item.price ?? 0) * item.quantity;
    final data = getPriceItemCardData(
        item, context.read<AttributeProvider>(), context.read<ItemProvider>());
      final hasPurchaseDate = data['hasPurchaseDate'] == true;
      final hasUsageCount = data['hasUsageCount'] == true;
      final daysOwned = data['daysOwned'] as int? ?? 0;
      final usageCount = data['usageCount'] as int? ?? 0;
      final lines = <String>[];
      if (hasPurchaseDate) {
        final dailyCost = daysOwned > 0 ? totalPrice / daysOwned : totalPrice;
        lines.add('${formatCurrency(dailyCost)} × $daysOwned天');
      }
      if (hasUsageCount) {
        final costPerUse = usageCount > 0 ? totalPrice / usageCount : totalPrice;
        lines.add('${formatCurrency(costPerUse)} × $usageCount次');
      }
      if (lines.isEmpty) {
        // v1.8.1 F1：qty=1 时大号总价与"单价 × 1件"完全重复（截图反馈溢出项），
        // 只保留大号总价行；qty>1 时副标题提供单价信息，两行并存。
        if (item.quantity != 1) {
          // v1.13.15 M12：同列表卡口径，未估价写「未估价」，已估价走 formatCurrency
          final price = item.price;
          lines.add(
              '${price == null ? '未估价' : formatCurrency(price)} × ${item.quantity}件');
        }
      }
      final priceText =
          '¥${formatMoney(totalPrice)}';
      return _gridItemCardBody(
        context: context,
        heroTag: heroTag,
        item: item,
        metaText: metaText,
        subtitleLines: lines,
        priceText: priceText,
        isSelected: isSelected,
        isSelectionMode: isSelectionMode,
        startActionPane: startActionPane,
        endActionPane: endActionPane,
        onToggleSelection: onToggleSelection,
        onLongPress: onLongPress,
        onDetailClosed: onDetailClosed,
        locationBadge: locationBadge,
      );
  }

  return _gridItemCardBody(
    context: context,
    heroTag: heroTag,
    item: item,
    metaText: metaText,
    subtitleLines: defaultSubLines,
    priceText: null,
    isSelected: isSelected,
    isSelectionMode: isSelectionMode,
    startActionPane: startActionPane,
    endActionPane: endActionPane,
    onToggleSelection: onToggleSelection,
    onLongPress: onLongPress,
    onDetailClosed: onDetailClosed,
    locationBadge: locationBadge,
  );
}

Widget _gridItemCardBody({
  required BuildContext context,
  required Item item,
  required String metaText,
  required List<String> subtitleLines,
  required String? priceText,
  required bool isSelected,
  required bool isSelectionMode,
  required ActionPane? startActionPane,
  required ActionPane? endActionPane,
  required VoidCallback onToggleSelection,
  required VoidCallback onLongPress,
  required Future<void> Function() onDetailClosed,
  Widget? locationBadge,
  /// v1.15.3 B5：来源前缀 Hero tag（如 home-grid-$id / space-grid-$id）。
  String? heroTag,
}) {
  final hasImage = item.imagePath != null && item.imagePath!.isNotEmpty;
  final density = CardDensitySpec.of(context);
  final theme = Theme.of(context);
  final expiryWidget = itemPropertyValue(context, item);
  final loanChip = loanStatusChip(context, item);
  final card = Card(
    margin: EdgeInsets.zero,
    color: isSelected
        ? theme.colorScheme.primary.withValues(alpha: AppDataPalette.tintSoft)
        : null,
    shape: AppShape.card(
      BorderRadius.circular(AppRadius.lg),
      side: BorderSide(
        color: isSelected ? theme.colorScheme.primary : Colors.transparent,
        width: 1.5,
      ),
    ),
    child: Stack(
      children: [
        InkWell(
          onTap: () async {
            if (isSelectionMode) {
              onToggleSelection();
              return;
            }
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => ItemDetailPage(
                  item: item,
                  heroTag: hasImage && !isSelectionMode ? heroTag : null,
                ),
              ),
            );
            await onDetailClosed();
          },
          onLongPress: isSelectionMode
              ? null
              : onLongPress,
          customBorder: AppShape.card(BorderRadius.circular(AppRadius.lg)),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // v1.7.24 G2（D-1 B）：全宽头图式（对齐 Google Keep 等
                // 主流网格卡）——原正方形缩略图 + 定高 100 会超高裁切、两侧
                // 大片留白；改为图片区撑满卡片内容宽、cover 裁切、
                // 仅上圆角，无图用分类 icon 区块兜底（保持头图高度不塌）。
                // v1.8.3 A：图片区改 Expanded 弹性——固定 4:3 时价格模式
                // 多出的「总价」行会把 Column 撑出固定卡高（¥200.00 画到卡外，
                // 真机截图实证），弹性后文字多一行图片矮一行，永不溢出。
                Expanded(
                  child: GestureDetector(
                    onTap: (isSelectionMode || !hasImage)
                        ? null
                        : () => showPhotoPreview(context, item.imagePath!),
                    // 头图与卡片同族超椭圆裁切，避免顶角角缝。
                    child: ClipRSuperellipse(
                      borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(AppRadius.lg)),
                      child: LayoutBuilder(
                        builder: (context, heroConstraints) {
                          if (!hasImage) {
                            final iconColor = categoryColor(item.category, context: context);
                            return Container(
                              // v1.16 V1-5 §3.3：深色下卡面同为
                              // surfaceContainerLow，占位面不可辨；
                              // 深色抬一阶 surfaceContainerHighest。
                              color: theme.brightness == Brightness.dark
                                  ? theme.colorScheme.surfaceContainerHighest
                                  : theme.colorScheme.surfaceContainerLow,
                              child: Center(
                                child: CircleAvatar(
                                  radius: 32,
                                  backgroundColor:
                                      iconColor.withValues(alpha: AppDataPalette.tintSoft), // alpha: 动态色淡填充
                                  child: CategoryIcon(
                                    category: item.category,
                                    color: iconColor,
                                    size: 44,
                                  ),
                                ),
                              ),
                            );
                          }
                          Widget img = RemoteImage(
                            imageFile: item.imagePath,
                            tier: ImageTier.medium,
                            fit: BoxFit.cover,
                            width: heroConstraints.maxWidth,
                            height: heroConstraints.maxHeight,
                          );
                          // v1.15.3 B5：有图且非选择模式才参与 Hero 飞行。
                          if (heroTag != null && !isSelectionMode) {
                            img = Hero(
                              tag: heroTag,
                              flightShuttleBuilder:
                                  (ctx, animation, direction, fromCtx, toCtx) =>
                                      ClipRSuperellipse(
                                        borderRadius: const BorderRadius.vertical(
                                            top: Radius.circular(AppRadius.lg)),
                                        child: img,
                                      ),
                              child: img,
                            );
                          }
                          return img;
                        },
                      ),
                    ),
                  ),
                ),
                // v1.15.3 B4：文字区内边距随密度档 12→8；头图贴卡片边缘（全宽）。
                Padding(
                  padding: EdgeInsets.all(density.gridTextPadding),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      HighlightText(
                        item.name,
                        query: Provider.of<ItemProvider?>(context,
                                    listen: false)
                                ?.searchQuery ??
                            '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w500),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      if (locationBadge != null)
                        Row(
                          children: [
                            Flexible(child: locationBadge),
                            if (metaText.isNotEmpty) ...[
                              const SizedBox(width: AppSpacing.xs),
                              Text(
                                metaText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppText.bodySmall(context).copyWith(color: theme.colorScheme.onSurfaceVariant),
                              ),
                            ],
                          ],
                        )
                      else
                        Text(
                          metaText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.bodySmall(context).copyWith(color: theme.colorScheme.onSurfaceVariant),
                        ),
                      // v1.7.24 G5：无过期日期时连间隔一起省略，不留空隙。
                      // v1.15.0 V3：借出中徽章已是本卡唯一状态标记，不再叠加过期文案。
                      if (priceText == null &&
                          expiryWidget != null &&
                          loanChip == null) ...[
                        const SizedBox(height: AppSpacing.xs),
                        expiryWidget,
                      ],
                      ...subtitleLines.map(
                        (line) => Text(
                          line,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.bodySmall(context).copyWith(color: theme.colorScheme.onSurfaceVariant),
                        ),
                      ),
                      if (priceText != null) ...[
                        const SizedBox(height: AppSpacing.xs),
                        // v1.8.1 F1：长价格（如 ¥12345.67）缩放适配卡片宽，
                        // 不再溢出压到相邻卡片。
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            priceText,
                            maxLines: 1,
                            style: AppText.titleMedium(context).copyWith(
                                fontWeight: FontWeight.w600,
                                color: theme.colorScheme.primary),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
        ),
        if (isSelectionMode)
          Positioned(
            right: 8,
            top: 8,
            // 选中态形状 morph：md12 → pill，形状也参与表达选中。
            child: IgnorePointer(
              child: AppShapeMorph(
                selected: isSelected,
                selectedColor: theme.colorScheme.primary,
                unselectedColor: Colors.transparent,
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: Icon(
                    isSelected ? Icons.check : Icons.circle_outlined,
                    size: AppIconSize.xs,
                    color: isSelected
                        ? theme.colorScheme.onPrimary
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        if (loanChip != null)
          Positioned(
            // v1.11.8 N-P3-3：字面量 8 → AppSpacing.sm（同值）。
            left: AppSpacing.sm,
            top: AppSpacing.sm,
            child: IgnorePointer(child: loanChip),
          ),
      ],
    ),
  );

  if (isSelectionMode) {
    return Semantics(
      selected: isSelected,
      label: '${isSelected ? '已选' : '未选'}，${item.name}',
      child: card,
    );
  }
  return Slidable(
    key: ValueKey(item.id),
    groupTag: 'tidy_item_cards',
    startActionPane: startActionPane,
    endActionPane: endActionPane,
    child: SlideSquish(child: card),
  );
}

/// 压缩式滑动（方案 A）：抵消 [Slidable] 对 child 的整体平移，改为按拖拽
/// 进度在拖出侧收缩 child 宽度——内容原地压缩让位，动作按钮随进度同步
/// 露出。消除 ScrollMotion 的"文字在动、按钮不动"视差分离，以及内容被
/// 屏幕边缘裁切的观感。
///
/// 原理：Slidable 内部用 SlideTransition 把 child 平移
/// `animation.value × direction × child宽`（value 上限为 pane extentRatio）；
/// 本组件以等量反向 Transform.translate 抵消，再对拖出侧加等量 padding
/// 使 child 宽度收缩。关闭状态（value = 0）直接透传，零开销。
class SlideSquish extends StatelessWidget {
  const SlideSquish({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final controller = Slidable.of(context);
    if (controller == null) return child;
    return LayoutBuilder(
      builder: (context, constraints) {
        return AnimatedBuilder(
          animation: controller.animation,
          child: child,
          builder: (context, child) {
            final t = controller.animation.value; // 0..extentRatio
            if (t <= 0) return child!;
            final dir = controller.direction.value.toDouble(); // ±1
            final w = constraints.maxWidth;
            final shift = t * w; // SlideTransition 的实际平移像素
            final inset = EdgeInsets.only(
              left: dir > 0 ? shift : 0,
              right: dir < 0 ? shift : 0,
            );
            return Transform.translate(
              offset: Offset(-t * dir * w, 0),
              child: Padding(padding: inset, child: child),
            );
          },
        );
      },
    );
  }
}
