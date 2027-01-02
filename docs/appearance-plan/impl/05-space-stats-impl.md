# 05 空间页与统计页实施文档

> 基线：HEAD `e10c503`，v1.15.4+127（2026-12-31 核对）。只写文档，未改仓库。
> 目标概念图：`images/pages/space.webp`、`images/pages/stats.webp`、`images/space-stats.webp`（三图均存在，已核）。
> 纪律：鼠尾草绿 #3B6E5A 只做可操作/选中；正常状态无绿色徽章；warning 只做文字/图标色不做容器底；无阴影色阶分层；数值走 `AppText.statNumber`。
> 对应总计划：`00-master-implementation-plan.md` V2-3（空间拼贴）、V2-4（统计 hero 与图表）；冲突以 00 §1.2 定版为准——**趋势默认保留折线开触摸+峰值，改柱状是二选一单独提交**（本文 §3.5 已按此改口径，不再推荐柱状为默认）。
> **点检修订（2026-12-31，HEAD 仍 `e10c503`）**：修正 getItemsInSpace 签名、拼贴图尺寸约束、件数口径、hero 总数语义与空间数派生、饼图标签重叠与图例下钻、趋势 tooltip 字段。静态核对，未编译。
> **二次点检修订（2026-12-31，HEAD `e10c503` 纯文本/grep 复核，未运行代码）**：逐行纠正行号漂移（§一）；取图函数改 domain 公开纯函数并给出 Map 预计算的完整接线（§2.1，原私有函数不可单测、原代码全表扫与自家警告矛盾）；拼贴代码补齐未定义变量、件数胶囊改用现状 `itemCountText`、保留封面预览 onTap、给拖拽手柄留位、图尺寸写进代码本身（§2.2）；面包屑 ScrollController 给出 StatefulWidget 落法（§2.3，原写法在 mixin 里无处放 controller/dispose）；hero 补 onTap 总价入口与参数接线、spaceCount 定版公式（§3.1）；KPI 纠正「图标」不存在、给出 `_buildStatCard` 复用接线（§3.2）；饼图标签阈值定版、图例已带件数、二级饼图无下钻不做可点、中心总数 Stack/IgnorePointer 落法（§3.3）；趋势峰值 dotData 精确写法与 tooltip 防出界（§3.4）；柱状 tooltip 精确签名（§3.5）。明细见文末 §七。

## 一、现状证据（二次点检逐行复核）

### 空间页
- `app/lib/pages/space/space_tab.dart` 517 行：part 声明 L41-45（五分节同 library，imports 全在宿主文件，含 `remote_image.dart`/`brand_motif.dart`/`space_avatar.dart`/`models.dart`，分节文件内用 `RemoteImage`/`BrandMotif`/`Space`/`Item` 无需新增 import）；组装 L383 `_buildBreadcrumb`、L384 `_buildContainerChipBar`（定义 L203 起，顶层容器 chip，口径：`parentId==null` 且 type 非 pending/trash/recycle，L211-216）、L389-390 `_buildSpaceList`。
- `space_sections/breadcrumb_browser.dart` 323 行：`_buildBreadcrumb` L25-89（home 图标+房子名 primary w600 L52-56，chevron 分隔，逐级可点 `loadCurrentLevel(parentId:)` L71-74；中间级 `Text(space.name)` L81 **无显式 style**）；`_buildSpaceList` L91-279，特殊卡（待整理/回收站）仅顶层 `currentSpace==null` 时置顶 L107-124，网格分支 L166 起、`SliverGrid` L177、2 列、间距 12、`childAspectRatio: 0.78` L183（v1.15.4 F4-④）；列表分支 L214 起 `SliverReorderableList`。另有空态/无子空间但有物品的网格、列表两分支 L126-167，改造不触碰。
- `space_sections/space_cards.dart` 385 行：`_buildGridSpaceCard` L21-147，现状 96dp 圆形 `SpaceAvatar`（L76-85，`tier: ImageTier.medium`，有封面时 onTap 打开 `showPhotoPreview`）居中 + 名称 + 「N 个子空间 · M 个物品」双行 meta（L95-103）；件数文案 `itemCountText` L27-29：有子空间且总数≠直属时 `'$directCount ($totalCount) 个物品'`，否则 `'$directCount 个物品'`。Slidable 左滑编辑/删除 L32-59、右上拖拽手柄 `Positioned(right:4, top:4)` L108-112、DragTarget 重排 L118-146 都在此，**改造只换卡内 Column（L72-105），不动外层 Slidable/DragTarget/手柄**。`_buildReorderableSpaceCard` L224-323 列表模式 40dp 头像行（`_buildSpaceAvatar` L375-384，同样带封面预览 onTap）；`_buildSpecialSpaceCard` L325-373。
- 数据现成：`SpaceProvider.getChildSpaces(String parentId)`（space_provider.dart:238）、`getItemsInSpace(List<Item> allItems, String spaceId)`（:244，只数直属，签名含 allItems）；子树计数 `_getChildItemsCount`（space_dialogs.dart:86-94 递归，space_cards.dart:17 抽象声明）；`Item.imagePath/updatedAt/spaceId`（models.dart:276/293/261，spaceId 非空 String）；`Space.icon/imagePath/type`（models.dart:161/162/164，icon/imagePath 可空）；`RemoteImage({required imageFile, tier, fit, width, height, ...})`（widgets/remote_image.dart:45-58）；无图占位 `BrandMotif`（widgets/brand_motif.dart:15，variant 枚举 L13 jar/jarCheck，`color` 必填）与 `spaceIcon(String? iconName, String type)`（space_avatar.dart:7）；`SpaceAvatar({required imagePath, required icon, required type, size=40, tier, onTap})`（space_avatar.dart:52-69）。
- 特殊空间 type 共三类：`pending`/`trash`/`recycle`（space_provider.dart:280 `isSpecialSpace`）；统计排除口径只排 recycle/trash、pending 计入（domain/expiry_filter.dart:15），拼贴取图与之不同，见 §2.1。
- 缺口：没有「空间内物品图拼贴」，卡片认不出是哪个房间的实物；面包屑已有且可用，只需视觉收紧。

### 统计页
- `app/lib/pages/stats/stats_tab.dart` 970 行，fl_chart ^0.69.2（pubspec.yaml:44）。组装 L149-193：口径说明小字 L149-155 → `_buildOverviewCards` 调用 L157-158（定义 L268-356，2×2：总数/总价/已过期/即将过期，数值 `_buildStatCard` L469-498 内 headlineMedium 28sp，**icon 参数传入但从未渲染**）→ `_buildSecondaryIndicators` 调用 L161-162（定义 L499-587，等待估值/库存不足，手写卡非 `_buildStatCard`，数值 bodyMedium；库存不足未加载显示「…」L569-570）→ 断舍离入口 L164-181 → `_buildConsumptionCard` 调用 L183（定义 L358-467，近 30 天消耗 LineChart 高 56 L430-431，`lineTouchData: LineTouchData(enabled: false)` L439，网格/轴已关 L437-438）→ 维度 chip L185 → `_buildPieChart` 调用 L187（定义 L622-766，高 250 L688-689，扇区外置百分比标签 offset 1.15 L720，图例 Wrap L733-761 **已带件数** `'$category ($count)'`，点击扇区下钻 L694-705）→ 二级饼图 L188-191 条件渲染（定义 L789-919，高 200，centerSpaceRadius 30，**无 pieTouchData、无下钻**）。
- 总数口径：`totalItems = items.length` L91，是**物品记录数**；`items` 已经 `filterStatsItems` 排除回收站/垃圾桶、pending 计入（L72-76）。总价 `fold (price ?? 0) * quantity` L92-93；待估值 `price == null` 计数 L94-95。总价卡点击进 `TotalValueItemsPage` L286-295，等待估值进 `PendingValueItemsPage`、库存不足进 `LowStockItemsPage`、已过期/即将过期进 `ExpiredItemsPage(isExpiring:)`——hero/KPI 重排须逐一保留这五个入口。
- 口径已统一：`stats_aggregation.dart` 纯函数（饼图按 quantity 合计、标签多标签各计一次、空间维度归顶层空间名非路径）+ `excludedStatsSpaceIds/filterStatsItems`（定义在 domain/expiry_filter.dart，stats_aggregation.dart:12-13 转出）。**改造不动口径与聚合。**
- 缺口：没有 hero 大数字层级（四卡等权）；饼图标签只有百分比、名称要去图例对色；趋势图触摸禁用、无峰值标注；**当前没有柱状图**（只有消耗折线），见 §3.4/§3.5。

## 二、空间 Bento 拼贴卡

### 2.1 取图逻辑（新增 domain 公开纯函数，Map 预计算下传）

二次点检定版，替代原「放 space_cards.dart 顶部的私有函数」写法，原因三条：① `space_cards.dart` 是 part 文件，私有 `_spacePreviewItems` 无法被单测 import（§五单测无从写）；② 依赖 `SpaceProvider` 不是纯函数，单测要构造 Provider；③ 原代码每卡全表扫 allItems，与原文自家性能警告矛盾，实施者照抄即上线全表扫版。

新文件 `app/lib/domain/space_preview.dart`（与既有 domain/expiry_filter.dart 同层）：

```dart
import '../models/models.dart';

const _specialSpaceTypes = {'pending', 'trash', 'recycle'};

/// 子树内有图物品按 updatedAt 倒序取 [limit] 张（拼贴预览）。
/// 特殊空间（pending/trash/recycle）整棵子树不取图：根是特殊空间返回空，
/// 后代中的特殊节点不下钻——避免回收站/待整理物品图混进房间拼贴。
List<Item> spacePreviewItems(
  List<Space> spaces,
  List<Item> allItems,
  String spaceId, {
  int limit = 3,
}) {
  final byId = {for (final s in spaces) s.id: s};
  final root = byId[spaceId];
  if (root == null || _specialSpaceTypes.contains(root.type)) {
    return const [];
  }
  final childrenOf = <String, List<Space>>{};
  for (final s in spaces) {
    final parentId = s.parentId;
    if (parentId != null) childrenOf.putIfAbsent(parentId, () => []).add(s);
  }
  final ids = <String>{spaceId};
  void walk(String id) {
    for (final c in childrenOf[id] ?? const <Space>[]) {
      if (_specialSpaceTypes.contains(c.type)) continue;
      if (ids.add(c.id)) walk(c.id); // ids.add 防环
    }
  }
  walk(spaceId);
  final withImage = allItems
      .where((i) =>
          ids.contains(i.spaceId) &&
          i.imagePath != null &&
          i.imagePath!.isNotEmpty)
      .toList()
    ..sort((a, b) {
      final byTime = b.updatedAt.compareTo(a.updatedAt);
      return byTime != 0 ? byTime : a.id.compareTo(b.id); // 同刻稳定序
    });
  return withImage.take(limit).toList();
}

/// 一次为当前层级全部空间算好预览图，build 期每卡只查 Map。
/// 复杂度 O(空间数 × (空间 + 物品))，但只在 _buildSpaceList 调用一次；
/// 空间数十级、物品千级可接受。物品 >5000 时再优化为单遍分桶，不要先上线每卡全表扫。
Map<String, List<Item>> spacePreviewsFor(
  List<Space> spaces,
  List<Item> allItems,
  Iterable<String> spaceIds,
) {
  return {
    for (final id in spaceIds) id: spacePreviewItems(spaces, allItems, id),
  };
}
```

接线（四处，缺一不可编译）：
1. `space_tab.dart` imports 加 `import '../../domain/space_preview.dart';`（分节文件共享宿主 imports）。
2. `breadcrumb_browser.dart` `_buildSpaceList` 网格分支（L166 起）与列表分支（L214 起）开头各算一次：`final previews = spacePreviewsFor(spaceProvider.spaces, allItems, currentSpaces.map((s) => s.id));`（`allItems` 是 `_buildSpaceList` 现有参数 L92，`spaceProvider.spaces` 是当前家庭全部空间 space_provider.dart:24）。空态/无子空间分支不算。
3. `_buildGridSpaceCard` / `_buildReorderableSpaceCard` 各加参数 `List<Item> previewItems`：改 breadcrumb_browser.dart:12-13、18-19 两处抽象声明 + space_cards.dart:21、224 两处定义 + 调用点 breadcrumb_browser.dart L186-187（网格）、L226-227（列表），传 `previews[space.id] ?? const []`。
4. 注意既有 `_getChildItemsCount` 仍是每卡递归 + 每后代全表扫（space_dialogs.dart:86-94），是存量成本，本批不顺手改；拼贴 Map 化保证不新增同类成本。00 V2-3 文件清单只列 space_cards/breadcrumb，本批实际多 `domain/space_preview.dart` + `space_tab.dart` 一行 import，实施时回写 00 文件清单。

### 2.2 卡内布局替换（_buildGridSpaceCard 的 Column L72-105）
外层 Slidable/Card/InkWell/拖拽手柄原样，只替换 Padding（L70-71）内 Column。三个易漏点：① 拖拽手柄 `Positioned(right:4, top:4)` 原来悬在居中头像旁的空白角，新布局标题行顶到卡顶，名称 Expanded 会钻到手柄底下——标题行右侧留 28dp；② 32dp 头像仍保留封面预览 onTap（现状 L82-84），不能因缩小丢掉；③ 件数胶囊用现状 `itemCountText`（含直属/总数区分），**不要**只写 `$totalCount 件`，否则与点进空间看到的直属件数对不上（一次点检已警告，二次点检把代码本身改对）。

```dart
Padding(
  padding: const EdgeInsets.all(AppSpacing.md), // 12
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        // 右侧给拖拽手柄（Positioned right:4 top:4）留位，名称不钻手柄底下
        padding: const EdgeInsets.only(right: 28),
        child: Row(children: [
          SpaceAvatar(
            imagePath: space.imagePath,
            icon: space.icon,
            type: space.type,
            size: 32,
            onTap: hasImage
                ? () => showPhotoPreview(context, space.imagePath!)
                : null,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(space.name, maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.titleMedium(context))),
        ]),
      ),
      const SizedBox(height: AppSpacing.xs),
      // 件数胶囊：中性面，不用语义色底；文案沿用 itemCountText 的直属（总数）口径
      Container(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm, vertical: 2),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest
              .withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: Text(
          childCount > 0 ? '$childCount 个子空间 · $itemCountText' : itemCountText,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppText.bodySmall(context),
        ),
      ),
      const SizedBox(height: AppSpacing.sm),
      Expanded(child: _buildSpaceCollage(context, previewItems, space)),
    ],
  ),
)
```

拼贴区：3 图横排等宽、间距 6、圆角 AppRadius.md(12)；不足 3 张时剩余格占位（surfaceContainerLow 底 + spaceIcon，onSurfaceVariant 色）；0 张全占位但只显示一个居中罐体母题，避免三格空盒。`space` 参数类型用 `Space` 不要 `dynamic`（调用处 `space` 是 dynamic，传参时隐式转 Space 在运行时校验，现状 currentSpaces 元素本就是 Space，安全）。**图尺寸写进代码**：`RemoteImage` 不传 width/height 时 CachedNetworkImage 按图片固有尺寸，Row stretch 只给紧高度、宽度由 Expanded 给紧约束，但 placeholder/error 的 Container 用 width/height 字段（remote_image.dart:89-93、122-126），不传则占位塌陷——必须传 `width: double.infinity, height: double.infinity`：

```dart
Widget _buildSpaceCollage(
    BuildContext context, List<Item> previews, Space space) {
  final cs = Theme.of(context).colorScheme;
  if (previews.isEmpty) {
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Center(
        child: BrandMotif(
          variant: BrandMotifVariant.jar,
          size: 40,
          color: cs.onSurfaceVariant,
        ),
      ),
    );
  }
  return Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < 3; i++) ...[
        if (i > 0) const SizedBox(width: 6),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.md),
            child: i < previews.length
                ? RemoteImage(
                    imageFile: previews[i].imagePath,
                    tier: ImageTier.thumb,
                    fit: BoxFit.cover,
                    width: double.infinity,
                    height: double.infinity,
                  )
                : Container(
                    color: cs.surfaceContainerLow,
                    alignment: Alignment.center,
                    child: Icon(spaceIcon(space.icon, space.type),
                        color: cs.onSurfaceVariant),
                  ),
          ),
        ),
      ],
    ],
  );
}
```

数值与约束：
- 网格 `childAspectRatio` 0.78 保持（breadcrumb_browser.dart:183 空间卡网格；注意 04 文档改的是另两处物品网格，勿混），拼贴区用 Expanded 吃剩余高，不写死高度，防 360dp 与 1.3× 字号溢出。高度账（360dp 宽、gutter 16、列距 12）：卡宽 (360-32-12)/2=158，高 158/0.78≈203；内边距 24 + 标题行 32 + xs 4 + 胶囊约 22 + sm 8 ≈ 90，拼贴区约 113 高、单格宽 (158-24-12)/3≈41，竖长格 cover 裁切可接受；1.3× 字号时胶囊/标题变高、拼贴区自动变矮，不溢出但须真机看裁切。
- 列表模式 `_buildReorderableSpaceCard`（L224-323）同步：40dp 头像保留，Expanded 文本列与拖拽手柄之间加 3 张 40dp 小缩略图横排（间距 4，圆角 AppRadius.sm，`RemoteImage(width:40, height:40, tier: thumb)`，不足 3 张只显已有、无图整组不显示）。宽度账：360dp 下卡内可用约 360-32(gutter)-32(卡 padding lg×2)=296，头像 40+间距 16+缩略图组 128+间距 16+手柄约 24，文本列只剩约 72dp，名称/meta 会严重截断——**定版：屏宽 <400dp 时列表模式不显示缩略图组**（`MediaQuery.sizeOf(context).width >= 400` 才渲染），网格模式是拼贴主战场，列表窄屏保文本。拖拽手柄位置与 `ReorderableDragStartListener(index: currentSpaces.indexOf(space))`（L305-311）不变。
- 特殊卡（待整理/回收站，`_buildSpecialSpaceCard` L325-373）不做拼贴，保持图标卡，避免语义混淆；取图函数对特殊根返回空是第二道防线。
- 语义：整卡读屏 label「客厅，3 个子空间，12 (142) 个物品」。落法：给 InkWell 外包 `Semantics(button: true, label: ..., onTap: () => _navigateToSpace(context, space), child: ExcludeSemantics(child: InkWell(...)))`——只加 label 不加 onTap 会丢激活手势，只 ExcludeSemantics 不包 Semantics 会让拼贴图/胶囊逐个朗读；Slidable 编辑/删除动作在 Semantics 包裹之外，不受影响。拼贴图本身无语义（RemoteImage 无 semanticsLabel），ExcludeSemantics 一并覆盖。

### 2.3 面包屑收紧（breadcrumb_browser.dart L25-89）
现状已可点、已左对齐，只做三处：①当前级（breadcrumb 最后一项）w600 onSurface、中间级 onSurfaceVariant，中间级 `Text(space.name)` 补显式 style（现状无 style，走默认）；房子名：breadcrumb 为空时房子是当前级，保留 primary w600；breadcrumb 非空时房子降 onSurfaceVariant w600（仍可点，primary 只留给当前级，与 §纪律「primary 只做可操作/选中」一致——原文「房子名保留 primary」与当前级 w600 onSurface 并存会让两个层级同时强调，二次点检定版如上）。②每级点击热区高 ≥40：现状 vertical xs(4)+文字约 20 ≈ 28。改法是每级 InkWell child 用 `SizedBox(height: 40, child: Center(child: ...))` 并把外层 Container 的 vertical padding（L28，v1.15.4 F4-③ 刚收紧到 xs）改为 0，避免总高叠加；横向 padding 保留 xs。③长路径横滑自动滚到末尾：`_buildBreadcrumb` 是 mixin 方法，**没有 State 字段与 dispose 的落点**，原写法「ScrollController + postFrame jumpTo」照抄会每 build 新建 controller 或泄漏。定版：把面包屑抽成 `breadcrumb_browser.dart` 内的 StatefulWidget `_BreadcrumbBar({required breadcrumb, required houseName, required onHouseTap, required onSpaceTap})`（part 文件可定义 widget 类），State 内持有 ScrollController、initState 创建、dispose 释放，didUpdateWidget 比较 `breadcrumb.length` 或末项 id 变化后 `WidgetsBinding.instance.addPostFrameCallback` 里 `if (mounted && controller.hasClients) controller.jumpTo(controller.position.maxScrollExtent)`；回调把现有 `loadCurrentLevel` 调用原样传入，不改导航逻辑。`_buildBreadcrumb` 改为返回 `_BreadcrumbBar(...)`，调用点 space_tab.dart:383 不变。

## 三、统计页

### 3.1 Hero 大数字（替换 _buildOverviewCards 第一行）
总数升 hero、总价降副行；已过期/即将过期保留双卡但零计数降噪（见 §3.2）。接线定版：`_buildOverviewCards` 改签名为 `(context, totalItems, totalValue, spaceCount, expiredCount, expiringCount)`，内部第一行换 `_buildHero`、第二行保留过期双卡；调用点 L157-158 补传 spaceCount。spaceCount 在 build() 内派生（L91-95 附近），口径与空间页顶层 chip 一致（space_tab.dart:211-216）：

```dart
final spaceCount = spaceProvider.spaces
    .where((s) =>
        s.houseId == currentHouse.id &&
        s.parentId == null &&
        s.type != 'pending' &&
        s.type != 'trash' &&
        s.type != 'recycle')
    .length;
```

即「顶层非特殊空间数」（房间/顶层容器），副行文案写「共 N 个顶层空间」，不写含糊的「共 N 个空间」（数全部节点会与用户认知的房间数差很多，一次点检已警告，二次点检定版公式+文案）。hero 整卡点击进总价页（保留原总价卡入口 L286-295，原文代码无 onTap、入口会丢，二次点检补齐）；待估值件数**不进 hero 副行**（点击目标二义），只留在 §3.2 的等待估值 KPI 卡。口径说明小字（L149-155）保留在 hero 上方原位，不移动不折叠（移动无收益且动组装顺序）。

```dart
Widget _buildHero(BuildContext context, int totalItems, double totalValue,
    int spaceCount) {
  final cs = Theme.of(context).colorScheme;
  return Card(
    margin: EdgeInsets.zero,
    child: InkWell(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const TotalValueItemsPage()),
      ),
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('物品总数', style: AppText.bodySmall(context)
              .copyWith(color: cs.onSurfaceVariant)),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('$totalItems',
                style: AppText.statNumber(context,
                        base: AppText.displaySmall(context))
                    .copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(width: AppSpacing.xs),
            Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text('件', style: AppText.bodyMedium(context))),
          ]),
          const SizedBox(height: AppSpacing.xs),
          Text('共 $spaceCount 个顶层空间 · 总价值 ¥${formatMoney(totalValue)}',
              style: AppText.bodySmall(context)
                  .copyWith(color: cs.onSurfaceVariant)),
        ]),
      ),
    ),
  );
}
```

语义与口径：hero 加 `Semantics(button: true, label: '物品总数 $totalItems 件，总价值 ¥${formatMoney(totalValue)}，查看总价明细')` 包 InkWell（或用 InkWell 自带语义 + 副行可读，二选一，验收时读屏过一遍）。⚠️ `totalItems = items.length`（L91）是**物品记录数**不是 quantity 合计，hero 文案「128 件」沿用现状口径即可，不要在实施时改成 quantity 合计（与饼图按数量合计口径不同，页首说明已声明）。`displaySmall` 36sp（app_theme.dart:30-35），`statNumber(context, base:)` 签名见 app_text.dart:93-99；`formatMoney` 已 import（stats_tab.dart:17）。

### 3.2 KPI 区
现状四张次级卡分两处手写：过期双卡走 `_buildStatCard`（L469-498，headlineMedium 数值、icon 参数从未渲染——原文「零计数图标中性」无此图标，二次点检纠正）、等待估值/库存不足手写 bodyMedium 数值（L499-587）。定版接线：
1. `_buildStatCard` 数值样式改 `AppText.statNumber(context).copyWith(fontWeight: FontWeight.w600, color: color)`（statNumber 默认 base 即 headlineMedium）；icon 参数保留签名不动（删参数要改四处调用，收益为零），但不要为它新增渲染。
2. 零计数降噪在调用处传色：已过期 `color: expiredCount > 0 ? cs.error : cs.onSurfaceVariant`，即将过期 `expiringCount > 0 ? AppColors.of(context).warning : cs.onSurfaceVariant`（现状 L326、L347 无条件传 error/warning，0 件也红/黄，违反 00 §1.1「计数为 0 禁用语义色」）。库存不足现状已是 `>0 ? warning : onSurfaceVariant`（L574-576），保留；等待估值现状恒 onSurfaceVariant，保留（待估值不是风险态，不上语义色）。
3. 等待估值/库存不足两卡改走 `_buildStatCard` 统一数值层级（标题/数值/颜色传参，InkWell 路由保留 L504-512、L544-551），`_buildSecondaryIndicators` 保留为第二行容器；库存不足未加载「…」保留（L569-570），statNumber 对「…」无影响。数值从 bodyMedium 14sp 升 headlineMedium 28sp 后四卡等高，hero 36sp 仍居首层级。
4. 间距：build() 内 overview 与 secondary 之间现为 `SizedBox(height: AppSpacing.lg)`（L160），hero+双行 KPI 视为一组，改 `AppSpacing.sm` 与 overview 内部行距（L307）一致；断舍离入口保留在 KPI 下，间距 lg 不变。

### 3.3 饼图直接标注（_buildPieChart L622-766，扇区 L706-729、图例 L733-761）
现状外置百分比（1 位小数）+ 下方图例对色，**图例已带件数**（L754 `'$category ($count)'`，原文「图例带件数」是已完成项，勿重做）。改法与阈值定版（替代原文「<5% 只标百分比」的粗略阈值）：

```dart
final entries = categoryData.entries.toList();
final showNames = entries.length <= 8;
// sections map 内（entry 为 MapEntry<int, MapEntry<String, int>>）：
final pct = total > 0 ? count / total * 100 : 0.0;
final name = entry.value.key;
final label = (showNames && pct >= 8 && name.length <= 6)
    ? '$name ${pct.toStringAsFixed(1)}%'
    : '${pct.toStringAsFixed(1)}%';
```

即：扇区 >8 个、占比 <8%、名称 >6 字三者任一命中只标百分比，名称靠图例。百分比保留 1 位小数（原文改 0 位会把 4.6% 显示成 5%，与图例件数对不上）。空间维度名称是顶层空间名（aggregateBySpace 沿 parent 链上溯，stats_aggregation.dart:64-72），不是路径，长度风险主要在标签维度。标签变长后的防裁切：饼图区高 250→280、扇区 radius 80→72（选中 95→84）、`titlePositionPercentageOffset` 保持 1.15（原文 1.18 更易出卡边，二次点检改回）；二级饼图高 200→220、radius 70→64、centerSpaceRadius 30 不变，标签同规则（`showNames` 按 secondaryData 条数算）。

图例可点下钻（仅主饼图）：图例每项外包 InkWell（borderRadius pill），onTap 复用扇区点击同一赋值 `setState(() => _selectedPrimaryValue = _selectedPrimaryValue == category ? null : category)`（现状 L700），再次点击取消、二级饼图联动自动跟随（组装 L188 条件渲染）；选中态视觉：图例文字 w600 + 容器底 surfaceContainerHighest pill（与扇区 radius 放大双通道，不只靠颜色）；点击热区 minHeight 40（图例行高现状约 20，Wrap runSpacing 8→4 抵消总高增长）；Semantics(button: true, selected: isSelected, label: '$category，$count，占比 ${pct}%，点击下钻')。**二级饼图图例不可点**——二级无下钻目标（无 pieTouchData、无第三级），做可点是假 affordance，原文「主/二级同批」只适用于标签规则，不适用于图例点击，二次点检纠正。

中心总件数：`SizedBox(height: 280)` 内改 Stack：PieChart 打底 + `Positioned.fill(child: IgnorePointer(child: Center(child: Text(...))))` 叠中心（IgnorePointer 防挡扇区触摸，中心本无扇区但 Stack 顶层 Text 会吃掉点击）。文案按口径标注：分类/空间维度「数量合计\n$total」，标签维度「标签计数合计\n$total」（多标签各计一次，合计可大于物品总数，与卡顶口径提示 L680-686 一致）；样式 bodySmall onSurfaceVariant、textAlign center，须装进 centerSpaceRadius 40 的 80dp 直径内。total 是 quantity 合计，与 hero 记录数不同，文案已区分，不要写「共 $total 件」。

颜色 `_getColors`（L956-969）不动。空态两分支（items 空 L623-643、categoryData 空 L648-662）不动。

### 3.4 趋势触摸与峰值（_buildConsumptionCard L358-467，图表 L430-462）【默认方案，00 定版】
```dart
lineTouchData: LineTouchData(
  enabled: true,
  touchTooltipData: LineTouchTooltipData(
    fitInsideHorizontally: true,
    fitInsideVertically: true,
    getTooltipItems: (spots) => spots.map((s) {
      final d = data[s.spotIndex];
      final day = d.date.length >= 10 ? d.date.substring(5) : d.date;
      return LineTooltipItem(
          '$day\n消耗 ${d.consumed} 件', AppText.bodySmall(context));
    }).toList(),
  ),
),
```
（`ConsumptionDay` 字段 date/consumed/changes，stats_api.dart:4-13；date 为 YYYY-MM-DD，tooltip 显示 MM-dd。`data`/`context` 在 FutureBuilder builder 作用域内，现成。）峰值标注定版：不用「顶部小字」悬空描述——① 图上只在峰值点画 dot：`dotData: FlDotData(show: true, checkToShowDot: (spot, barData) => spot.x == peakIndex)`（`show: true` 不加 checkToShowDot 会画全部 30 个点）；② 峰值文案进卡头摘要行：现有摘要「有消耗的 N 天，日均 X 件」（L417）后追加「· 峰值 $maxDay 件（$peakDay）」。`peakIndex = data.indexWhere((d) => d.consumed == maxDay)`（并列取首日），在 maxDay 计算（L382-383）后派生；图表只在 `total > 0 && maxDay > 0` 时渲染（L428），peakIndex 在该分支内必 ≥0。高度 56→72 给 tooltip 留空间。分支保留：加载中 spinner（L362-370）、错误静默收起（L372-375，骨架三处是 V2-5 的事，本批不动）、无消耗只显文案不画图（L422）。触摸与页面纵向滚动：图表在 SingleChildScrollView 内，横向拖动看 tooltip 与纵向滚动手势由 fl_chart 触摸识别器仲裁，真机验收加一条「在趋势图上纵滑页面不卡住」。

### 3.5 柱状圆角去网格（二选一备选，非默认）
现状无柱状图。按 00 §1.2 定版，**默认做 §3.4 折线开触摸+峰值**；柱状仅在单独决策后作为独立提交替换，不与折线叠加。逐日柱语义（每天消耗几件）与折线等价，30 根柱在 360dp 卡内每根约 9dp 槽宽，width 6 可行。精确代码（原文 tooltip 只有注释占位，照抄不完整，二次点检补齐 BarTouch 签名——与 LineTouch 的 getTooltipItems 签名不同）：

```dart
BarChart(BarChartData(
  maxY: maxDay.toDouble() + 1,
  gridData: const FlGridData(show: false),
  titlesData: const FlTitlesData(show: false),
  borderData: FlBorderData(show: false),
  barTouchData: BarTouchData(
    enabled: true,
    touchTooltipData: BarTouchTooltipData(
      fitInsideHorizontally: true,
      fitInsideVertically: true,
      getTooltipItem: (group, groupIndex, rod, rodIndex) {
        final d = data[groupIndex];
        final day = d.date.length >= 10 ? d.date.substring(5) : d.date;
        return BarTooltipItem(
            '$day\n消耗 ${d.consumed} 件', AppText.bodySmall(context));
      },
    ),
  ),
  barGroups: [
    for (var i = 0; i < data.length; i++)
      BarChartGroupData(x: i, barRods: [
        BarChartRodData(
          toY: data[i].consumed.toDouble(),
          width: 6,
          color: i == peakIndex
              ? color
              : color.withValues(alpha: 0.35),
          borderRadius: const BorderRadius.vertical(
              top: Radius.circular(6)),
        ),
      ]),
  ],
))
```

峰值柱实色、其余 0.35 alpha（身份色不扩散，仍是 primary 单色阶）；0 消耗日柱高为 0 不可见，靠槽位留白表达，与折线贴底等价。生命周期进度条无真实口径不做（00 §9 不做清单一致）。

## 四、操作顺序
1. `domain/space_preview.dart` 纯函数 + 单测（子树、特殊空间排除、无图、不足 3、排序同刻稳定、防环）先行，独立提交。
2. 空间网格卡拼贴替换（含 §2.1 四处接线）+ 列表卡缩略图（≥400dp）+ 面包屑抽 StatefulWidget 三处收紧。单独提交（V2-3）。
3. 统计 hero + KPI 零降噪 + `_buildStatCard` statNumber。单独提交。
4. 饼图直接标注 + 主图例可点 + 中心总数（标签规则主/二级同批，图例点击只主图）。
5. 趋势触摸/峰值（默认，V2-4 内）；柱状替换仅在另行决策后二选一单独提交。
每步回写 00 总清单勾选与文件清单差异（第 2 步多 domain 新文件 + space_tab import）。

## 五、测试与验收
- 命令：`cd app && flutter analyze`；`flutter test test/stats_tab_regression_test.dart test/stats_all_items_scope_test.dart test/space_preview_test.dart`（新增）；Golden：`flutter test --update-goldens test/ui_golden_preview_test.dart` 后逐张审 diff 再冻结，重点 `docs/images/space_light.png`、`space_dark.png`、`stats_light.png`、`stats_dark.png` 及 a11y 1.3× 对应图（Golden 基线在 docs/images，ui_golden_preview_test.dart:204）。
- 新增单测：spacePreviewItems 子树取图/特殊根返回空/后代特殊节点不下钻/无图/不足 3/updatedAt 倒序同刻按 id/成环不死循环；hero 副行 spaceCount 口径（顶层非特殊）；KPI 零计数传色断言（源码断言或 widget test，沿 stats_tab_regression_test.dart 的源码口径断言先例）。
- 真机：360dp 与 1.3× 字号卡片不溢出、拼贴竖长格裁切可接受、标题不钻拖拽手柄；无图空间占位不刺眼；拼贴图加载不闪白（RemoteImage 占位面）；列表模式 360dp 无缩略图文本不截断、≥400dp 有缩略图；面包屑长路径自动滚到末尾且每级热区 ≥40；饼图小扇区标签不重叠不裁切、图例点击下钻/再点取消、中心总数不挡触摸；趋势 tooltip 不出界、图上纵滑不卡；深色一遍；读屏：空间卡整卡 label、hero、图例 selected 态。
- 任务式：打开空间页 3 秒认出目标房间；统计页 3 秒读出总数、总价、需关注数（与 00 §7.2 一致）。

## 六、回退
每步独立提交，整步 revert 即可；拼贴卡只换卡内 Column + 新增 domain 纯函数（无调用方时可留），回退不影响拖拽/滑动；面包屑抽 widget 的回退是整文件 revert，注意与同批拼贴接线同在 breadcrumb_browser.dart，拆提交时按 hunk 分开；统计口径与聚合未动，回退无数据风险。

## 七、二次点检修订清单（2026-12-31，HEAD e10c503，纯文本/grep，未运行代码）

行号/符号纠正：
- [x] space_cards 网格卡 L21-144→L21-147、Column L64-96→L72-105；列表卡 L224 起→L224-323、特殊卡 L326 起→L325-373。
- [x] breadcrumb 网格分支「L165 起」→L166 起（SliverGrid L177、aspect L183）；特殊卡补「仅顶层」条件 L107-124；中间级 Text 无 style 标注。
- [x] stats 组装 L150-197→L149-193；overview 定义 L269-340→L268-356；consumption L343-472→L358-467、lineTouchData L440→L439；pie L622-774→L622-766；口径小字 L156-164→L149-155；totalItems L92→L91；库存「…」L548→L569-570。
- [x] BrandMotif L13 是枚举、类在 L15；RemoteImage 构造器参数表补全；图例「带件数」已是现状（L754），非待做项。
- [x] `_buildStatCard` icon 参数从未渲染，删「图标中性」表述。

代码段可编译性/接线补全：
- [x] §2.1 私有函数不可单测、依赖 Provider 非纯函数、每卡全表扫与自家警告矛盾 → domain 公开纯函数 + Map 预计算 + 四处接线（含抽象声明与调用点行号）。
- [x] §2.2 `previewItems` 未定义（现为参数下传）；胶囊 `$totalCount 件` 与口径警告矛盾 → 改 `itemCountText`；补封面预览 onTap 保留、拖拽手柄留位 28dp、RemoteImage width/height 写进代码、占位 Container alignment center、dynamic→Space、高度账。
- [x] §2.3 ScrollController 在 mixin 无落点 → 抽 StatefulWidget `_BreadcrumbBar` 含 dispose/didUpdateWidget；热区 ≥40 与外层 padding 抵消写法；房子名 primary 降级定版。
- [x] §3.1 hero 无 onTap 会丢总价入口 → 补 InkWell；spaceCount 给定版公式+「顶层空间」文案；待估值移出 hero 副行定版；`_buildOverviewCards` 改签名接线；口径小字不移动定版。
- [x] §3.2 KPI 零降噪给调用处传色代码；次级卡改走 `_buildStatCard`；间距 lg→sm。
- [x] §3.3 标签阈值定版（>8 扇区/<8%/名称>6 字只标百分比，保留 1 位小数）；防裁切改高 280/radius 72、offset 改回 1.15；空间维度是顶层名非路径；二级饼图无下钻、图例不可点；中心总数 Stack+IgnorePointer+口径文案。
- [x] §3.4 峰值 dotData 精确写法（checkToShowDot）+ 峰值文案进摘要行；tooltip fitInside 防出界 + 日期 MM-dd；加载/错误/无消耗三分支保留说明。
- [x] §3.5 与 00 定版对齐：折线触摸为默认、柱状为备选（原文「选项 A 推荐」与 00 §1.2 冲突）；补 BarTouchTooltipData 精确签名与峰值柱配色。

遗漏分支补入：
- [x] 取图特殊空间整棵排除（根特殊返回空、后代特殊不下钻）、成环防卫、同刻排序稳定。
- [x] 列表模式缩略图 360dp 宽度账 → <400dp 不显示定版。
- [x] 整卡 Semantics 落法（button+label+onTap+ExcludeSemantics，Slidable 动作不受影响）；hero/图例语义。
- [x] 五个统计下钻入口（总价/待估值/低库存/已过期/即将过期）逐一保留清单。
- [x] Golden 命令与具体基线文件、新增测试文件名、00 文件清单差异回写提醒。

与 00 总计划一致性：
- [x] V2-3/V2-4 对应关系、00 §1.2 柱状定版、§1.1 零计数禁用语义色、§7.2 验收口径、§9 生命周期进度不做，均已对齐；唯一差异是 V2-3 实际文件多 `domain/space_preview.dart` + `space_tab.dart` import，已在 §2.1/§四标注实施时回写 00。
