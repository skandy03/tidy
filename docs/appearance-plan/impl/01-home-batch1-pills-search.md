# 首页重构实施 · 第一批：状态胶囊 + 搜索去描边

> 基线：HEAD `e10c503`，v1.15.4+127（2026-12-31 只读核对）。本文所有行号以此基线为准；开工前先 `git log -1 --oneline` 确认未漂移，漂移则按函数名定位。
> 范围冻结：只改 2 个源文件 + 1 个测试文件 + Golden 基线。不动数据层、计数口径、点击直达、五 Tab、home_tab 组装顺序（那是第二批）。
> 概念图对应：`images/pages/home.webp` 的条件状态胶囊行与无描边搜索框。

## 0. 开工前

```bash
cd tidy && git checkout -b ui/home-batch1-pills-search
cd app && flutter analyze --no-pub 2>&1 | tail -5   # 记录基线 issue 数，改完对比不新增
flutter test --no-pub --exclude-tags ui_golden test/app_colors_card_surface_test.dart
```

预期：单测全绿。若基线已红，先停下记录，不要在本批顺手修。

## 1. 改动一：today_summary 四格 → 条件胶囊

文件：`app/lib/pages/home/home_sections/today_summary.dart`（284 行，`part of '../home_tab.dart'`）

### 1.1 现状（证据）

- L50-160 `_buildTodaySummary`：Consumer3 取数，expired/expiring 走 `domain/expiry_filter`（L59-69），loanCount L76-78，待购异步 `_loadShoppingPendingCount` L22-48，FutureBuilder L80-157，`!snapshot.hasData` 返回 `SizedBox.shrink()` 防闪烁（L88）。
- L90-143 组装 `List<TodaySummaryCell>` 四格：已过期 `cs.error`、临期 `warning`（`AppColors.of(context).warning`，浅 #9A5B00 / 深 #FFB74D）、待购与借出 `cs.onSurfaceVariant`。**问题**：单项为 0 时仍渲染，已过期 0 显示红色 0。
- L145-155：`buildTodaySummaryView` + 价格模式时下方 `_buildPriceStatCards`。
- L162-206 `_buildTodayCell`：minHeight 48、卡面 `AppColors.cardSurface`、超椭圆 lg、标签 bodySmall + 计数 statNumber(titleLarge)。
- L211-270 纯函数 `buildTodaySummaryView`：全 0 折叠单行「今天没有需要处理的物品」（L217-244），否则两行 Row 四格/三格（L245-269，硬编码 cells[0..3] 下标）。
- L272-284 `TodaySummaryCell{label,count,color,onTap}`。

### 1.2 改法总览（最小侵入）

不改取数与 cells 组装（L50-143 原样），只改呈现层三处：

1. `buildTodaySummaryView`：过滤 `count>0`，Wrap 胶囊行替代两行 Row；全 0 分支原样保留。
2. `_buildTodayCell` → `_buildTodayPill`：胶囊形态。
3. 调用点 L148 换函数名。

设计契约约束（app_colors.dart L7-8）：`warning` 只做文字/图标色，容器用中性面承托；禁止新增 warningContainer。因此胶囊底色统一 `AppColors.cardSurface(context)`，语义靠 6dp 圆点 + 计数文字色表达，不用 error/warning 淡底——这与综合报告早期 alpha 淡底建议不同，以代码契约为准。

### 1.3 代码段 A：替换 buildTodaySummaryView（L209-270 整段）

```dart
/// 今日待办呈现（v1.15.5 首页重构第一批）：
/// 全 0 折叠单行；否则只渲染 count>0 的条件胶囊（归零降噪：
/// 单项 0 不占位、不显红）。抽为顶层纯函数便于单测覆盖分支。
Widget buildTodaySummaryView(
  BuildContext context,
  List<TodaySummaryCell> cells,
  Widget Function(BuildContext, TodaySummaryCell) cellBuilder,
) {
  final cs = Theme.of(context).colorScheme;
  final visible = cells.where((c) => c.count > 0).toList();
  if (visible.isEmpty) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg, AppSpacing.xs, AppSpacing.lg, AppSpacing.sm),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md, vertical: AppSpacing.sm),
        decoration: ShapeDecoration(
          color: AppColors.cardSurface(context),
          shape: AppShape.card(BorderRadius.circular(AppRadius.lg)),
        ),
        child: Row(
          children: [
            Icon(Icons.check_circle_outlined,
                size: AppIconSize.sm, color: cs.primary),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                '今天没有需要处理的物品',
                style: AppText.bodySmall(context)
                    .copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
  return Padding(
    padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg, AppSpacing.xs, AppSpacing.lg, AppSpacing.sm),
    child: Wrap(
      spacing: AppSpacing.sm,      // 8
      runSpacing: AppSpacing.sm,   // 窄屏/大字体自动换行，不裁切
      children: [for (final c in visible) cellBuilder(context, c)],
    ),
  );
}
```

### 1.4 代码段 B：替换 _buildTodayCell（L162-206 整段）

```dart
  Widget _buildTodayPill(BuildContext context, TodaySummaryCell cell) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      button: cell.onTap != null,
      label: '${cell.label} ${cell.count} 件，点击查看列表',
      child: ConstrainedBox(
        // 视觉高约 34（padding v8×2+行高约18）；Container 加 minHeight 48
        // 并内容居中，InkWell 命中区才真达 48（ConstrainedBox 只撑布局不扩命中）
        constraints: const BoxConstraints(minHeight: 48),
        child: InkWell(
          onTap: cell.onTap,
          customBorder: AppShape.pill,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md, vertical: AppSpacing.sm),
            decoration: ShapeDecoration(
              color: AppColors.cardSurface(context),
              shape: AppShape.pill,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // 6dp 状态圆点：语义色唯一载体之一（契约：warning 只做点/字色）
                Container(
                  width: 6,
                  height: 6,
                  decoration:
                      BoxDecoration(color: cell.color, shape: BoxShape.circle),
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  '${cell.label} ${cell.count}',
                  maxLines: 1,
                  style: AppText.bodySmall(context).copyWith(
                    color: cs.onSurface,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
```

注意：`AppShape.pill` 是否存在——app_shape.dart L22 有 `static RoundedSuperellipseBorder get pill`，可直接用。若 analyze 报类型不符，退回 `AppShape.card(BorderRadius.circular(AppRadius.pill))`（AppRadius.pill=999）。

### 1.5 代码段 C：调用点（L148 一行）

```dart
                buildTodaySummaryView(context, cells, _buildTodayPill),
```

文件头注释 L1-3 同步改一句：四格摘要 → 条件胶囊，注明批次。`TodaySummaryCell` 类不改。

### 1.6 状态分支核对表

| 场景 | 期望 | 由哪段保证 |
|---|---|---|
| 全 0 | 单行「今天没有需要处理的物品」 | visible.isEmpty 分支（原样） |
| 单项 0（如已过期 0、临期 2） | 只显临期胶囊，无红色 0 | where(count>0) |
| 待购异步未返回 | 整块不渲染，不闪 | L88 SizedBox.shrink 原样 |
| 关闭借出 | 最多三胶囊 | L131 if(loanEnabled) 原样 |
| 价格模式 | 胶囊行下仍出价格卡 | L149-153 原样，不互斥 |
| 大字体 1.3×/窄屏 | 胶囊换行不裁切 | Wrap runSpacing |
| house==null 待购 | 胶囊可显但 onTap null、Semantics 不报 button | L118 原样 + 代码段 B button 条件 |
| 待购 future 抛错 | 整块永久不渲染无提示（现状） | L88 !hasData 含 hasError；本批不改，验收勿误判，修另批加 hasError 分支 |

## 2. 改动二：搜索栏去描边

文件：`app/lib/pages/home/home_sections/search_filter.dart`，`_buildSearchBar` L100-194。只改 L112-128 的 Container decoration，其余（TextField、历史下拉、防抖、清除按钮）一字不动。

### 2.1 现状（L118-128）

```dart
            decoration: BoxDecoration(
              color: Theme.of(context).brightness == Brightness.light
                  ? colorScheme.surface
                  : colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(AppRadius.pill),
              border: Border.all(
                color: _searchFocus.hasFocus ? colorScheme.primary : colorScheme.outline,
                width: _searchFocus.hasFocus ? 2 : 1,
              ),
            ),
```

### 2.2 改后（整段替换）

```dart
            // v1.15.5 首页重构第一批：默认无描边，靠色阶与页面底区分；
            // 聚焦才出 1.5dp primary。底色逻辑不变（§4.4 L1 层级，
            // 浅色 surface #FAFAF7 / 深色 surfaceContainerLow #1E221E，
            // 与页面底 surfaceContainerLow/surface 恒差一阶，不会隐形）。
            decoration: BoxDecoration(
              color: Theme.of(context).brightness == Brightness.light
                  ? colorScheme.surface
                  : colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(AppRadius.pill),
              border: _searchFocus.hasFocus
                  ? Border.all(color: colorScheme.primary, width: 1.5)
                  : null,
            ),
```

要点：聚焦边从 2dp 收 1.5dp；BoxDecoration border 画在 48dp 框内侧，不改变 child 布局，聚焦出边不使文字内缩/微移，无需透明边备选。L138-144 全局 inputDecorationTheme 三件套关闭逻辑必须保留，否则双层边。

## 3. Token 数值表（本批用到的全部）

| Token | 值 | 来源 |
|---|---|---|
| AppSpacing.xs/sm/md/lg | 4/8/12/16 | app_spacing.dart L8-13 |
| AppRadius.pill / lg | 999 / 16 | app_spacing.dart L26-44（AppRadius 同文件） |
| AppIconSize.sm | 18 | app_icon_size.dart L10 |
| warning 浅/深 | #9A5B00 / #FFB74D | app_colors.dart L17-18 |
| cardSurface 浅/深 | surface #FAFAF7 / surfaceContainerLow #1E221E | app_colors.dart L36-42 |
| 胶囊圆点 / 命中高 / 内边距 | 6dp / ≥48 / h12 v8 | 本批新定，写死在代码段 B |
| 搜索聚焦边 | 1.5dp primary | 本批（原 2dp） |

不新增任何 token 文件字段；若想沉淀，把 6dp 圆点与胶囊高登记进 redesign-vision.md，不要先建常量。

## 4. 单测更新

文件：`app/test/app_colors_card_surface_test.dart` L47-105。现状三测：全 0 折叠、非零四格（含 `expect(find.text('待购 0'), findsOneWidget)`）、关借出三格（含已过期 0 存在断言）。改后语义变了，必须同步改断言，否则必红：

- 测 2 改名「非零项渲染胶囊，零项不渲染」：`待购 0` 改 `findsNothing`，其余三项 findsOneWidget 不变。
- 测 3：`已过期 0` 改 findsNothing，`待购 4` 不变。
- 新增测 4：单项非零只渲染一个胶囊（cells 仅临期 2，其余 0，断言只有「临期 2」）。
- 全 0 测不改（文案与卡面断言仍成立）。

```bash
cd app
flutter test --no-pub --exclude-tags ui_golden test/app_colors_card_surface_test.dart
```

## 5. Golden 更新

`app/test/ui_golden_preview_test.dart`：场景矩阵 L213-220（home_zero/home_noloan/home_price/home_empty）+ home 主场景 + a11y 1.3× 场景，基线图在 `docs/images/`。本批影响 home、home_noloan、home_price（胶囊行+搜索框）；a11y 场景只有 home_zero/home_empty（test L255-256），与 home_zero/home_empty 一样只受搜索框影响，无 a11y home 主场景。

```bash
cd app
flutter test --no-pub --tags ui_golden --update-goldens test/ui_golden_preview_test.dart
git diff --stat ../docs/images   # 逐张看 diff：只应变胶囊行与搜索描边
```

逐张人工审：胶囊是否只剩非零项、0 是否消失、搜索框无描边、深色底色差一阶。审完才提交基线；diff 里出现其他区域变化说明误伤，停下查。注意 CI 常规门禁 `--exclude-tags ui_golden`，Golden 不进 CI 是既有欠账，不在本批修。

## 6. 验收

```bash
cd app
flutter analyze --no-pub                    # issue 数不高于第 0 步基线
flutter test --no-pub --exclude-tags ui_golden   # 全量，记录通过数与基线对比
```

真机（REDMI K80）逐项：①有过期+临期时只显对应胶囊、点击直达列表；②全 0 单行文案；③搜索聚焦 1.5dp 绿边、失焦无边、深浅两色各一遍；④1.3× 大字体胶囊换行不裁；⑤价格模式胶囊下价格卡仍在；⑥关借出无借出胶囊。截图与概念图 home.webp 对照布局意图，不对像素。

## 7. 提交与回退

```bash
git add app/lib/pages/home/home_sections/today_summary.dart \
        app/lib/pages/home/home_sections/search_filter.dart \
        app/test/app_colors_card_surface_test.dart docs/images
git commit -m "feat(ui): 首页重构第一批 - 今日待办条件胶囊 + 搜索去描边"
```

回退：`git revert <该提交>` 即可，纯呈现层无数据迁移；Golden 基线随 revert 一并还原。若只想退搜索描边，单独 revert search_filter.dart 的 hunk（`git checkout HEAD~1 -- app/lib/pages/home/home_sections/search_filter.dart` 后重跑 Golden）。

## 8. 本批不做（防蔓延）

home_tab 组装顺序与胶囊位置下沉（第二批）、筛选工具条合并（第三批）、常用空间区、骨架屏、Golden 进 CI。发现顺手能改的，记下来进下一批，不混入本提交。

## 点检修订（2026-12-31，对照 HEAD e10c503）

- 【修订】胶囊文案顺序：临期 label 现为「$threshold 天内过期」，代码段 B 的 `'${cell.count} ${cell.label}'` 会渲染「2 7 天内过期」。改为 `'${cell.label} ${cell.count}'`（与单测 cellBuilder 同序），或先把 label 改「即将过期」再用计数前置；二选一写死，推荐前者零数据改动。语义标签同步改「${cell.label} ${cell.count} 件」。
- 【修订】`onTap==null`（house==null 待购）时 Semantics 仍报 button:true 是假按钮：`button: cell.onTap != null`，且 InkWell 无 onTap 时无水波纹属预期。
- 【修订】视觉高估算：padding vertical 8×2 + bodySmall 行高约 18 ≈ 34dp，非文中 36；命中区靠 ConstrainedBox minHeight 48 保证，但 InkWell 实际可点区只覆盖 Container 本体（约 34），ConstrainedBox 只撑布局不扩命中——要真 48 命中须给 Container `constraints: BoxConstraints(minHeight:48)` 并内容居中，或外层 Padding。实施时二选一并真机验。
- 【修订】搜索边框：BoxDecoration border 画在 48dp 框内侧，不改变 child 布局，聚焦出边不会使文字内缩/微移；删去「横向微移」与透明边备选的必要性（保留亦无害）。
- 【补漏】FutureBuilder 错误态：`!snapshot.hasData` 在 future 抛错时也成立，整块永久不渲染且无提示。现状如此本批不改，但验收加一条：断网冷启动今日区不出现属已知行为，勿误判为胶囊回归；要修另批加 hasError 分支。
- 【补漏】Golden a11y 场景只有 home_zero/home_empty（test L255-256），无 a11y home 主场景；§5 影响面删「a11y home」，a11y 两张只受搜索框影响。
- 【核对无误】行号、AppShape.pill（app_shape.dart:22-25）、token 值、单测两条必红断言、价格卡不互斥（L149-153 胶囊行下叠加）均属实。Token 表行号微差：AppSpacing L8-13、AppRadius L26-44，以函数/常量名为准。

## 点检修订二（2026-12-31）

上一轮修订已落回代码段 B（label 前置、button 条件、minHeight 48 真命中）、§2.2（边框不移布局）、§5（a11y 影响面）、状态表（future 抛错行）、token 行号。照正文实施即可，文末旧修订节仅作记录。
