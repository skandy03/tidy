# 首页重构实施文档 · 第二、三批：布局重排与工具条合并

> 基线：HEAD `e10c503`（v1.15.4+127）。前置：第一批（today_summary 条件胶囊 + 搜索去描边）已合并。
> 本文档只写操作，不改代码。所有行号为基线行号，第一批合并后以函数名为准重新定位。
> 涉及文件只有两个：`app/lib/pages/home/home_tab.dart`（814 行）与
> `app/lib/pages/home/home_sections/search_filter.dart`（part of home_tab，同一 library，
> mixin `HomeSearchFilter`）。数据层、provider、筛选逻辑零改动。

---

## 0. 现状摘录（改前先对一遍）

### 0.1 组装段 home_tab.dart:285-330（约）

```dart
child: NestedScrollView(
  headerSliverBuilder: (context, innerBoxIsScrolled) => [
    SliverToBoxAdapter(
      child: _buildTodaySummary(context, currentHouse.id),   // outer：随滚动收起
    ),
  ],
  body: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      if (!_isSelectionMode)
        Padding( /* 标题行：我的收纳 + _buildNotificationButton + _buildHouseSelector */ ),
      _buildSearchBar(context),
      const SizedBox(height: AppSpacing.sm),
      _buildFilterPanel(context),          // 折叠头 + 已选行 + 展开的分类/标签行
      _buildSortAndPropertyBar(context),   // 物品列表 + 模式/排序/布局
      Expanded(child: _buildItemList(context)),
    ],
  ),
),
```

要点：inner body 是普通 Column 不是滚动体，标题/搜索/筛选/工具条全部常驻钉住，
只有 `_buildItemList` 内部的 Grid/ListView 在滚；outer header 的 today summary
靠 NestedScrollView 与内层列表的滚动协调收起。

### 0.2 多选分支 home_tab.dart build() 内

```dart
return PopScope(
  canPop: !_isSelectionMode,
  onPopInvokedWithResult: (bool didPop, Object? result) {
    if (!didPop && _isSelectionMode) _toggleSelectionMode();
  },
  child: Scaffold(
    appBar: _isSelectionMode ? AppBar( /* 关闭/已选择 N 个物品/全选/移动/移到其他家庭/删除/更多 */ ) : null,
    body: SafeArea(child: NestedScrollView(...)),
  ),
);
```

多选顶栏是 Scaffold.appBar，与 body 组装完全解耦；标题行靠
`if (!_isSelectionMode)` 自行隐藏。**第二、三批不碰这一段**，只保证重排后
标题行隐藏逻辑原样保留。

### 0.3 筛选面板 search_filter.dart `_buildFilterPanel`

结构（Consumer3<CategoryProvider, TagProvider, ItemProvider>）：

1. `activeCount > 0` 时的已选条件行：Wrap 里 `_activeFilterChip('分类：X', …)`、
   `_activeFilterChip('标签：Y', …)`、「清除全部」InkWell（`_clearAllFilters`）。
2. 折叠头 InkWell：filter 图标 +「筛选/筛选 · 已选 N 项」+ Spacer +「展开/收起」
   + expand 图标，onTap 翻 `_filterPanelExpanded`（mixin 字段，默认 false）。
3. 展开时 `_buildCategoryFilter(context)`（48dp 横滑行，全部 + 各分类
   AppFilterChip，单选 toggle）与 tags 非空时 `_buildTagFilter(context)`（同构）。

筛选状态全在 ItemProvider：`selectedCategory` / `selectedTag`（String?，单选），
写入 `setSelectedCategory(String?)` / `setSelectedTag(String?)`
（item_provider.dart:348-356），过滤判定 233-234 行。**抽屉化只搬 UI，
这四个 API 原样复用，结果天然一致。**

### 0.4 排序工具条 home_tab.dart `_buildSortAndPropertyBar`

```dart
Widget _buildSortAndPropertyBar(BuildContext context) {
  return Consumer<ItemProvider>(
    builder: (context, itemProvider, _) {
      return Container(
        padding: const EdgeInsets.only(left: AppSpacing.lg, right: AppSpacing.lg,
            top: AppSpacing.sm, bottom: AppSpacing.xs),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('物品列表', style: AppText.titleMedium(context).copyWith(fontWeight: FontWeight.w600)),
            Row(children: [
              _buildModeButton(context, itemProvider),   // tune 图标 PopupMenu：默认/过期/价格
              _buildSortButton(context, itemProvider),   // sort 图标 PopupMenu：四种排序
              const ListLayoutToggle(),                  // 网格/列表
            ]),
          ],
        ),
      );
    },
  );
}
```

### 0.5 现有底部抽屉用法（照抄这个形态）

`widgets/space_target_selector.dart:30-42` 是全仓标准形：

```dart
return await showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
  ),
  builder: (context) => _SpaceTargetSelectorSheet(...),
);
```

筛选抽屉照此 `isScrollControlled: true`，但 **shape 不显式写**：
bottomSheetTheme 已存在（app_theme.dart:167-178，顶圆角 AppRadius.lg=16），
显式写 20 会与主题 16、space_target_selector 的 20 三处不一致。定版删 shape 走主题 16。

---

## 1. 第二批：NestedScrollView 顺序重排

### 1.1 目标顺序

```
outer header（随滚动收起）：标题行（我的收纳 + 铃铛 + 房子选择器）
                          条件状态胶囊行（标题下方，见 1.3）
inner body 钉住区：        搜索栏
                          工具条一行（第三批合并后）
                          已选条件行（有已选才占高，第三批）
                          Expanded 物品列表
```

相对现状的净变化：标题行从 inner 钉住区移到 outer header 收起区，
钉住区少一行（约 48-56dp），列表可视区变大；today summary 已在
第一批变成胶囊行，其位置在第二批一并定版（见 1.3）。

### 1.2 改法：只动组装段

把标题行 Padding 块从 inner Column 剪切到 headerSliverBuilder，
与 today summary 并列两个 SliverToBoxAdapter：

```dart
child: NestedScrollView(
  headerSliverBuilder: (context, innerBoxIsScrolled) => [
    if (!_isSelectionMode)
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, 0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text('我的收纳',
                  style: AppText.headlineMedium(context)
                      .copyWith(fontWeight: FontWeight.w600)),
              Row(children: <Widget>[
                _buildNotificationButton(context),
                const SizedBox(width: AppSpacing.sm),
                _buildHouseSelector(context, houseProvider, currentHouse),
              ]),
            ],
          ),
        ),
      ),
    SliverToBoxAdapter(
      child: _buildTodaySummary(context, currentHouse.id),
    ),
  ],
  body: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      _buildSearchBar(context),
      const SizedBox(height: AppSpacing.sm),
      _buildFilterPanel(context),        // 第三批替换，见 §2
      _buildSortAndPropertyBar(context), // 第三批替换，见 §2
      Expanded(child: _buildItemList(context)),
    ],
  ),
),
```

注意三件事：

1. **SafeArea 位置不变**：现状 SafeArea 包住整个 NestedScrollView，
   标题行移入 outer 后仍在 SafeArea 内，状态栏间距不丢。不要把
   SafeArea 挪进 header。
2. **多选模式**：标题行原 `if (!_isSelectionMode)` 条件原样带到
   sliver 列表里（上例已带）。多选时 outer header 只剩 today summary，
   appBar 顶栏照常出现，两者不冲突。若希望多选时胶囊行也隐藏，
   给第二个 SliverToBoxAdapter 同样加 `if (!_isSelectionMode)`——
   建议加：多选时注意力在批量操作，状态胶囊是噪声。加与不加各测一遍再定。
3. **收起行为**：outer header 两个 sliver 都会随内层列表上滚而收起，
   回滚到顶恢复。NestedScrollView 默认协调，不需要
   `floatHeaderSlivers`（开了会让标题行半路浮回，与搜索钉住区打架，
   不要开）。

### 1.3 胶囊行位置取舍（二选一，写死一种）

- **A（推荐）**：胶囊行留在 outer header（即现状 today summary 位置，
  标题行下方），随滚收起。理由：胶囊是「进门先看一眼」的提醒，
  不是操作控件；收起后给列表让高。
- B：胶囊行移入 inner 钉住区、搜索下方常驻。代价：钉住区多占
  约 40dp，且与工具条/已选行三行叠钉，回到「固定头太高」的老问题。

选 A 则第二批对胶囊行零改动（第一批原地换内容即可）。

### 1.4 第二批验收

- [ ] 冷启动首屏：标题 → 胶囊 → 搜索 → 筛选/工具条 → 列表（重排后目标顺序；现状为胶囊在标题上方）
- [ ] 上滚：标题+胶囊收起，搜索及以下钉住，列表可视件数比改前多
- [ ] 回滚到顶：标题+胶囊完整恢复，无跳动、无半截
- [ ] 长按进多选：appBar 顶栏出现，标题行消失，返回键退出多选
      （PopScope 行为不变）
- [ ] 切家庭：房子选择器、铃铛角标在新位置功能不变
- [ ] 搜索聚焦：历史面板（_buildSearchHistory）展开不被钉住区裁切

---

## 2. 第三批：工具条合并 + 筛选抽屉 + 已选条件行

### 2.1 目标形态

现状三行（筛选折叠头一行 / 展开再加两行 / 工具条一行）合并为：

```
工具条一行： 全部物品 · N        [过滤图标+角标] [模式] [排序] [布局]
已选行（按需）：[分类：食品 ×] [标签：临期 ×] 清除全部
```

分类/标签选择进底部抽屉。`_filterPanelExpanded` 字段与折叠头删除。

### 2.2 第一步：抽屉内容复用现有两个 builder

`_buildCategoryFilter` / `_buildTagFilter` 是 48dp 横滑行，抽屉里
改成 Wrap 换行更合适，但**第一版先原样搬横滑行**，验证通路后再改
Wrap（少一个变量）。抽屉函数加在 search_filter.dart mixin 内：

```dart
Future<void> _showFilterSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    // shape 走 bottomSheetTheme（顶圆角 16），不显式写 20
    builder: (sheetContext) {
      // 抽屉是新 route，provider 在根上，Consumer 照常工作；
      // 但 StatefulBuilder 才能让 chip 选中态在抽屉内即时刷新——
      // ItemProvider notifyListeners 会重建 Consumer，其实不需要
      // StatefulBuilder，下面用 Consumer3 自带重建。
      return SafeArea(
        child: Padding(
          // 水平 0：_buildCategoryFilter/_buildTagFilter 自带 lg 水平 padding，
          // 抽屉再加 lg 会双重缩进 32 且横滑到边被裁；标题/按钮行单独 lg（见下）
          padding: const EdgeInsets.fromLTRB(
              0, AppSpacing.md, 0, AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                child: Row(
                children: [
                  Text('筛选',
                      style: AppText.titleMedium(sheetContext)
                          .copyWith(fontWeight: FontWeight.w600)),
                  const Spacer(),
                  // 清除全部：与已选行同一口径（关键词+分类+标签）
                  Consumer<ItemProvider>(
                    builder: (_, itemProvider, _) => InkWell(
                      onTap: () => _clearAllFilters(itemProvider),
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.xs, vertical: AppSpacing.xs),
                        child: Text('清除全部（含搜索词）',
                            style: AppText.bodySmall(sheetContext).copyWith(
                                color: Theme.of(sheetContext)
                                    .colorScheme.primary)),
                      ),
                    ),
                  ),
                ],
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text('分类',
                  style: AppText.bodySmall(sheetContext).copyWith(
                      color: Theme.of(sheetContext)
                          .colorScheme.onSurfaceVariant)),
              _buildCategoryFilter(sheetContext),
              Consumer<TagProvider>(
                builder: (_, tagProvider, _) =>
                    tagProvider.tags.isEmpty
                        ? const SizedBox.shrink()
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('标签',
                                  style: AppText.bodySmall(sheetContext)
                                      .copyWith(
                                          color: Theme.of(sheetContext)
                                              .colorScheme.onSurfaceVariant)),
                              _buildTagFilter(sheetContext),
                            ],
                          ),
              ),
              const SizedBox(height: AppSpacing.md),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                child: SizedBox(
                width: double.infinity,
                child: Consumer<ItemProvider>(
                  builder: (_, itemProvider, _) => FilledButton(
                    onPressed: () => Navigator.pop(sheetContext),
                    child: Text('查看 ${itemProvider.items.length} 件结果'),
                  ),
                ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
```

关键点：

- **即时生效，不做草稿态**：点 chip 直接 `setSelectedCategory`，
  列表在抽屉下实时变，「查看 N 件结果」的 N 随 Consumer 刷新。
  与现状展开面板行为一致，用户心智零迁移。不要做「确认才生效」
  的草稿副本——那要多维护一份状态且与已选行打架。
- 抽屉 context 只用于 pop 与取主题；`_buildCategoryFilter(sheetContext)`
  内部 Consumer2 从根取 provider，不依赖页面 context，安全。
- `_clearAllFilters` 会连搜索词一起清（现有口径）。抽屉里点清除全部
  后搜索框也被清——与已选行「清除全部」同义，保持一致，不要在抽屉里
  另发明只清分类标签的版本。

### 2.3 第二步：工具条合并（改 _buildSortAndPropertyBar）

左标题改计数标题（N = itemProvider.items.length，筛选+搜索后计数；无条件「全部物品 · N」、有条件「筛选结果 · N」），右侧在模式按钮前插入过滤按钮带已选角标：

```dart
Widget _buildSortAndPropertyBar(BuildContext context) {
  return Consumer<ItemProvider>(
    builder: (context, itemProvider, _) {
      final activeCount =
          (itemProvider.selectedCategory == null ? 0 : 1) +
              (itemProvider.selectedTag == null ? 0 : 1);
      return Container(
        padding: const EdgeInsets.only(
            left: AppSpacing.lg, right: AppSpacing.lg,
            top: AppSpacing.sm, bottom: AppSpacing.xs),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                // items 为筛选+搜索后计数：有条件时称筛选结果，防误导
                (activeCount > 0 || itemProvider.searchQuery.isNotEmpty)
                    ? '筛选结果 · ${itemProvider.items.length}'
                    : '全部物品 · ${itemProvider.items.length}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.titleMedium(context)
                    .copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            Row(
              children: [
                // 过滤：角标用 M3 Badge（v1.15.4 角标规格），
                // activeCount==0 时 Badge 不渲染（isLabelVisible）。
                Badge(
                  isLabelVisible: activeCount > 0,
                  label: Text('$activeCount'),
                  child: IconButton(
                    icon: const Icon(Icons.filter_list_outlined),
                    tooltip: activeCount > 0
                        ? '筛选，已选 $activeCount 项'
                        : '筛选',
                    onPressed: _isSelectionMode
                        ? null
                        : () => _showFilterSheet(context),
                  ),
                ),
                _buildModeButton(context, itemProvider),
                _buildSortButton(context, itemProvider),
                const ListLayoutToggle(),
              ],
            ),
          ],
        ),
      );
    },
  );
}
```

注意：`_buildSortAndPropertyBar` 在 home_tab.dart，`_showFilterSheet`
在 search_filter.dart mixin——同 library 同 State，直接调用，
不需要传参或回调。Badge 需确认当前 Flutter 版本可用（M3 Badge
自 Flutter 3.7 起有）；若主题层未定义 badgeTheme，先用默认，
规格（高 18/padding 6/圆角 6）等主题层批次统一，不要在此处
手写 Container 角标（通知角标手写胶囊是历史，新的用 Badge）。

### 2.4 第三步：已选条件行独立保留

`_buildFilterPanel` 拆掉折叠头与展开区，只留已选行，改名
`_buildActiveFilterRow`，组装段调用点换名：

```dart
/// 已选条件行：有已选才占高，点 chip 移除单项，清除全部同旧口径。
Widget _buildActiveFilterRow(BuildContext context) {
  return Consumer<ItemProvider>(
    builder: (context, itemProvider, _) {
      final selectedCategory = itemProvider.selectedCategory;
      final selectedTag = itemProvider.selectedTag;
      if (selectedCategory == null && selectedTag == null) {
        return const SizedBox.shrink();
      }
      final cs = Theme.of(context).colorScheme;
      return Padding(
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.xs),
        child: Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (selectedCategory != null)
              _activeFilterChip(context, '分类：$selectedCategory',
                  () => itemProvider.setSelectedCategory(null)),
            if (selectedTag != null)
              _activeFilterChip(context, '标签：$selectedTag',
                  () => itemProvider.setSelectedTag(null)),
            InkWell(
              onTap: () => _clearAllFilters(itemProvider),
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xs, vertical: AppSpacing.xs),
                child: Text('清除全部',
                    style: AppText.bodySmall(context)
                        .copyWith(color: cs.primary)),
              ),
            ),
          ],
        ),
      );
    },
  );
}
```

Consumer 从 Consumer3 降为只听 ItemProvider（分类/标签全集不再需要，
已选值就在 ItemProvider 里），重建范围更小。`_activeFilterChip` 与
`_clearAllFilters` 原样保留不改。

### 2.5 第四步：组装段定版与删旧

inner Column 最终形态：

```dart
body: Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: <Widget>[
    _buildSearchBar(context),
    const SizedBox(height: AppSpacing.sm),
    _buildSortAndPropertyBar(context),   // 合并后工具条
    _buildActiveFilterRow(context),      // 已选行（无已选零高）
    Expanded(child: _buildItemList(context)),
  ],
),
```

删除清单：`_buildFilterPanel` 整个函数、`_filterPanelExpanded` 字段。
保留清单：`_buildCategoryFilter`、`_buildTagFilter`、
`_buildCategoryChip`、`_activeFilterChip`、`_clearAllFilters`
（抽屉与已选行在用）。删完跑 analyze 确认无未引用残留。

顺序说明：工具条在已选行**上方**。已选行是工具条过滤按钮的
结果回显，贴在工具条下、列表上，眼睛从按钮落到 chip 再到列表，
路径最短；反过来已选行夹在搜索与工具条之间会把工具条推离搜索，
三行钉住区更碎。

### 2.6 操作顺序（照此提交，一步一验）

1. 加 `_showFilterSheet`（search_filter.dart），暂不接入口，
   analyze 过。
2. 改 `_buildSortAndPropertyBar`（标题计数 + 过滤按钮角标），
   此时旧折叠面板还在，两个入口并存——真机点过滤按钮验抽屉。
3. 加 `_buildActiveFilterRow`，组装段 `_buildFilterPanel` 换成它，
   删 `_buildFilterPanel` 与 `_filterPanelExpanded`，analyze 过。
4. 全量验收（§3）+ Golden 更新（§4），单独提交。

每步可独立回退（§5），不要四步攒一个大提交。

---

## 3. 风险点与对照验收

| 风险 | 说明 | 对照验收 |
|---|---|---|
| 筛选结果不一致 | UI 搬家最怕顺手改逻辑；本方案 setSelected* 调用点与参数全不变 | 改前记三组条件（分类单选/标签单选/双选+搜索词）的结果件数与首件名，改后逐组复现一致 |
| 已选不可见 | 抽屉关掉后用户忘了筛过 | 已选行常驻 + 过滤按钮角标数字，两处都验；杀进程重进，已选行仍在（状态在 provider 不持久化则按现状，不新增持久化） |
| 抽屉内 chip 不刷新 | 抽屉是新 route，怕 Consumer 不重建 | 抽屉内点分类，chip 选中态即时切换、「查看 N 件」数字即时变 |
| 清除口径漂移 | 三处清除（已选行/抽屉/空态）必须同义 | 三处各点一次，搜索词+分类+标签全清，列表恢复全量 |
| 工具条挤压 | 左标题带计数后变长，右侧四按钮 | 360dp 宽 + 大字体 1.3×：标题不溢出（必要时 Flexible+ellipsis），四按钮命中区不缩 |
| 多选顶栏冲突 | 工具条合并后多选时工具条仍在 | 长按进多选：appBar 出现，工具条/已选行照常但不干扰批量操作；过滤按钮在多选中点开抽屉不崩（或决定多选时禁用，写死一种） |
| 搜索历史面板 | 钉住区变矮后历史面板位置 | 聚焦空输入，历史面板完整展开可点 |
| 空态 B | 筛选无结果空态的「清除筛选」入口 | 筛出 0 件，空态出现且清除可恢复 |

多选时过滤按钮建议**禁用**（`onPressed: _isSelectionMode ? null : …`）：
多选集合与筛选结果耦合，筛掉已选物品会让「已选择 N 个」与可见
勾选对不上。禁用比事后解释便宜。

## 4. 测试命令

在 `app/` 目录下（命令为建议，执行前确认本机 Flutter 环境）：

```bash
flutter analyze --no-pub lib/pages/home/
flutter test --no-pub --tags ui_golden test/ui_golden_preview_test.dart
# 更新 Golden 基线（人工审 diff 后才许提交新基线）：
flutter test --no-pub --tags ui_golden --update-goldens test/ui_golden_preview_test.dart
flutter test --no-pub --exclude-tags ui_golden   # 全量，确认无连带回归
```

Golden 影响面：home 系列场景（home / home_zero / home_noloan /
home_price / empty）全部会变——标题行位置、工具条形态、筛选行消失。
审 diff 时逐张确认变化只有预期三处（标题上移、工具条合并、
折叠头消失），出现物品卡本身变化即为误伤，停下查。

注意：Golden 当前被 CI 排除（`--exclude-tags ui_golden`），
基线更新只防本地回归；进 CI 是另一批次，不要在本批顺手改 CI。

## 5. 回退

- 第二批回退：标题行 Padding 块从 headerSliverBuilder 剪回 inner
  Column 原位，一个提交 revert 即可，无状态迁移。
- 第三批按 §2.6 四步分开提交，回退粒度到步：第 3 步出问题时
  revert 第 3 步即恢复旧折叠面板（第 1、2 步的抽屉与过滤按钮
  并存无害），不必整批回滚。
- 两批均无数据格式、provider API、持久化键变更，回退不涉及
  用户数据；`_filterPanelExpanded` 本就是内存字段，删了重加无副作用。
- 发版后若真机发现钉住区异常（搜索被裁/标题半截），优先回退
  第二批保留第三批——工具条合并与布局重排相互独立。

## 点检修订（2026-12-31，对照 HEAD e10c503）

- 【修订】现状顺序写反一处：today summary 在 outer header、位于标题行**上方**（home_tab.dart:287-291 vs 295-316），冷启动首屏是胶囊→标题→搜索。§1.4 验收「标题→胶囊→搜索」是重排后目标，不是现状；第二批实际同时完成标题上移+胶囊下沉两件事，验收按目标顺序。
- 【修订】bottomSheetTheme 已存在（app_theme.dart:167-178，顶圆角 AppRadius.lg=16），非「尚未补完」。抽屉 shape 显式写 20 会与主题 16 及 space_target_selector 的 20 三处不一致：定版删显式 shape 走主题 16，或全仓统一改 20 另批；推荐前者，§0.5/§2.2 代码删 shape 参数。
- 【修订】抽屉内 `_buildCategoryFilter/_buildTagFilter` 自带 horizontal padding lg，抽屉 Padding 又 lg，chip 行双重缩进 32 且横滑到边被裁：抽屉 Padding 水平改 0、标题/按钮行单独 lg，或给 builder 加 padding 参数。实施时改一处并截图验。
- 【修订】工具条代码未含 §3 要求的两项：标题 Flexible+ellipsis、多选时过滤禁用。定版直接写进 §2.3 代码：标题包 Flexible，`onPressed: _isSelectionMode ? null : () => _showFilterSheet(context)`。
- 【修订】「全部物品 · N」N=itemProvider.items.length 是筛选+搜索+空间排除后的计数（item_provider.dart:47,230-248），有搜索词时标题仍称全部物品会误导：定版无条件时「全部物品 · N」、有任一条件时「筛选结果 · N」。抽屉「查看 N 件结果」同口径无误。
- 【补漏】抽屉清除全部连搜索词一起清，在抽屉语境易误伤：保留同口径但按钮文案改「清除全部（含搜索词）」或点击后 SnackBar 提示；二选一写死。
- 【补漏】Badge 默认规格与 v1.15.4 通知角标手写胶囊（min16/pill）不完全一致，主题无 badgeTheme；V1-1 主题批应含 badgeTheme 定版，否则两处角标长相分叉。已同步总计划。
- 【修订】§4 命令补 `--no-pub` 与 golden `--tags ui_golden`，与 01/总计划一致。
- 【核对无误】组装段、多选 appBar 解耦、筛选状态在 ItemProvider（L20-21,47,53-54,233-234,349-356）、_clearAllFilters 口径、_activeFilterChip 签名均属实。

## 点检修订二（2026-12-31）

上一轮修订已落回正文：抽屉删 shape 走主题 16、抽屉水平 padding 0 防双重缩进、清除文案含搜索词、工具条计数标题口径+Flexible+多选禁用、§4 命令补 --no-pub/--tags、目标顺序图修正。
