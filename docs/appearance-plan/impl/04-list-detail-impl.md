# 04 物品列表双视图 + 物品详情 代码实施

> 基线：HEAD `e10c503`，v1.15.4+127。只读核对后写，未改仓库代码。
> 概念图：`images/pages/list.webp`、`images/pages/detail.webp`。概念图是氛围稿，规格以本文为准；图里正常状态的绿色圆点**不做**（违反不引入 success 绿），正常 = 无标记。
> 前置：首页实施 01/02（胶囊、搜索、工具条）先落地；详情步进器的数量清零语义依赖 v1.15.4 已落地的 `deleted_at` 修复，基线已满足。
> **点检修订（2026-12-31，HEAD 仍 `e10c503`）**：已核行号/符号并修正——网格 aspect 三处、metaText 空行与分类行迁移、面包屑环路与跳转目标、步进器拆分上限与脏态重建、底部栏未定义符号与复制/拆分守卫、附件只读/忙碌态。改后代码仍为静态核对，未编译（本机无 Flutter）。
> **二次点检修订（2026-12-31，HEAD `e10c503` v1.15.4+127）**：逐段复核行号/符号/import/类型/状态分支后补全代码段。纠正前轮三处误判：`_moveToSpace` 实际存在（move_actions.dart:89）；面包屑 `Space` 须写 `models.Space`（宿主库 models 带前缀）；步进器放「标题行右侧」在 360dp 下放不下（封面 128 + 卡片/页面边距后名称列仅约 152dp），改为名片头卡底部整行。另补：网格 later 状态与列表口径不一致、价格模式网格文字行数与 aspect、标题单行共三处、状态守卫字符串、附件 tile 未定义与高度溢出、只读态步进器、恢复到原位置按钮、三格数值数据源（无 `warrantyExpireDate` 字段）、Golden 命令与守卫断言清单。改后代码仍为静态核对，未编译。

## 0. 现状总账（先看清再动手）

| 表面 | 文件 | 行数 | 现状要点 |
|---|---|---|---|
| 密度规格 | `app/lib/theme/card_density.dart` | 52 | 舒适缩略图 40 / 间距 12 / 行高 72 / 网格内边距 12 / 2 列；紧凑 32 / 8 / 56 / 8 / 3 列（L27-41） |
| 物品卡 | `app/lib/widgets/item_card.dart` | 916 | 列表卡、价格卡、网格卡、借出角标、状态标记、搜索微标全在此；home/space 共用 |
| 缩略图 | `app/lib/widgets/item_thumbnail.dart` | 69 | 默认 size 40、radius 8；无图 = 分类图标 CircleAvatar（半径 size/2） |
| 状态词表 | `app/lib/theme/status_vocabulary.dart` | 101 | 五态文案/图标/色调；warning 底色 = surfaceContainerLow（禁 warningContainer） |
| 详情页壳 | `app/lib/pages/item/item_detail_page.dart` | 635 | AppBar + 分组卡 ListView + 底部保存按钮；part 分节 mixin |
| 详情摘要 | `detail_sections/summary_sections.dart` | 452 | 名片头（封面+名称+摘要 chip）、归属卡、数量价格卡、补充卡 |
| 封面 | `detail_sections/cover.dart` | 443 | 128×192 竖版封面 + 右下编辑角标 + Hero |
| 数量字段 | `detail_sections/quantity_fields.dart` | 382 | 数量 TextFormField + 单位 + 计数方式 SegmentedButton + 低库存 |
| 附件 | `app/lib/widgets/item_documents_section.dart` | 525 | 纵向 ListTile 列表 + Divider（L482-518），上限 3；待上传行另有一处 Divider（L334） |
| 扩展信息 | `app/lib/widgets/item_edit_shared.dart` | 870（`buildExtendedInfoSection` L247-336） | 属性字段全量渲染，空值也占行；详情/录入共用 |

已经做对、不要重做的：

- 列表卡已是独立圆角卡（`AppShape.card(AppRadius.lg)`，item_card.dart:363-366），卡间靠 `density.cardSpacing` 外边距，**没有 Divider**——「去分割线」在列表已达成。详情内仍有三处 Divider：附件成功列表（item_documents_section.dart:517）、附件待上传行（同文件 L334）、借出多条记录之间（item_detail_page.dart:482，`Divider(height: AppSpacing.lg)`）；本批只删附件两处，借出行 Divider 是记录分隔、保留并在验收里明示，不要宣称「全仓无分割线」。
- 每行至多一个状态标记已落地（`itemRowStatusMark`，L169-173：借出中 > 过期文案）。注意过期文案含 later 档（如「30天后过期」，`itemPropertyValue` L110-120 只滤 unknown），本批改圆点后 later 不再显示，是有意的行为变化（与 impl/00 V2-1「later/unknown 不渲染」一致），网格侧须同步（见 1.6）。
- 网格已是全宽头图 + Expanded 弹性图片区（L696-751），无图分类图标兜底（圆形 CircleAvatar radius 32，L712-721），Hero 已接（L733-745）。
- 摘要区已是「有内容才显示」：附件、标签、备注、扩展属性非空才渲染（summary_sections.dart:209-294），扩展属性上限 4 行。
- 数量三元行「总计 · 可用 · 借出」已落地（summary_sections.dart:389-443）。

所以本批是**放大与收敛**，不是重写。改动面：card_density 数值、item_card 呈现层、item_thumbnail 圆角、详情头部与底部栏组装、附件横排。

---

## 第一批：列表双视图

### 1.1 密度数值（card_density.dart L27-41）

现状摘录：

```dart
static const comfortable = CardDensitySpec(
  thumbnailSize: 40, cardSpacing: 12, listMinHeight: 72,
  gridTextPadding: 12, gridColumns: 2,
);
static const compact = CardDensitySpec(
  thumbnailSize: 32, cardSpacing: 8, listMinHeight: 56,
  gridTextPadding: 8, gridColumns: 3,
);
```

改后（舒适 60、紧凑 44；行高随缩略图 + 内边距推导）：

```dart
static const comfortable = CardDensitySpec(
  thumbnailSize: 60, // 56–64 区间取 60：360dp 宽下标题仍有 ~180dp
  cardSpacing: 12,
  listMinHeight: 84, // 60 缩略图 + 上下各 12 内边距
  gridTextPadding: 12,
  gridColumns: 2,
);
static const compact = CardDensitySpec(
  thumbnailSize: 44, // 40–44 区间取上限，紧凑档也要认得出实物
  cardSpacing: 8,
  listMinHeight: 64, // 44 缩略图 + 上下各 8 内边距 = 60，minHeight 再留 4 呼吸
  gridTextPadding: 8,
  gridColumns: 3,
);
```

连带必改：

1. `app/test/brand_visual_guard_test.dart:236-241` 有字符串断言 `thumbnailSize: 40/32`、`listMinHeight: 72/56`，改后必红，同步改断言为新值（60/44、84/64）。该守卫还断言设置页密度文案等（L243-247），不动。
2. item_card.dart:225-251 舒适档缩略图 48dp 透明命中层：缩略图已 60 > 48，命中层失去意义，整段删除，改为缩略图本身点击（见 1.2）。注释里「40x40 视觉布局」一并删；card_density.dart:9 类注释「舒适档缩略图命中扩至 48dp」同步改。
3. 默认档取舍：舒适档一屏件数约从 8–9 降到 5–6。**先用真实库存试**：若默认用户库存 >200 件，考虑默认紧凑、舒适作可选。设置项已有（`SettingsProvider.cardDensity`，settings_provider.dart:88 默认 `'comfortable'`、L404-407 setter），只改默认值一行，先不改，试完再定（与 impl/00 V2-1 一致）。
4. 密度数值还被两处写死间距绕过：多选态卡片下边距写死 `AppSpacing.md`（item_card.dart:309，紧凑档应为 8）、价格卡内边距用 `density.cardSpacing`（L482，已随档）。多选边距改 `density.cardSpacing`，但多选分支在取 `density`（L353）之前，须把 `final density = CardDensitySpec.of(context);` 上移到 L286 附近共用。

### 1.2 缩略图圆角与无图占位（item_thumbnail.dart）

现状：radius 默认 8（L26），无图 CircleAvatar 圆形（L51-60）——60dp 时圆形占位与方形照片混排很跳。

改后：调用方传 radius，舒适 12（AppRadius.md）、紧凑 8（AppRadius.sm）；无图占位改同尺寸超椭圆方块：

```dart
// item_thumbnail.dart L48-61 替换
} else {
  final iconData = fallback ?? categoryIconData(category);
  final iconColor = color ?? categoryColor(category, context: context);
  child = Container(
    width: size,
    height: size,
    decoration: ShapeDecoration(
      color: iconColor.withValues(alpha: AppDataPalette.tintSoft),
      shape: AppShape.card(BorderRadius.circular(radius)),
    ),
    child: Center(
      child: CategoryIcon(
        category: category,
        fallback: iconData,
        color: iconColor,
        size: size * 0.55, // 原 0.7 在 60dp 下过大
      ),
    ),
  );
}
```

需在 item_thumbnail.dart 新增 import `../theme/app_shape.dart`（`AppShape.card(BorderRadiusGeometry)`，app_shape.dart:15-19，与 item_card 用法一致）；`AppDataPalette`、`CategoryIcon`、`categoryIconData/categoryColor` 已 import。item_card.dart 已 import app_spacing/app_shape（L13-15），`AppRadius` 可直接用。item_card.dart:222-253 整个 `itemCardImage` 改为（用 `ItemThumbnail` 自带 `onTap` 参数，item_thumbnail.dart:17/63-67，不再外包 GestureDetector）：

```dart
Widget itemCardImage(BuildContext context, Item item) {
  final hasImage = item.imagePath != null && item.imagePath!.isNotEmpty;
  final spec = CardDensitySpec.of(context);
  final comfortable = spec == CardDensitySpec.comfortable;
  return ItemThumbnail(
    imagePath: item.imagePath,
    category: item.category,
    size: spec.thumbnailSize,
    radius: comfortable ? AppRadius.md : AppRadius.sm,
    // 紧凑档禁缩略图单独点击（整卡进详情）；舒适档点图预览，命中区即图本身 60dp。
    onTap: comfortable && hasImage
        ? () => showPhotoPreview(context, item.imagePath!)
        : null,
  );
}
```

注：`spec == CardDensitySpec.comfortable` 靠 `fromName` 返回 const 单例（card_density.dart:43-44）成立；若将来 spec 改为动态构造，此比较失效，届时应改传 mode。本批沿用现有同款比较（item_card.dart:232/367）。

连带影响（二次点检补）：`ItemThumbnail` 还有四个调用方——total_value_items_page.dart:695（size 48）、pending_value_items_page.dart:512、low_stock_items_page.dart:673、expired_items_page.dart:191。占位方块化对它们同样生效（好事），但 radius 仍走默认 8；验收时这四页各截一图确认无图占位不突兀，不在本批改它们的尺寸。

网格无图占位同步方块化（item_card.dart:707-723）：头图区中央圆形 CircleAvatar 与列表方块口径不一致，改为 64×64 超椭圆方块，图标 36：

```dart
if (!hasImage) {
  final iconColor = categoryColor(item.category, context: context);
  return Container(
    color: theme.colorScheme.surfaceContainerLow,
    child: Center(
      child: Container(
        width: 64,
        height: 64,
        decoration: ShapeDecoration(
          color: iconColor.withValues(alpha: AppDataPalette.tintSoft),
          shape: AppShape.card(BorderRadius.circular(AppRadius.md)),
        ),
        child: Center(
          child: CategoryIcon(
            category: item.category,
            color: iconColor,
            size: 36,
          ),
        ),
      ),
    ),
  );
}
```

### 1.3 状态圆点（替代借出胶囊 + 过期文案的列表呈现）

现状：列表副标题行 = 位置文本 + 状态标记（借出胶囊 L127-163 或过期彩色文案 L110-120）。胶囊在 60dp 大图旁显重，且与首页胶囊语言重复。

裁决分工：**列表行用 6dp 圆点 + 短词，网格卡用角标，首页用胶囊**，三处不叠加。新增函数放 item_card.dart（所需 import 已齐：expiry_semantics L5、status_vocabulary L12、settings/loan provider L9-10、app_text/app_spacing L11/13）；`itemRowStatusMark` 改指向它；借出胶囊 `loanStatusChip` 保留给网格左上角（L853-859）与价格卡（L432）。

拆成两个函数（二次点检修订）：借出圆点与过期圆点分开，网格侧只取过期圆点，避免与借出胶囊叠加、也避免 later 档在网格漏显（原网格走 `itemPropertyValue`，later 会显示）：

```dart
/// 列表行状态圆点：6dp 点 + 短词。正常/later/unknown 不渲染（无 success 绿）。
Widget? itemRowStatusDot(BuildContext context, Item item) {
  final sp = context.watch<SettingsProvider>();
  final loanProvider = Provider.of<LoanProvider?>(context);
  final onLoan = sp.enableLoans &&
      (loanProvider?.loans.any((l) => l.itemId == item.id && l.isActive) ?? false);
  if (onLoan) {
    return _statusDot(context,
        spec: StatusVocabulary.loaned, label: StatusVocabulary.loaned.label);
  }
  return expiryStatusDot(context, item);
}

/// 过期/临期圆点（列表行与网格左上共用）。later（还早）与 unknown 不渲染：
/// 状态只在需要行动时出现。today 档归临期色调、文案用 info.label（今日过期）。
Widget? expiryStatusDot(BuildContext context, Item item) {
  final threshold = context.watch<SettingsProvider>().expiringThresholdDays;
  final info = ExpiryInfo.ofItem(item, threshold: threshold);
  if (info.level == ExpiryLevel.later || info.level == ExpiryLevel.unknown) {
    return null;
  }
  final spec = info.level == ExpiryLevel.expired
      ? StatusVocabulary.expired
      : StatusVocabulary.expiring;
  return _statusDot(context, spec: spec, label: info.label,
      semantics: info.semanticsLabel);
}

Widget _statusDot(BuildContext context,
    {required StatusSpec spec, required String label, String? semantics}) {
  final fg = StatusVocabulary.foreground(context, spec.tone);
  return Semantics(
    label: semantics ?? spec.semantics,
    excludeSemantics: true, // 子 Text 不再重复朗读（原胶囊/AppText.expiry 有双读问题）
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6, height: 6,
          decoration: BoxDecoration(color: fg, shape: BoxShape.circle),
        ),
        const SizedBox(width: AppSpacing.xs),
        // 副标题行里 statusMark 是非 flex 子项、宽度无界，须限宽省略，
        // 否则「已过期123天」+ 长位置在 360dp/1.3× 下溢出。
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 120),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.bodySmall(context).copyWith(color: fg),
          ),
        ),
      ],
    ),
  );
}
```

然后 `itemRowStatusMark`（L169-173）函数体改为 `return itemRowStatusDot(context, item);`，调用处（L286）不动。`itemPropertyValue`（L110-120）改后无调用方：删除该函数（全仓 grep 无外部引用），或保留并注明待删——推荐删除，避免 later 口径双轨。注意守卫 `status_vocabulary_test.dart:27-32` 断言 item_card.dart 含字符串 `label: spec.semantics`、`spec.label`、`spec.icon`：改后 `spec.label`（借出圆点 label）与 `spec.icon`（loanStatusChip 保留）仍在，`label: spec.semantics` 变为 `label: semantics ?? spec.semantics`，守卫必红，须同步改断言字符串（见 §3）。

价格卡 L432 直接用 `loanStatusChip`，保持胶囊（价格模式信息密度高，胶囊更醒目）——若要统一，把 L432 也换圆点，二选一，本文推荐价格卡保留胶囊。价格卡不显示过期状态是现状，本批不补。

状态优先级不变：借出 > 已过期 > 临期（today/soon）。低库存不在列表行显示（进专列页），避免第四种标记。保修物品（customAttributes=='warranty'）的 label 是「已过保N天」等（expiry_semantics.dart:59），圆点文案自动跟随，不另处理。

### 1.4 数量胶囊（trailing ×N）

现状：纯文本 `×N`，secondary 色 w500（L395-400，多选态 L340-345 同款）。改轻量胶囊，与状态圆点分工：数量是事实不是状态，用中性面：

```dart
Widget _quantityPill(BuildContext context, int quantity) {
  final cs = Theme.of(context).colorScheme;
  return Container(
    padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
    decoration: BoxDecoration(
      color: cs.surfaceContainerLow,
      borderRadius: BorderRadius.circular(AppRadius.pill),
    ),
    child: Text(
      '×$quantity',
      style: AppText.bodySmall(context).copyWith(
        color: cs.onSurfaceVariant,
        fontWeight: FontWeight.w500,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
  );
}
```

替换 L340-345（多选态）与 L395-400（常规态）两处 trailing 为 `trailing: _quantityPill(context, item.quantity)`。`FontFeature` 来自 dart:ui，material 已导出，item_card.dart 无需新 import。数量为 1 时是否隐藏：概念图全显示；本文建议**全显示**（扫视对齐、盘点时不用猜），逐件模式 quantity 恒 1 也显示 ×1 与详情步进器口径一致。大数量（×1000+）胶囊变宽挤压标题：标题已单行省略（1.5），trailing 不设限宽，验收时用 ×9999 验一遍 360dp 不溢出。

### 1.5 信息上限（1 标题 / 2 次要 / 1 状态）

现状已接近：标题 maxLines 2、副标题一行位置 + 一个状态标记。收紧：

1. 标题改 `maxLines: 1`，**共三处**（二次点检补全）：多选态 HighlightText（L317-322）、常规态（L371-376）、价格卡（L491-501）。长名进详情看全，列表扫视优先；搜索高亮参数不变。代价明示：长名称在列表被截断且无 Tooltip，靠搜索高亮与详情确认——与 impl/00「文字 ≤2 行」口径一致，接受。
2. 副标题位置文本保持一行省略（已有 L383-387）；搜索态 locationBadge 与位置文本互斥（已有 L382）。多选态副标题同构（L324-339），状态圆点在多选态同样显示（现状如此），保留。
3. 网格卡文字区（L753-825）现状行数：名称 1 + meta 1 + 过期 1（非价格）+ subtitleLines（价格模式最多 2 行：日均/次均，或单价行）+ 价格 1。收紧后：非价格 = 名称 + meta（2 行，状态移左上圆点胶囊）；价格 = 名称 + meta + subtitleLines(≤2) + 价格（最多 5 行）——「文字 ≤2 行」只对非价格模式成立，价格模式靠 Expanded 图片区让位（见 1.6 aspect）。subtitleLines 渲染分支（L799-806）改为仅 `priceText != null` 时渲染（该参数在价格/非价格两路共用，item_card.dart:606/624，非价格路传 defaultSubLines）；space 页分类行按 1.6 迁入 metaText 后 defaultSubLines 传空。

### 1.6 网格数量角标 + 状态角标

现状：数量埋在 metaText 里（home='$spacePath  ×N'，home_tab.dart:670；space='×N'，space_tab.dart:447），借出胶囊左上角（L853-859），过期文案在文字区（L793-798，非价格模式且无借出时）。

改后：数量半透明胶囊浮右上角；借出保留左上胶囊；过期/临期改左上圆点胶囊（与借出互斥，借出优先；later/unknown 不渲染，与列表口径一致）；文字区删过期行。价格模式网格此前不显示过期文案，本批左上圆点在价格模式也显示（与借出胶囊同待遇，信息不丢）——这是新增可见信息，验收时确认不与价格行重复表达。

`_gridItemCardBody` 内先改求值（L657-658）：`expiryWidget` 换 `final expiryDot = expiryStatusDot(context, item);`，删 L793-798 过期文字行。在 Stack（L663）内、选择角标（L829）之前插入数量角标，借出胶囊之后（L859 后）插入过期圆点胶囊：

```dart
if (!isSelectionMode) // 选择模式右上已有选中角标（L829-852），避免叠位
  Positioned(
    right: AppSpacing.sm,
    top: AppSpacing.sm,
    child: IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
        decoration: BoxDecoration(
          // 半透明承托：照片上可读，深浅图都不刺眼；描边保证无图浅底上也有边界
          color: theme.colorScheme.surface.withValues(alpha: 0.82),
          border: Border.all(color: theme.colorScheme.outlineVariant),
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: Text(
          '×${item.quantity}',
          style: AppText.bodySmall(context).copyWith(
            color: theme.colorScheme.onSurface,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    ),
  ),
if (loanChip == null && expiryDot != null)
  Positioned(
    left: AppSpacing.sm,
    top: AppSpacing.sm,
    child: IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface.withValues(alpha: 0.82),
          border: Border.all(color: theme.colorScheme.outlineVariant),
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: expiryDot,
      ),
    ),
  ),
```

选择模式下过期圆点/借出胶囊保留显示（现状过期文案与借出胶囊在选择模式都显示），只藏数量角标。

metaText 迁移（两处调用方，逐字改）：

- home（home_tab.dart:670）：`metaText: searchingLocation ? '' : spacePath,`（搜索态位置走 locationBadge，meta 为空串；非搜索态只留空间路径，去掉尾部 `  ×N`）。
- space（space_tab.dart:447-448）：`metaText: item.category ?? '未分类', defaultSubLines: const [],`（分类迁入 meta，否则分类丢失；价格模式下分类也会显示在 meta 行，是顺带改善）。
- `_gridItemCardBody` meta 行加空串守卫：非 badge 分支（L784-790）改为 `else if (metaText.isNotEmpty) Text(...)`，否则 home 搜索态空串仍占一行高（badge 分支 L773 已有此判断）。名称与 meta 之间的 `SizedBox(height: AppSpacing.xs)`（L768）在 meta 与 badge 都空时也会留空隙，一并改为条件渲染：`if (locationBadge != null || metaText.isNotEmpty) const SizedBox(height: AppSpacing.xs),`。

网格比例：`childAspectRatio: 0.78` 全仓共**三处**——home_tab.dart:540、space_tab.dart:424（空间内物品网格）、space_sections/breadcrumb_browser.dart:183（**空间卡网格**，属 05 文档 Bento 卡，勿随本批改）。前两处改法（二次点检修订，偏离 impl/00「0.78→0.82」一刀切，理由见下）：

```dart
// 非价格模式文字少一行（过期行移除），0.82；价格模式文字最多 5 行，
// 保持 0.78 保图片区高度（紧凑 3 列卡宽约 104dp，0.82 时图片区只剩个位数高度）。
childAspectRatio: _displayMode == 'price' ? 0.78 : 0.82,
```

两处 delegate 所在 State 都有 `_displayMode` 字段（home_tab.dart:111、space_tab.dart:70）。验收：紧凑档 + 价格模式 + 长价（¥12345.67）截图，图片区高度 ≥40dp 且价格不溢出；若仍过矮，再单独议价格模式 aspect 下调（如 0.72），不要回滚非价格 0.82。此偏离需同步 impl/00 V2-1 验收口径（本文只改 04，00 由主 agent 同步）。

### 1.7 列表行高与内边距

ListTile 默认内边距在 60dp 图下偏紧。常规态 ListTile（L366-369）补：

```dart
contentPadding: const EdgeInsets.symmetric(
    horizontal: AppSpacing.md, vertical: AppSpacing.sm),
minTileHeight: density.listMinHeight, // 两档都走规格，删舒适档 null 分支
```

多选态 ListTile（L312）同步 `contentPadding` 与 `minTileHeight: density.listMinHeight`（density 上移见 1.1 第 4 条）；多选 leading 是 Checkbox 不放大，行高由 minTileHeight 撑到与常规态一致，避免进出多选时列表跳动。价格卡是 InkWell+Row（L469-537），内边距已是 `density.cardSpacing`，不加 minTileHeight；60dp 图下价格卡高度由内容决定，验收看标题两行→一行后卡高是否过矮（图 60 + 上下 12 = 84，与舒适列表行齐平，预期一致）。

### 第一批操作顺序

1. card_density 数值 + brand_visual_guard 断言同步 → 跑守卫测试。
2. item_thumbnail 占位方块化 + item_cardImage 简化。
3. 状态圆点 + 数量胶囊 + 标题单行。
4. 网格角标 + metaText 迁移 + aspect 条件式（非价格 0.82/价格 0.78）。
5. Golden 更新（见 §3），真机双档密度各截一屏对比件数。

---

## 第二批：详情页

现状结构（item_detail_page.dart:302-414）：AppBar（标题+二维码/模板/删除，L305-326；复制/拆分态无 actions）→ 只读横幅（!canEdit，L333-356）→ 名片头卡（128×192 封面 + 名称 + 摘要 chip 列，summary_sections.dart:117-143）→ 归属卡 → 数量价格卡（含使用+1 trailing）→ 补充卡 → 扩展信息 → 借出卡 → 保修卡（条件）/周期维护/数量流水/附件 → 移动按钮组（恢复到原位置条件按钮 + 移动 + 跨家庭，L400-409）→ 底部保存按钮。借出/保修/维护/流水/附件/移动组在复制/拆分态整组不渲染（L370/374/400 守卫）。

目标结构：名片头卡（封面+名称+灰字元数据，卡底整行面包屑胶囊 + 步进器行）→ 三格数值 → 档案分组（空字段隐藏）→ 附件横条 → 底部常驻操作栏。大图头不做（2.6）。**表单逻辑零改**：所有 controller、保存链路原样，只搬呈现与组装；唯一校验变化是数量 TextFormField 移除后 validator 迁到保存前检查（2.2），语义不变。复制/拆分/只读三态守卫全部保留。宿主库需新增三个 import（part 文件共用，写在 item_detail_page.dart 头部）：`../../utils/app_navigation.dart`（面包屑跳转）、`../../domain/expiry_semantics.dart` 与 `../../utils/money_format.dart`（三格数值）；其余符号（SpaceProvider/HouseProvider/LoanProvider/SettingsProvider/AppSpacing/AppRadius/AppText/AppIconSize）已 import。

### 2.1 面包屑胶囊 + 灰字元数据（summary_sections.dart:117-299）

现状位置 chip 是整行胶囊（place 图标 + 完整路径 `getSpacePath(includeSelf: true)` 以 ` - ` 连接，最多两行 + Tooltip，L198-205），位于名称下方约 152dp 宽的摘要列内（360dp 屏：页面边距 32 + 卡片内边距 32 + 封面 128 + 间距 16，名称列仅约 152dp）。面包屑逐段胶囊放不进这一列，**改名片头卡结构**：`_buildHeaderCard`（L117-143）由 Row 改为 Column[ Row(封面, Expanded(名称 + 灰字元数据 + 摘要行去位置 chip)), 面包屑整行, 步进器行（2.2） ]。摘要行（`_buildSummaryLine` L145-299）删位置 chip 段（L196-206），其余分类/附件/标签/备注/扩展属性原样；`spacePath` 变量随之删除。

数据源是 `_selectedSpaceId`（表单当前选择，随编辑变化），不是 `widget.item.spaceId`。拼链带环路保护与深度上限（照 space_provider.dart:113-137 `_updateBreadcrumb` 与 utils/space_path.dart 的 visited+maxDepth 8 口径；`spacePathParts` 只回名字、无 id，不够跳转用，故在 summary 内拼 `models.Space` 链）。跳转语义定版：点段 = 脏态确认后离开详情并切空间 Tab 下钻（复用搜索微标的 `AppNavigation.goToSpace`，app_navigation.dart:22-25；详情页是 push 在 Tab 之上的路由，必须先 pop 再 goToSpace，否则 Tab 切换发生在详情页底下、用户无感）。复制/拆分态不可点（表单语境，点了会丢复制/拆分进度）；只读态可点（无保存链路，但仍走脏态确认，防只读误改字段后无声丢失）。

```dart
// summary_sections.dart：DetailSummarySections mixin 内新增。
// mixin 顶部抽象声明区（L16-27）须补三行，否则 analyzer 报未定义：
//   bool get hasUnsavedChanges;
//   Future<bool> confirmDiscardUnsaved();
//   void markUnsavedHandled();

Widget _buildBreadcrumbRow() {
  return Consumer<SpaceProvider>(
    builder: (context, spaceProvider, _) {
      final leaf = _selectedSpaceId != null
          ? spaceProvider.getSpaceById(_selectedSpaceId)
          : null;
      if (leaf == null) {
        return Align(
          alignment: Alignment.centerLeft,
          child: _summaryChip(Icons.place_outlined, '未选位置'),
        );
      }
      // 拼父链：visited 防环、深度上限 8（与 formatSpacePath 口径一致）
      final chain = <models.Space>[];
      final visited = <String>{};
      models.Space? cur = leaf;
      while (cur != null && chain.length < 8 && visited.add(cur.id)) {
        chain.insert(0, cur);
        final pid = cur.parentId;
        cur = (pid == null || pid.isEmpty)
            ? null
            : spaceProvider.getSpaceById(pid);
      }
      final clickable = !widget.isCopy && !widget.isSplit;
      return Wrap(
        spacing: AppSpacing.xs,
        runSpacing: AppSpacing.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (var i = 0; i < chain.length; i++) ...[
            if (i > 0)
              Icon(Icons.chevron_right_outlined,
                  size: AppIconSize.badge,
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
            if (clickable)
              InkWell(
                borderRadius: BorderRadius.circular(AppRadius.pill),
                onTap: () => _jumpToSpace(chain[i].id),
                child: _summaryChip(
                  i == chain.length - 1
                      ? Icons.place_outlined
                      : Icons.folder_outlined,
                  chain[i].name,
                ),
              )
            else
              _summaryChip(
                i == chain.length - 1
                    ? Icons.place_outlined
                    : Icons.folder_outlined,
                chain[i].name,
              ),
          ],
        ],
      );
    },
  );
}

Future<void> _jumpToSpace(String spaceId) async {
  if (hasUnsavedChanges) {
    final discard = await confirmDiscardUnsaved();
    if (!discard || !mounted) return;
  }
  markUnsavedHandled(); // 绕过 guardPop 的二次拦截（unsaved_guard.dart:106-123）
  Navigator.of(context).pop();
  AppNavigation.goToSpace(spaceId);
}
```

注意：`_summaryChip`（L329-357）是 Row(mainAxisSize.min) + Flexible(Text)，在 Wrap 内宽度无界时 Flexible 按内容收缩、长段名不省略——单段名超长（>整行宽）会溢出。给 chip 文本加 `maxLines: 1` 已有（默认参数），但无界宽下不触发省略；面包屑段须限宽：把 `_summaryChip` 外包 `ConstrainedBox(maxWidth: 160)`，或给 `_summaryChip` 加可选 `maxWidth` 参数。长路径折行后 Tooltip 可删；守卫 brand_visual_guard_test.dart:303-306 断言 summary 含 `maxLines: 2,` 与 `Tooltip(`，删位置 chip 后必红，同步改守卫为面包屑落点断言（如含 `_buildBreadcrumbRow`、`visited.add`）。回收站/垃圾桶为叶节点时点段会下钻到特殊空间（focusSpace 不排除特殊类型，space_provider.dart:105-111），与搜索微标行为一致，接受；验收时点一遍确认不崩。

灰字元数据行：名称下加一行 bodySmall onSurfaceVariant。数据核对（models.dart:258-292）：`Item` 有 purchaseDate（可空）/createdAt/shortCode（可空）/creatorId，但**没有录入人姓名**（只有 creatorId），不要写死姓名、也不要为此新查成员表（本批不加请求）；购买日期取 `item.purchaseDate`（属性表「购买日期」是另一来源，price 卡在用，详情头部不混用，两者不一致时以字段为准并在验收注明）。缺哪项省哪项，全缺不渲染（createdAt 必有，故至少一行「录入于」；复制/拆分态显示的是原物品元数据，误导，故复制/拆分态整行不渲染）：

```dart
Widget? _buildMetaLine() {
  if (widget.isCopy || widget.isSplit) return null;
  final item = widget.item;
  final parts = <String>[
    if (item.purchaseDate != null)
      '${item.purchaseDate!.year}-${item.purchaseDate!.month.toString().padLeft(2, '0')} 购入'
    else
      '${item.createdAt.year}-${item.createdAt.month.toString().padLeft(2, '0')} 录入',
    if (item.shortCode != null && item.shortCode!.isNotEmpty)
      '短码 ${item.shortCode}',
  ];
  if (parts.isEmpty) return null;
  return Text(
    parts.join(' · '),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: AppText.bodySmall(context).copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );
}
```

名片头卡组装（`_buildHeaderCard` L117-143 整体替换，步进器行见 2.2）：

```dart
Widget _buildHeaderCard() {
  final metaLine = _buildMetaLine();
  return Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildCoverThumb(),
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildNameField(),
                    if (metaLine != null) ...[
                      const SizedBox(height: AppSpacing.xs),
                      metaLine,
                    ],
                    const SizedBox(height: AppSpacing.sm),
                    _buildSummaryLine(), // 已删位置 chip 段
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          _buildBreadcrumbRow(),
          const SizedBox(height: AppSpacing.md),
          _buildQuantityStepperRow(),
        ],
      ),
    ),
  );
}
```

### 2.2 数量步进器（quantity_fields.dart:21-81）

现状数量是 TextFormField 手输，与单位选择器同行（`_buildQuantitySection` L21-81：数量 flex 3 + 单位 flex 2）。改步进器 + 可点数字手输，保留 `_quantityController` 与保存链路。

**位置（二次点检修订）**：不放标题行右侧——名称列仅约 152dp（见 2.1），步进器（两钮+数字约 128dp）塞进去名称只剩 20dp。放名片头卡底部整行（面包屑下方）：「数量」标签 + 步进器 + 单位选择器（Expanded）。数量价格卡内删 `_buildQuantitySection()` 调用（summary_sections.dart:374-375），只留三元行/计数方式/低库存/价格/使用+1。`_buildQuantitySection` 改名 `_buildQuantityStepperRow` 并在 summary mixin 抽象区声明（替换 L24 的 `_buildQuantitySection();` 声明），由 `_buildHeaderCard` 调用。

```dart
// quantity_fields.dart：DetailQuantityFields mixin 内，替换 _buildQuantitySection。

/// 数量校验（原 TextFormField validator L37-54 原样迁出）。
/// 步进器无 FormField，保存前由 _saveChanges 显式调用（见下）。
String? _quantityError() {
  final value = _quantityController.text;
  if (value.isEmpty) return '请输入数量';
  final qty = int.tryParse(value);
  if (qty == null || qty <= 0) return '请输入有效的数量';
  if (widget.isSplit) {
    final maxQuantity = widget.item.quantity - 1;
    if (qty >= widget.item.quantity) {
      return '拆分数量必须小于原数量（${widget.item.quantity}）';
    }
    if (qty > maxQuantity) return '拆分数量不能超过$maxQuantity';
  }
  return null;
}

/// 数量变更后重算总价（原 onChanged L55-71 抽出，含防重入 guard 与 setState）。
void _onQuantityChanged(String value) {
  if (_isCalculating) return;
  _isCalculating = true;
  setState(() {
    final price = double.tryParse(_priceController.text);
    final quantity = int.tryParse(value) ?? 0;
    if (price != null && quantity > 0) {
      _totalPriceController.text = (price * quantity).toStringAsFixed(2);
    } else {
      _totalPriceController.clear();
    }
  });
  _isCalculating = false;
}

Widget _buildQuantityStepperRow() {
  final canEdit = context.watch<HouseProvider>().canEdit;
  final isSerial = _trackingMode == 'serial';
  final maxQty = widget.isSplit ? widget.item.quantity - 1 : null;
  // 复制/拆分初始数量为 1（item_detail_page.dart:203），解析失败回落 1，
  // 不要回落 widget.item.quantity（拆分态会显示原数量、越上限）。
  final qty = int.tryParse(_quantityController.text) ?? 1;
  final enabled = canEdit && !isSerial;
  void setQty(int v) {
    if (v < 1) return; // 清零走删除/移入垃圾桶，不在步进器里清零
    if (maxQty != null && v > maxQty) return; // 拆分上限
    _quantityController.text = '$v';
    _onQuantityChanged('$v'); // 内含 setState：步进数字/三元行/总价随之刷新
  }
  return Row(
    children: [
      Text('数量',
          style: AppText.bodySmall(context).copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          )),
      const SizedBox(width: AppSpacing.md),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs, vertical: 2),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: '减少数量',
              icon: const Icon(Icons.remove_outlined, size: AppIconSize.sm),
              onPressed: (!enabled || qty <= 1) ? null : () => setQty(qty - 1),
            ),
            // 数字可点手输：弹窗复用 _quantityError 校验（拆分上限等）
            Semantics(
              button: enabled,
              label: '数量 $qty${widget.isSplit ? '，拆分上限 $maxQty' : ''}，点击输入',
              excludeSemantics: true,
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadius.pill),
                onTap: enabled ? _editQuantityDialog : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
                  child: Text('$qty',
                      style: AppText.titleMedium(context).copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()])),
                ),
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: '增加数量',
              icon: const Icon(Icons.add_outlined, size: AppIconSize.sm),
              color: Theme.of(context).colorScheme.primary,
              onPressed: (!enabled || (maxQty != null && qty >= maxQty))
                  ? null
                  : () => setQty(qty + 1),
            ),
          ],
        ),
      ),
      const SizedBox(width: AppSpacing.md),
      Expanded(child: _buildUnitSelector()),
    ],
  );
}

Future<void> _editQuantityDialog() async {
  final controller = TextEditingController(text: _quantityController.text);
  String? error;
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: Text(widget.isSplit
            ? '拆分数量（最大${widget.item.quantity - 1}）'
            : '数量'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(errorText: error),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              // 临时写入再校验，失败还原，避免污染表单与脏态签名
              final backup = _quantityController.text;
              _quantityController.text = controller.text.trim();
              final err = _quantityError();
              _quantityController.text = backup;
              if (err != null) {
                setLocal(() => error = err);
              } else {
                Navigator.pop(ctx, controller.text.trim());
              }
            },
            child: const Text('确定'),
          ),
        ],
      ),
    ),
  );
  // 与 _showCustomUnitDialog（L201-226）同款：controller 不显式 dispose，
  // 避免退场动画期间 dispose 报错；量级为单次弹窗，可接受。
  if (result != null && mounted) {
    _quantityController.text = result;
    _onQuantityChanged(result);
  }
}
```

保存前校验接线（save_flow.dart:54-57）：`_saveChanges` 开头 Form 校验之后加数量校验，save mixin 抽象区补声明 `String? _quantityError();`：

```dart
if (!_formKey.currentState!.validate()) return;
final qtyError = _quantityError();
if (qtyError != null) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(qtyError)));
  return;
}
```

要点：

- 逐件（serial）步进器禁用、数量恒 1，与计数方式文案（quantity_fields.dart:117-119）口径一致；切到 serial 时现有逻辑把数量置 1（L112）但不重算总价，是现状，本批不顺手改（保存时 newQuantity 强制 1，save_flow.dart:110-111）。
- 只读角色（!canEdit）步进器与数字点击全禁用（二次点检补）：现状只读靠隐藏保存按钮 + 服务端 403，步进器若可点会改 controller 触发脏态拦截、却无保存出口。单位选择器只读态仍可点是现状（`_buildUnitSelector` 无 canEdit 守卫），本批不扩大改动，验收注明。
- 步进下限 1：清零入垃圾桶是独立动作（滑动/删除），步进器不清零，避免误触触发 deleted_at 链路。拆分上限 `widget.item.quantity - 1` 三处拦截：setQty、+ 钮禁用、弹窗/保存校验。原数量为 1 时拆分上限 0、步进器显示 1 与上限矛盾，沿用现有表单行为（保存时 validator 报错「拆分数量必须小于原数量（1）」），不在步进器里改语义；拆分入口本身在列表滑动菜单，本批不加前置拦截。
- 步进是未保存改动：`_quantityController.text` 在脏态签名内（item_detail_page.dart:261），走现有 UnsavedGuard，点保存才落库；不做即时原子增减（另一套接口与撤销语义，单独排）。
- 大数量步进无上限（非拆分）：手输弹窗可填任意正整数，与现状一致；服务端上限未知，不在本批 invent。

### 2.3 档案分组 + 空字段隐藏 + 三格数值

现状分组卡已存在（归属/数量价格/补充/扩展 + 借出/保修/维护/流水/附件）。本批**不重排字段归属**（重排会动焦点顺序、校验与三态守卫，收益只是概念图对齐），只做：三格数值区新增、扩展信息空字段折叠、空隐藏口径明示。档案四组与现有卡的映射（验收按此表核对，不要按概念图另起炉灶）：

| 组 | 现有落点 | 空隐藏规则（现状/改后） |
|---|---|---|
| 基本信息 | 归属卡（位置选择器+分类行，summary L359-365）+ 补充卡（标签+备注，L445-451）+ 名片头摘要 chip | 标签/备注摘要 chip 非空才显（L214/224）；编辑字段本身常显（编辑入口不隐藏）；分类默认回落「其他」（item_detail_page.dart:210），极少出现未选，摘要 chip「未选分类」（L207）保留兜底 |
| 购买与价值 | 数量价格卡价格区（item_edit_shared buildPriceSection）+ 保修卡（summary L37-89，条件渲染） | 未估价不显示 ¥0.00（价格卡现状）；保修卡仅 customAttributes=='warranty' 且 expireDate 非空才渲染（L39），整卡不渲染即空隐藏 |
| 状态与借还 | 数量三元行（L389-443）+ 借出卡（item_detail_page.dart:462-534）+ 低库存阈值（quantity_fields L129-151） | 借出模块关时借出卡整块不渲染（L464）、三元行降两段；阈值字段常显（编辑入口），不收进补充信息——与前版草案不同，以现状为准 |
| 扩展属性 | 扩展信息卡（item_edit_shared L247-336） | 改后：有值常显、空值折叠（下） |
| 不入四组、原样保留 | 周期维护、数量流水、附件、使用+1 | 各自条件渲染不变；复制/拆分态不渲染（L370-399） |

三格数值区：名片头卡下、归属卡前，中性色无绿色徽章。数据源逐格定版（二次点检纠正：`Item` 无 `warrantyExpireDate` 字段，保修到期就是 `expireDate` + customAttributes=='warranty'，见 summary L39）：

- 价格格：总价 = `_priceController` 解析值 × `_quantityController` 解析值（随未保存编辑实时变，与三元行口径一致）；单价未填显示「未估价」，不显示 ¥0.00。格式化用 `formatCurrency`（utils/money_format.dart:22，宿主库需新增 import，见第二批总述）。
- 到期格：warranty 物品显示「过保」剩余天数文案（复用保修卡 L49-51 口径）；非 warranty 且 expireDate 非空显示 `ExpiryInfo.ofItem` 的 label（需 import expiry_semantics）；两者皆无则整格省略。
- 状态格：借出模块开时显示借出状态（active 借出件数合计 / 无借出）；模块关整格省略。数据走 `context.watch<LoanProvider>()` + `SettingsProvider.enableLoans`，与三元行（L391-399）同源，避免两处口径漂移。
- 格数随数据降格（3→2→1），不留「—」空位；只剩价格一格时整区不渲染（价格在数量价格卡已有，避免单格孤行）。复制/拆分态整区不渲染（数值指原物品）；只读态渲染。

实现放 summary mixin 新方法 `_buildStatCells()`，返回 `Widget?`（null 时调用处不占位），宿主 build 在 `_buildHeaderCard()` 与 `_buildOwnershipCard()` 之间插入；summary mixin 需读 `_priceController`，抽象区补 `TextEditingController get _priceController;`（已有 `_quantityController` L15）。

扩展信息空字段折叠（item_edit_shared.dart:247-336）：该 mixin 与录入页共用（item_form_page.dart:174/785），录入页是新建、空字段是待填项，**不能隐藏**。加参数 `buildExtendedInfoSection({bool collapseEmpty = false})`，详情页宿主包装（item_detail_page.dart:187）改传 `collapseEmpty: true`，录入页默认 false 不动。折叠实现（L326-327 字段列表处）：

```dart
// attributes 已加载（L286）后：
final filled = <models.Attribute>[];
final empty = <models.Attribute>[];
for (final attr in attributes) {
  final v = (customAttributes[attr.id] ?? '').trim();
  // 必填空字段不折叠（虽无保存校验强制，藏起来会误导为已填完）
  if (!collapseEmpty || v.isNotEmpty || attr.required) {
    filled.add(attr);
  } else {
    empty.add(attr);
  }
}
// 卡内 children 改为：
...filled.map((attr) => buildAttributeField(attr)),
if (empty.isNotEmpty)
  ExpansionTile(
    tilePadding: EdgeInsets.zero,
    childrenPadding: EdgeInsets.zero,
    title: Text('补充信息（${empty.length} 项未填）',
        style: AppText.bodyMedium(context)),
    children: empty.map((attr) => buildAttributeField(attr)).toList(),
  ),
```

`models.Attribute.required` 字段存在（models.dart Attribute 定义，item_card.dart:50 构造在用）；`AppText` item_edit_shared 已 import。注意分区随 build 重算：文本字段 onChanged 只写 customAttributes 不 setState（item_edit_shared L378 等），输入中不会跳区；日期/单选/多选 onChanged 带 setState（L400/438/479 附近），选完值字段会从折叠区移到常显区、ExpansionTile 可能收起——可接受，但验收须点一遍日期字段确认不丢值、不崩。全部字段为空时 filled 为空、只剩折叠条，卡片仍渲染（标题+折叠条），不要整卡隐藏（否则用户找不到补充入口）。

### 2.4 附件横条（item_documents_section.dart:420-525）

现状纵向 ListTile + Divider，上限 3（`_docs.length >= 3` 拦截在 `_pickAndUpload` L163）。改横向缩略图条，只换成功态列表（L480-519 的 else 分支）；加载/错误/空态三分支（L445-479）、待上传行（L444）、头部「添加」按钮（L435-441）原样保留。**不加横条内添加 tile**（二次点检定版）：头部添加按钮已覆盖空态与未满态，再加 tile 是重复入口且空态分支根本走不到横条；添加按钮的显隐条件（canEdit && !_busy && _pending==null）不变，满 3 个时点添加走现有 toast「每件物品最多 3 个附件」。

图片附件无现成缩略图 URL（附件模型只有 mime/sizeLabel/shownName，预览走 `_view` 下载后分享 L395-418），tile 统一用类型图标（复用 `_docIcon` L288-292，守卫 doc_upload_state_test.dart:17 断言 `_docIcon(doc.mime)` 字符串，保留调用写法）；服务端附件图片端点单独排，不在本批。

```dart
// 替换 L480-519 的 else 分支：
else ...[
  const SizedBox(height: AppSpacing.xs),
  SizedBox(
    height: 104, // 72 图块 + 4 间距 + 名称行 + 大小行（1.3× 时名称省略不撑高）
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: _docs.length,
      separatorBuilder: (_, __) => const SizedBox(width: AppSpacing.sm),
      itemBuilder: (context, i) => _docTile(_docs[i], cs),
    ),
  ),
],
```

```dart
// _ItemDocumentsSectionState 内新增（cs 由 build 传入，与现有分支同口径）：
Widget _docTile(ItemDocument doc, ColorScheme cs) {
  return SizedBox(
    width: 72,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Stack(
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(AppRadius.md),
              onTap: _busy ? null : () => _view(doc),
              child: Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Icon(_docIcon(doc.mime),
                    size: AppIconSize.section, color: cs.primary),
              ),
            ),
            Positioned(
              right: 0,
              top: 0,
              child: widget.canEdit
                  ? PopupMenuButton<String>(
                      // 操作进行中禁用菜单，避免并发触发查看/删除（原 L493-494）
                      enabled: !_busy,
                      tooltip: '附件操作',
                      padding: EdgeInsets.zero,
                      icon: Icon(Icons.more_vert_outlined,
                          size: AppIconSize.sm, color: cs.onSurfaceVariant),
                      onSelected: (action) {
                        if (action == 'view') _view(doc);
                        if (action == 'rename') _rename(doc);
                        if (action == 'replace') _replace(doc);
                        if (action == 'delete') _delete(doc);
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'view', child: Text('分享')),
                        PopupMenuItem(value: 'rename', child: Text('重命名')),
                        PopupMenuItem(value: 'replace', child: Text('替换文件')),
                        PopupMenuItem(value: 'delete', child: Text('删除')),
                      ],
                    )
                  : IconButton(
                      icon: Icon(Icons.ios_share_outlined,
                          size: AppIconSize.sm, color: cs.onSurfaceVariant),
                      tooltip: '分享',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: _busy ? null : () => _view(doc),
                    ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        Tooltip(
          message: doc.shownName,
          child: Text(doc.shownName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.bodySmall(context)),
        ),
        Text(doc.sizeLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.bodySmall(context)
                .copyWith(color: cs.onSurfaceVariant)),
      ],
    ),
  );
}
```

符号核对：`ItemDocument`（models 已 import L7）、`AppRadius/AppSpacing`（app_spacing L8）、`AppText`（L9）、`AppIconSize`（L14，section=32、sm=18）均已 import，无新 import。原副标题「sizeLabel · mime」中的 mime 不再显示（图标已表类型，Tooltip 给全名）；若验收认为 mime 必须可见，把大小行改 `'${doc.sizeLabel} · ${doc.mime}'`，宽度 72 下省略号兜底。

状态分支保留清单：只读态分享 IconButton（上段）、忙碌态菜单 enabled:!_busy 且 tile onTap 禁用、待上传行与头部添加按钮互斥条件不变。Divider 删除两处：成功列表 L517 随横条消失，待上传行 L334 一并删（`_buildPendingRow` 的 Column 改只回 ListTile）；借出行 Divider（item_detail_page.dart:482）保留，见 §0。横条在垂直 ListView 内嵌横向 ListView，高度固定 104 无嵌套滚动冲突；1.3× 大字体下名称/大小行省略、图块不变，验收截一图确认不溢出（溢出则 height 改 112）。

### 2.5 底部常驻操作栏（item_detail_page.dart:400-414 + save_flow.dart:27-52）

现状：底部只有保存按钮（`_buildSubmitButton`，save_flow.dart:27-52，文案按复制/拆分/保存三态），移动按钮组在列表底部（L400-409，含回收站「恢复到原位置」条件按钮），删除/模板在 AppBar（L313-324），借出入口在借出卡内（L487-505）。

**主按钮定版：恒为保存，不做动态切换**（二次点检定版，与 impl/00 V2-2「单主按钮动态」冲突，须同步 00）。理由：脏态 `hasUnsavedChanges`（unsaved_guard.dart:61-70，签名比对）在 build 时求值，但 controller 输入不触发页面 setState（名称/备注等字段无 onChanged setState），文案会滞后到下一次无关重建；做对需给 7 个 controller（name/quantity/unit/price/totalPrice/note/lowStock）加 listener 触发 setState 并在 dispose 移除（且 `_totalPriceController` 现状未 dispose，item_detail_page.dart:283-291，顺手补），收益只是按钮文案，风险是整页高频重建。借出/归还留在借出卡 + 更多菜单，不抢主按钮。

组装代码放宿主 State（item_detail_page.dart，build 之后新增 `_buildBottomBar`），这样各 mixin 方法（`_saveChanges` save_flow:54、`_moveToSpace`/`_moveToOtherHouse`/`_restoreToOriginal` move_actions:89/114/26、`_saveAsTemplate`/`_showDeleteDialog` save_flow:278/311）全部可见，无需跨 mixin 抽象声明。`bottomNavigationBar: canEdit ? _buildBottomBar() : null`（替换 L414）。

```dart
Widget _buildBottomBar() {
  // 复制/拆分态：只留主按钮，与现状守卫一致（移动/更多作用于原物品，禁止出现）
  if (widget.isCopy || widget.isSplit) return _buildSubmitButton();
  final loansEnabled = context.watch<SettingsProvider>().enableLoans;
  final hasActiveLoan = loansEnabled &&
      context
          .watch<LoanProvider>()
          .loans
          .any((l) => l.itemId == widget.item.id && l.isActive);
  return SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.md),
      child: Row(
        children: [
          Expanded(
            child: FilledButton.icon(
              onPressed: _saveChanges,
              icon: const Icon(Icons.save_outlined),
              label: const Text('保存修改'),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          OutlinedButton.icon(
            onPressed: () => _moveToSpace(context),
            icon: const Icon(Icons.drive_file_move_outlined),
            label: const Text('移动'),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: '更多',
            onSelected: (action) {
              switch (action) {
                case 'restore':
                  _restoreToOriginal(context);
                case 'loan':
                  _openLoanEntry();
                case 'template':
                  _saveAsTemplate(context);
                case 'moveHouse':
                  _moveToOtherHouse(context);
                case 'delete':
                  _showDeleteDialog(context);
              }
            },
            itemBuilder: (_) => [
              if (_isInRecycleWithOriginal)
                const PopupMenuItem(value: 'restore', child: Text('恢复到原位置')),
              if (loansEnabled)
                PopupMenuItem(
                  value: 'loan',
                  child: Text(hasActiveLoan ? '查看借出' : '借出'),
                ),
              const PopupMenuItem(value: 'template', child: Text('另存为模板')),
              const PopupMenuItem(value: 'moveHouse', child: Text('移动到其他家庭')),
              const PopupMenuItem(value: 'delete', child: Text('删除物品')),
            ],
          ),
        ],
      ),
    ),
  );
}

/// 更多菜单借出入口：无 active 借出走新建（复刻借出卡 L491-505 逻辑），
/// 有 active 走借出列表（与三元行借出件数点击同目标，summary L418-421）。
Future<void> _openLoanEntry() async {
  final house = context.read<HouseProvider>().currentHouse;
  if (house == null) return;
  final hasActiveLoan = context
      .read<LoanProvider>()
      .loans
      .any((l) => l.itemId == widget.item.id && l.isActive);
  if (hasActiveLoan) {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const LoanListPage()),
    );
    return;
  }
  final created = await showLoanCreateSheet(context,
      houseId: house.id, preselectedItem: widget.item);
  if (created != null && mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已借出「${created.itemName ?? widget.item.name}」')),
    );
  }
}
```

符号核对：`showLoanCreateSheet`/`LoanListPage` 已 import（item_detail_page.dart:25/27），`_isInRecycleWithOriginal` 宿主 getter（L562-568），Settings/Loan/House provider 已 import。`_buildSubmitButton` 只剩复制/拆分态用，其文案三态逻辑保留不动。

裁决与约束：

- **复制/拆分不进更多菜单**（与前版草案不同）：入口已在列表滑动菜单（home/space slide actions 与统计页），详情内再加会以未保存编辑的旧 `widget.item` 为源、且脏态去向不清。菜单只收现有详情动作：恢复（条件）/借出（模块开时）/模板/跨家庭/删除。
- AppBar 收敛：删模板与删除 IconButton（L313-324），只留返回 + 二维码（L307-311）；复制/拆分态 AppBar 本就无 actions，不变。删除二次确认 `_showDeleteDialog` 不动（回收站内文案自动变「彻底删除」）。
- 列表底部移动按钮组整组删除（L400-409），恢复按钮迁入更多菜单（上段），不要漏——漏了回收站物品失去恢复入口。`_buildMoveButton/_buildMoveToOtherHouseButton/_buildRestoreToOriginalButton`（move_actions.dart:55/72/9）改后无调用方，删除三个 builder，保留动作方法。
- 列表底部留白 `SizedBox(height: 100)`（L410）改 `AppSpacing.lg`：bottomNavigationBar 已预留高度，100 是旧单按钮时代的冗余。
- 只读角色：bottomNavigationBar 为 null（现状），只读横幅保留；移动/删除/模板在只读态本就隐藏（canEdit 守卫），迁菜单后仍隐藏，不新增只读入口。借出卡只读态显示记录/「当前无借出」不变。
- 移动是即时落库（`_moveToSpace` 直接 moveItem，move_actions.dart:89-112），且改 `_selectedSpaceId` 后脏态签名变化、离开会弹未保存确认——是现状行为，底栏让它更显眼但不改语义；验收时移动后直接返回，确认弹窗出现与改前一致（若要修，另案：移动成功后 captureUnsavedBaseline 需同时处理其他未保存字段，不能简单清脏）。
- 360dp 宽：主按钮 Expanded + 移动按钮 + 更多图标，1.3× 下「保存修改/移动」不裁切，验收截一图。

### 2.6 大图头（可选，第三批）

现状 128×192 竖版封面在名片头左侧（cover.dart:15-80，圆角写死 12 即 AppRadius.md、右下编辑角标、Hero 超椭圆 shuttle）。概念图是全宽大图 + 浮动圆钮。改动面大（Hero 飞行、编辑角标、名称行布局全动），且真实照片多为竖拍/随手拍，全宽 4:3 裁切可能切主体。**建议先不做**；本批仅把写死 12 换 `AppRadius.md` 常量（cover.dart:18），封面本体 ClipRRect 与 Hero shuttle 的 ClipRSuperellipse 曲线族不一致是现状，飞行时角部微差，验收 Hero 一遍，无感则不动。待真机看真实照片分布再定大图头。

### 第二批操作顺序

1. 宿主库新增三个 import + 名片头卡改 Column（面包屑整行 + 灰字元数据行），同步 brand 守卫 D3 断言。
2. 步进器行进名片头卡底（抽 `_onQuantityChanged`/`_quantityError`、弹窗手输、serial/只读禁用、保存前校验接线），数量价格卡删数量行。
3. 三格数值区。
4. 扩展信息空字段折叠（参数化，录入页不受影响）。
5. 附件横条。
6. 底部操作栏 + AppBar 收敛 + 删列表底部按钮组（恢复入口迁菜单）。
7. Golden + 真机四态（正常/只读/复制/拆分）走查。

---

## 3. 测试与 Golden

守卫字符串断言同步清单（改后必红、逐条改，不要删守卫）：

- `brand_visual_guard_test.dart:236-241`：密度四值改 60/44、84/64。
- `brand_visual_guard_test.dart:303-306`：summary 的 `maxLines: 2,`/`Tooltip(` 断言改面包屑落点（`_buildBreadcrumbRow`/`visited.add`）。
- `status_vocabulary_test.dart:27-32`：`label: spec.semantics` 改 `label: semantics ?? spec.semantics`；`spec.label`/`spec.icon` 仍在，不动。
- `doc_upload_state_test.dart:17`：`_docIcon(doc.mime)` 保留调用写法即不红；`Text('替换文件')` 等菜单文案保留。
- `item_quantity_test.dart` 三元行守卫（summary 含 `itemQuantityTriple(` 等）：三元行不动，不红；新增步进器后可加 `_quantityError` 落点断言。
- `brand_visual_guard_test.dart:319` 空间卡 aspect 0.78 断言：breadcrumb_browser 不动，不红。

单测新增：状态圆点四分支（借出/过期/临期 today+soon/later+unknown 不渲染，含 warranty「已过保」文案）、步进器下限与 serial/只读禁用、拆分上限（setQty/弹窗/保存三处）、`_quantityError` 五分支（空/非数/0/拆分越界/正常）、附件横条空/满 3/只读/忙碌四态、面包屑环路父链不死循环（造环数据）与复制态不可点、扩展折叠（全空只剩折叠条/必填空不折叠/录入页不折叠）。

Golden：`ui_golden_preview_test.dart` 现有场景只有五 Tab + home 场景矩阵（home/home_price 等），密度与圆点改动必影响 home/space/home_price 基线。详情页无现成场景，新增 detail 场景需在 golden_fixture 的假后端上 push ItemDetailPage（providers 已装配，见 _realShell），工作量独立评估；做不了就以真机截图替代并在 PR 注明，不要假装 Golden 覆盖详情。更新命令以仓内注释为准（ui_golden_preview_test.dart:13-14）：`flutter test --no-pub --tags ui_golden --update-goldens`（在 app/ 下，基线图落 docs/images/），常规门禁 `--exclude-tags ui_golden` 不变；逐张人工审 diff 后冻结。

验收命令：`flutter analyze`、`flutter test test/brand_visual_guard_test.dart test/status_vocabulary_test.dart test/item_card_display_mode_test.dart test/doc_upload_state_test.dart test/item_quantity_test.dart`，再全量 `flutter test --exclude-tags ui_golden`。

## 4. 验收清单

- [ ] 舒适档缩略图 60、紧凑 44，无图占位方形超椭圆与照片同形（列表/网格头图/统计四页缩略图）
- [ ] 列表行：标题单行（三态）、位置一行、至多一个状态圆点、数量胶囊右对齐；正常与 later 物品无任何状态标记；×9999 不溢出
- [ ] 网格：数量角标右上半透明（选择模式隐藏）、借出胶囊/过期圆点左上互斥、非价格文字 ≤2 行、价格模式 aspect 0.78 且紧凑档图片区 ≥40dp、home 搜索态 meta 无空行、space 分类在 meta 行
- [ ] 详情头：面包屑整行逐段可点（脏态先确认、复制/拆分不可点、环路数据不死循环）、灰字元数据行（复制/拆分不显）、步进器整行（serial/只读禁用、不清零、拆分上限三处拦截、弹窗校验、保存前校验）
- [ ] 三格数值降格正确（未估价/无到期/借出模块关各省一格，只剩一格整区不显，复制/拆分不显）
- [ ] 扩展信息空字段折叠（全空只剩折叠条、必填空不折叠、日期字段选值不丢、录入页全量不变）
- [ ] 附件横条：满 3/只读分享/忙碌禁用/待上传行/空态添加入口齐全，mime 取舍已定
- [ ] 底部三键且删除在更多菜单；恢复到原位置在菜单（回收站物品）；AppBar 只剩返回+二维码；复制/拆分只留主按钮；只读无底栏
- [ ] 只读/复制/拆分三态守卫与改前一致；保存链路、脏态确认不变（移动后返回弹窗与改前一致）
- [ ] 深色一遍、大字体 1.3× 胶囊/步进器/附件横条不裁切、360dp 宽标题可读、Hero 飞行无角部跳变

## 5. 回退

两批独立提交：第一批 revert 只影响卡片呈现与密度数值（守卫断言同步 revert；metaText 迁移与 aspect 条件式须与 item_card 改动同批 revert，单 revert 一边会出现分类丢失/空行）。第二批每步独立提交：面包屑/步进器/三格/折叠/附件/底栏互不依赖（步进器与名片头 Column 结构同批，revert 时一起）；步进器 revert 回 TextFormField 须同时 revert 保存前 `_quantityError` 接线，避免双重校验。数据与保存逻辑未动，无迁移风险。

## 6. 本批不做

大图头全宽化、步进即时落库、状态色新增、低库存进列表行、默认密度档切换（试真实数据后再定）、附件图片缩略图端点、录入人姓名映射、主按钮动态文案（与 impl/00 冲突已标注，待 00 同步）、价格模式网格 aspect 下调（验收不达标再议）。
