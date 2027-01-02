# 09 主题层 / 状态 / 表单 代码实施

> 基线：HEAD `e10c503`，v1.15.4+127。只读核对后写，未改仓库。
> 覆盖：主题层剩余八类、A2 色板收尾、深色逐页核对、空状态分型、骨架三处、筛选抽屉、多选模式、编辑表单 AI 来源标记。
> 前置：01/02（首页胶囊、工具条抽屉）先落地，本篇与之衔接不重复。
> 【修订 2026-12-31】文末点检修订已逐项落实进正文并以【修订】标注：divider 不进 indent、listTile 不钉字号、button 紧凑例外清单、navBar 高度按现码默认 80、骨架单控制器 + provider 接入判定代码、AI 标记守卫 + 非 controller 字段清标记点、空状态 28 处调用点表、多选 alpha 改 tintSoft。文末改为落实对照表。核对方式：GitHub `call-read-tool`（get_file_contents / search_code，sha=e10c503），未 clone。

## 0. 现状总账（核对结论）

| 项 | 现状 | 证据 |
|---|---|---|
| 主题层已定义 | card / appBar / snackBar / dialog / bottomSheet / chip / input | `app/lib/theme/app_theme.dart:119-224`（全文 231 行） |
| 主题层未定义八类 | segmented / switch / listTile / divider / progress / button / FAB / navigationBar | 同文件无对应槽位。search_code 口径（文件数，非处数）：ListTile 49 文件、Divider 19、SegmentedButton 7、FAB 9（含 app_spacing 注释 1）、NavigationBar 仅 home_page 1 处真调用 |
| A2 色板 | **基本已落地**：attributeType、sectionIconGreen 已在 v1.15.4 W1 换达标值；category 已有深色双档 `categoryDark`+`categoryFor`；entryMode/modelType 死表已删 | `data_palette.dart` 全文 168 行 |
| A2 残留 | memberAvatar 6 色、ownerBadge、functionIcon 未做双底对比度标注【修订：§2 已实测补数】；attributeType 无深色双档（双底最低 3.06） | 同上；`member_avatar.dart` 首字母字色由 `onAvatarColor` 按亮度选深/白，非统一白字 |
| 空状态 | `EmptyStateView`（96dp 圆+motif+compact）**25 处调用/21 文件**，另手写空态 3 处（首页数据空、首页筛选空、image_gc 搜索空），合计 28 处【修订：§4 全表】 | `widgets/empty_state_view.dart` 140 行；`home_sections/empty_states.dart` 129 行 |
| 骨架 | **零**：无 skeleton/shimmer。且 Item/Space provider **无 isLoading 字段**（只有 HouseProvider 有），`loadedHouseId` 在 await 前就赋值，不能当「已加载」判定【修订：§5.3 补 provider 状态】 | `item_provider.dart:57-66`、`space_provider.dart:46-48`、`house_provider.dart:16,31` |
| 筛选抽屉 | 首页仍是内嵌 `_buildFilterPanel`，抽屉化在 02 第三批 | `home_sections/search_filter.dart` |
| 多选 | 批量逻辑 + 顶栏 AppBar 已有（home/space 两页）；**无底部操作栏**（原稿虚构，已删）；选中卡现为整卡 `primaryContainer` 实底【修订：§7 改 tintSoft 淡底+描边，不加包装层】 | `home_sections/batch_actions.dart` 513 行；`widgets/item_card.dart:307-345,661` |
| AI 预填 | 已有全字段快照+字段级撤销+来源 SnackBar，**缺字段级来源标记**；三路 apply 后 `_aiPrefillBefore=null`，二次预填**不会**先撤销上一次（原稿误述，已纠） | `form_sections/ai_prefill.dart:30-105,228-229,381-382,592-593`（全文 595 行） |
| 深色 | scheme 双档 pin 死、cardSurface 双档、categoryDark 双档；硬编码白/黑多为标签纸/照片浮钮（合理）；`house_members_page:550` 为邀请码 QrImageView 白底，保留 | app_theme.dart:85-113 |

结论：本篇真正的新增工作是主题八类、骨架三处、AI 字段标记；A2 与空状态是收尾核对，不是重做。

---

## 1. 主题层剩余八类（app_theme.dart）

### 1.1 原则
只补 ComponentTheme 槽位，不动 ColorScheme 冻结数值（app_theme.dart:85-102 的 pin 表）。目标是消灭「组件自带样式 vs M3 默认」双外观，不是换风格：**凡 M3 默认已与现外观一致的维度就不钉**（钉了就是全库波及面）。每类落地后 grep 该组件的显式 style 覆盖，逐处删冗余（单独提交）。

三条【修订】定版（原稿已改）：
- **divider 不设 indent/endIndent/space**：现用法以通栏为主——`Divider(height: 1)`（ai_chat、backup_transfer、item_documents、space_target_selector、loan_create_sheet 等）、`Divider(height: AppSpacing.xl/24/lg)` 分区距（ai_settings、barcode_settings、item_detail）、裸 `Divider()`（about_app_page，靠默认 space=16 撑距）。主题 indent=lg 会把所有通栏线缩进 16dp；space=1 会把裸 Divider 的间距压没。只钉 color+thickness（与 M3 默认同值，纯防 seed 漂移）。
- **listTile 不钉 title/subtitle 字号、contentPadding、shape、minVerticalPadding**：dense 行现状三态并存——显式 bodyLarge（space_target_selector:365,408,521）、显式 bodySmall（ai_provider_detail:784）、裸 Text（reminder_settings dense SwitchListTile:404-466、item_documents:306,483、home_tab 空间结果行 dense 裸 title）。主题钉 title=bodyLarge 会放大本想紧凑的裸 dense 行；钉 subtitle=bodySmall 会把全库副标题 14→12；contentPadding=lg 与默认同值但会盖掉 dense 的紧凑内距语义；shape 圆角 md 与卡面 lg 不一致且裁 ink。只钉颜色三件（icon/selected/selectedTile）。dense 行要小字号，逐处显式 `style: AppText.bodyMedium(context)`，不进主题。
- **navigationBar height=80，不用 64**：home_page.dart:159-191 的 NavigationBar 未写 height，现外观即 M3 默认 80dp（另加系统 bottom inset）。写 64 是凭空砍 16dp、图标+标签挤压。labelTextStyle 用 `base.textTheme.labelMedium`（现默认 12sp；静态 `textTheme` 只有 8 级 pin、无 labelMedium，直接写 `textTheme.labelMedium` 为 null，原稿 labelSmall 11sp 会缩字）。

### 1.2 代码：插入 `base.copyWith(...)` 内，inputDecorationTheme 之后、extensions 之前（现 L224 后）

```dart
      // v1.16 主题层八类收口：只补槽位，不动冻结色值。
      // 【修订】divider 不设 indent/space（通栏线与裸 Divider 间距勿动）；
      // listTile 不钉字号/内距/shape（dense 行三态并存，见 09 §1.1）；
      // navigationBar height=80 为现码 M3 默认实测口径，非 64。
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((s) {
            if (s.contains(WidgetState.disabled)) {
              return scheme.surfaceContainerHighest;
            }
            return s.contains(WidgetState.selected)
                ? scheme.primaryContainer
                : (isLight ? scheme.surface : scheme.surfaceContainerLow);
          }),
          foregroundColor: WidgetStateProperty.resolveWith((s) {
            if (s.contains(WidgetState.disabled)) {
              return scheme.onSurfaceVariant;
            }
            return s.contains(WidgetState.selected)
                ? scheme.onPrimaryContainer
                : scheme.onSurfaceVariant;
          }),
          side: WidgetStatePropertyAll(
              BorderSide(color: scheme.outlineVariant)),
          shape: WidgetStatePropertyAll(RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.pill))),
          textStyle: WidgetStatePropertyAll(textTheme.bodySmall
              ?.copyWith(fontWeight: FontWeight.w500)),
          visualDensity: VisualDensity.compact,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) {
          if (s.contains(WidgetState.disabled)) return scheme.outline;
          return s.contains(WidgetState.selected)
              ? scheme.onPrimary
              : scheme.outline;
        }),
        trackColor: WidgetStateProperty.resolveWith((s) {
          if (s.contains(WidgetState.disabled)) {
            return scheme.surfaceContainerHighest;
          }
          return s.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.surfaceContainerHighest;
        }),
        trackOutlineColor:
            WidgetStatePropertyAll(scheme.outlineVariant),
      ),
      // 【修订】只钉颜色：字号/内距/shape/minVerticalPadding 一律不进主题，
      // 否则 dense 行与卡内 ListTile 全库变形（证据见 09 §1.1）。
      listTileTheme: ListTileThemeData(
        iconColor: scheme.onSurfaceVariant,
        selectedColor: scheme.onPrimaryContainer,
        selectedTileColor: scheme.primaryContainer,
      ),
      // 【修订】只钉 color/thickness：indent/endIndent/space 不进主题，
      // 通栏 Divider(height:1) 与裸 Divider() 的间距保持原样。
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 1,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.surfaceContainerHighest,
        circularTrackColor: scheme.surfaceContainerHighest,
        linearMinHeight: 4,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          disabledBackgroundColor: scheme.surfaceContainerHighest,
          disabledForegroundColor: scheme.onSurfaceVariant,
          elevation: 0,
          minimumSize: const Size(64, 48),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.pill)),
          textStyle: textTheme.bodyLarge
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: scheme.primary,
          side: BorderSide(color: scheme.outlineVariant),
          minimumSize: const Size(64, 48),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.pill)),
          textStyle: textTheme.bodyLarge
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: scheme.primary,
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.pill)),
          textStyle: textTheme.bodyLarge
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        elevation: 0,
        focusElevation: 0,
        hoverElevation: 0,
        highlightElevation: 0,
        shape: AppShape.card(
            const BorderRadius.all(Radius.circular(AppRadius.lg))),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor:
            isLight ? scheme.surface : scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        // 【修订】现码未写 height = M3 默认 80；64 会砍高挤压图标+标签。
        height: 80,
        indicatorColor: scheme.primaryContainer,
        indicatorShape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.pill)),
        // 【修订】labelMedium 不在 8 级 pin 内，取 base 派生值（现默认 12sp）。
        labelTextStyle: WidgetStateProperty.resolveWith((s) =>
            base.textTheme.labelMedium?.copyWith(
                color: s.contains(WidgetState.selected)
                    ? scheme.onSurface
                    : scheme.onSurfaceVariant)),
        iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
            color: s.contains(WidgetState.selected)
                ? scheme.onPrimaryContainer
                : scheme.onSurfaceVariant)),
      ),
```

注：segmented 未选底色按 cardTheme 同口径三元式；switch/segmented 已补 disabled 分支（原稿禁用态仍显 primary 轨道，误导可点）。

### 1.3 【修订】button 紧凑例外（批 C 前置，逐处保留）

主题 minimumSize 高 48 + padding xl + bodyLarge w600 会撑高现有紧凑按钮行。局部 `visualDensity: compact` **盖不掉**主题 minimumSize，必须显式写 `minimumSize` + `tapTargetSize: shrinkWrap`（否则 padded 命中区仍把布局高撑到 48）。例外清单（search_code `VisualDensity.compact` 全量核对）：

| 处 | 现状 | 批 C 动作 |
|---|---|---|
| `item/detail_sections/usage_increment_button.dart:31`「使用+1」TextButton | 仅 compact | 补紧凑三件（下） |
| `widgets/item_edit_shared.dart:85` 标签「添加」TextButton | 仅 compact | 同上（共享 mixin，表单/详情双页生效） |
| `add/form_sections/basic_fields.dart:291` 二级分类「添加」 | 仅 compact | 同上 |
| `item/detail_sections/category_fields.dart`「添加」 | 仅 compact | 同上 |
| `add/ai_chat_page.dart:1403,1415,1427` 确认/修改/放弃三按钮一行 | compact + vertical:10 | 补 `minimumSize: Size(0,40)` + shrinkWrap，保留 vertical:10 |
| `profile/server_connection_page.dart:448,467,481,498` 三按钮一行 | compact + horizontal:4 | 补 `minimumSize: Size(0,40)` + shrinkWrap，保留 horizontal:4；注意主题 padding xl 被局部 horizontal:4 覆盖，无碍 |
| `home/shopping_list_page.dart:388` 模式切换 TextButton | compact + `Size(0,36)` + horizontal sm | 已有 minimumSize，补 shrinkWrap 使 36 真生效 |
| `widgets/batch_progress.dart` 取消按钮 | compact + `Size(64,48)` | 非例外，保持 48 |
| AppBar 内 TextButton（notification「全部清除」、family_activity「标已读」、space_edit「保存」） | 已显式 `Size(48,48)` | 与主题同值，可删冗余也可留，单独提交 |
| upgrade_guide_card / ai_vision_scan 的 compact | IconButton / Chip，非 button 主题 | 不动 |

紧凑三件套（逐处贴进现有 styleFrom）：
```dart
style: TextButton.styleFrom(
  visualDensity: VisualDensity.compact,
  minimumSize: const Size(0, 36),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
),
```
取舍写明：36dp 低于 48 命中契约，仅限行内辅助动作（添加/使用+1/模式切换），主操作与 AppBar 动作不进例外。Dialog 动作行注意：主题 minimumSize 宽 64 + bodyLarge 字号可能使双按钮文案长时溢出，批 C 逐个看 danger_confirm_dialog（已显式 `Size(0,48)`+bodyLarge，与主题一致）与其余 AlertDialog actions。

### 1.4 分批与风险
- 批 A（低风险）：divider / progress / switch / segmented——与现外观最接近，先上。segmented visualDensity compact 会降高，7 处逐个看（loan_create、loan_detail、house_members、server_settings、quantity_fields×2、barcode_settings）。
- 批 B：listTile——【修订】已降为只钉颜色，风险大降；仍逐页看 selected 态（qr_print_center CheckboxListTile、family_activity 选择行）与 iconColor 变化（原默认 onSurfaceVariant 者无变化，显式 color 者覆盖优先）。
- 批 C：button 三类 + FAB + navigationBar——先落 §1.3 紧凑例外，再上主题；FAB 由 M3 默认 primaryContainer 底变 primary 实底是**有意换装**，9 处（含 extended 4 处）逐个看；navBar height 80 为钉现值，背景色浅色 surface 与现默认（surfaceContainer）有差，五 Tab 深浅各截一图。
- 每批单独提交 + Golden 全量审 diff；`d7_visual_guard_test`、`brand_visual_guard_test` 必跑。

### 1.5 验收
```bash
cd app && flutter analyze && flutter test test/d7_visual_guard_test.dart test/brand_visual_guard_test.dart test/ui_golden_preview_test.dart
```
真机：设置页 Switch（含禁用）、统计 segmented、五 Tab（高度不变）、FAB、对话框按钮、长列表 ListTile 深浅各一遍；禁用态按钮/开关可辨；大字体 1.3× 按钮不裁切；§1.3 例外行高不变。
回退：整批 revert 单文件 app_theme.dart（紧凑例外单独提交可保留），不涉数据。

---

## 2. A2 色板收尾（data_palette.dart）

现状已达标大半（见 §0），只做收尾，不重排色值：

1. **【修订】memberAvatar / ownerBadge / functionIcon 双底实测已算**（WCAG 相对亮度公式，浅底 #FAFAF7 / 深底 #1E221E / 白字）：
   - memberAvatar 6 色作底：白字对比 1.73~3.56（5 色 <3），但现码 `onAvatarColor` 按亮度 >0.18 切深字 #1A1C19，深字对比 4.82~9.91，**实际达标，不改色**。只需把下表写进 data_palette 注释，防后人改回统一白字：

     | 色 | 白字 | 深字 #1A1C19 | 现取 |
     |---|---|---|---|
     | #E57373 | 2.99 | 5.74 | 深字 |
     | #64B5F6 | 2.21 | 7.75 | 深字 |
     | #81C784 | 2.01 | 8.53 | 深字 |
     | #FFB74D | 1.73 | 9.91 | 深字 |
     | #BA68C8 | 3.56 | 4.82 | 按阈值 |
     | #4DB6AC | 2.44 | 7.03 | 深字 |
   - ownerBadge #EF8C00 作徽标底、白 shield 图标：白对底 2.49（图形 <3）；徽标底对浅卡面 2.38、深卡面 6.46。改法二选一写死：图标改深字色 #1A1C19（对比 6.9）或底色降明度至白字 ≥3。推荐前者（不动身份色）：`member_avatar.dart` owner 图标 `color: Colors.white` → `Color(0xFF1A1C19)`。
   - functionIcon 作前景：share #009688 浅 3.51/深 4.39、import #B26A00 浅 4.05/深 3.80、backup #607D8B 浅 4.18/深 3.69，双底全 ≥3.5，**达标只补注释**。
2. **attributeType 深色双档**（可选）：现值深底最低 3.06（select #AF2CC5）刚过线；照 categoryDark 做法明度 +10% 建 `attributeTypeDark` + `attributeTypeFor(context, type)`，调用方 attribute_manager / category_edit 两处切换。做则与 categoryFor 同形：
   ```dart
   static Color attributeTypeFor(BuildContext context, String? type) {
     final dark = Theme.of(context).brightness == Brightness.dark;
     final table = dark ? attributeTypeDark : attributeType;
     return table[type] ??
         (dark ? attributeTypeFallbackDark : attributeTypeFallback);
   }
   ```
   不做则在表头注释写明双底硬撑裁决（现注释已有双底数，补一句「深底最低 3.06，接受」即可）。
3. **死表确认**：entryMode/modelType 已删，grep `AppDataPalette.` 全引用核对无悬空注释。

验收：`flutter test test/data_palette_test.dart`；深色下分类/属性图标、成员头像首字母、屋主徽标逐个可辨。回退：单文件 revert（owner 图标色在 member_avatar.dart，单独一行）。

---

## 3. 深色逐页核对

### 3.1 已成立的底座（勿动）
scheme 深色 pin（surface #121512、surfaceContainerLow #1E221E、primary #9CD5B7、warning #FFB74D）、scaffold 深色走 surface（app_theme.dart:113）、cardSurface 双档（app_colors.dart:36）、categoryDark 双档、启动屏深色（W 批已落）。

### 3.2 核对清单（逐页走查，每页四查）
查：① 白块（硬编码浅底）② 占位面可见（无图缩略图底与卡面可分）③ 状态色可辨（error #F2B8B5 / warning #FFB74D 在深卡面上）④ 照片浮钮与 scrim 不糊。
已知合理硬编码不改：thermal_label_card / qr_label_card 白底黑字（标签纸）、详情封面 black38+白图标、AI 页 black54 浮钮、`house_members_page:550` 邀请码 QrImageView 白底（建议加注释标明二维码白底豁免）。

### 3.3 【修订】占位面实锤一处：网格无图头图
`item_card.dart` 网格卡无图分支容器色写死 `surfaceContainerLow`，深色下与卡面（同为 surfaceContainerLow）同色、占位面消失。改：
```dart
// widgets/item_card.dart 网格无图分支（原 color: theme.colorScheme.surfaceContainerLow）
color: theme.brightness == Brightness.dark
    ? theme.colorScheme.surfaceContainerHighest // 深卡面 #1E221E 之上再抬一阶
    : theme.colorScheme.surfaceContainerLow,
```
列表缩略图走 tintSoft 淡底圆（item_thumbnail / item_card），深浅均可辨，不动。
验收：深色逐页截图与浅色同页对照存档；Golden 增 dark 场景（home_dark / detail_dark / stats_dark）后冻结。回退：逐页小提交，单页 revert。

---

## 4. 空状态分型（empty_state_view.dart）

现状组件够用（motif/action/compact 三轴），缺的是**分型规范与调用点对齐**。五型与参数定版：

| 型 | 场景 | motif | action | compact |
|---|---|---|---|---|
| 首次空 | 零物品/零空间/零标签等管理对象 | jar/jarCheck 或功能图标 | 添加第一件（有明确入口才给） | 否 |
| 筛选空 | 筛选/搜索无结果 | none，图标 search_off/filter_alt_off | 清除筛选/搜索 | 否（区块内是） |
| 空间空 | 空房间 | jarCheck | 一键建常用房间/添加物品 | 否 |
| 全部妥当 | 待办/过期/低库存为 0 | jarCheck 或功能图标 | 无（不催用户） | 否 |
| 区块空 | 卡内/弹层内无数据 | none | 视情况 | 是 |
| 前置缺失 | 未选择家庭等 | none | 无（message 指路） | 否 |

文案纪律：title 说事实、message 说怎么不空、action 只给一个（首页筛选空需双动作，见 §4.2 扩组件）。

### 4.1 【修订】调用点全表（28 处 = EmptyStateView 25 + 手写 3，逐处核对 action 占用）

| # | 调用点 | title | 型 | 现 action | 处置 |
|---|---|---|---|---|---|
| 1 | loan/loan_list_page:96 | 暂无借出记录/当前没有进行中的借出 | 全部妥当 | 无，message 指 FAB | 保持 |
| 2 | stats/declutter_page:99 | 未选择家庭 | 前置缺失 | 无 | 保持 |
| 3 | stats/declutter_page:156 | 没有符合条件的项目 | 筛选空 | 无 | 补 action「放宽条件」接现有天数/次数重置；无重置入口则 message 改「调整上方条件再试」 |
| 4 | home/expired_items_page:473 | 暂无即将/已过期的物品 | 全部妥当 | 无 | 保持，可补 message |
| 5 | profile/tag_manager_page:57 | 暂无标签 | 首次空 | 添加标签 ✓ | 保持 |
| 6 | notification/notification_page:50 | 暂无消息通知 | 全部妥当 | 无，motif jarCheck | 保持 |
| 7 | add/ai_chat_page:1171 | 暂无可用聊天模型 | 区块空 compact | 无，message 指路 AI 设置 | 保持 |
| 8 | home/shopping_list_page:424 | 未选择家庭 | 前置缺失 | 无 | 保持 |
| 9 | home/shopping_list_page:472 | 清单是空的 | 全部妥当 | 无，motif jarCheck | 保持 |
| 10 | profile/category_edit_page:223 | 暂无二级分类 | 区块空 compact | 无，message 指上方按钮 | 保持 |
| 11 | profile/category_edit_page:307 | 暂无属性 | 区块空 compact | 无 | 保持 |
| 12 | widgets/item_documents_section:473 | 暂无附件 | 区块空 compact | 无 | 保持 |
| 13 | profile/category_manager_page:86 | 暂无分类 | 首次空 | 添加分类 ✓ | 保持 |
| 14 | profile/ai_settings_page:308 | 暂无提供商 | 区块空 compact | 无，**无 message** | 补 message「点下方添加提供商并填入 Key」 |
| 15 | stats/low_stock_items_page:304 | 暂无库存不足的物品 | 全部妥当 | 无，**无 message** | 补 message 或保持（全部妥当可无） |
| 16 | inventory/inventory_session_page:169 | 本任务没有指派给你 | 区块空 compact | 无 | 保持 |
| 17 | profile/family_activity_page:1070 | 还没有家庭动态 | 首次空（compact，在列表内） | 无 | 保持 |
| 18 | profile/family_activity_page:1085 | 当前筛选条件下没有动态 | 筛选空 compact | 无，**无 message** | 补 action「清除筛选」接现有筛选重置（actionLabel 现未占，可直接加） |
| 19 | inventory/inventory_list_page:97 | 暂无已完成/进行中的盘点任务 | 首次空 | 无，message 指 FAB | 保持 |
| 20 | stats/total_value_items_page:262 | 暂无已估值的物品 | 统计空 | 无，**无 message** | 补 message「给物品填单价后会出现在这里」 |
| 21 | stats/pending_value_items_page:245 | 暂无等待估值的物品 | 全部妥当 | 无，**无 message** | 保持或补 message |
| 22 | space/breadcrumb_browser:270 | 暂无空间 | 空间空 | 一键建客厅和厨房 ✓ | 保持（样板） |
| 23 | profile/ai_provider_detail_page:677 | 暂无模型 | 区块空 compact | 无，message 指下方按钮 | 保持 |
| 24 | profile/attribute_manager_page:69 | 暂无属性 | 首次空 | 添加属性 ✓ | 保持 |
| 25 | profile/server_connection_page:144 | 暂无已保存地址 | 区块空 compact | 无，**无 message** | 补 message「保存过的服务器地址会出现在这里」 |
| 26 | home/home_sections/empty_states `_buildDataEmptyState`（手写） | 这里还没有物品 | 首次空 | 去录入（手写 FilledButton） | 【修订】迁 EmptyStateView（§4.2） |
| 27 | home/home_sections/empty_states `_buildFilterEmptyState`（手写） | 没有找到匹配的物品 | 筛选空 | 清除筛选+去录入（双按钮） | 【修订】组件扩 secondaryAction 后迁（§4.2） |
| 28 | profile/image_gc_page（手写） | 没有匹配的图片… | 筛选空（区块） | 无 | 迁 compact EmptyStateView，action「清空搜索」接现有搜索框清空 |

结论：25 处组件调用中仅 4 处带 action 且均合理占用；筛选空 3 处（#3/#18/#28）缺清除动作是本节真活；5 处缺 message 补文案。手写 3 处迁移后全库空态单入口。

### 4.2 【修订】组件扩双动作 + 首页两处迁移代码
EmptyStateView 加可选次动作（默认 null，现有 25 处零影响）：
```dart
// empty_state_view.dart：字段与构造参数新增
final String? secondaryActionLabel;
final VoidCallback? onSecondaryAction;
// 构造：this.secondaryActionLabel, this.onSecondaryAction,
// build 中 action 区改为：
if (actionLabel != null && onAction != null) ...[
  SizedBox(height: compact ? AppSpacing.md : AppSpacing.xl),
  Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (secondaryActionLabel != null && onSecondaryAction != null) ...[
        OutlinedButton(
          onPressed: onSecondaryAction,
          child: Text(secondaryActionLabel!),
        ),
        const SizedBox(width: AppSpacing.sm),
      ],
      if (compact)
        FilledButton.tonalIcon(
          onPressed: onAction,
          icon: const Icon(Icons.arrow_forward_outlined, size: AppIconSize.sm),
          label: Text(actionLabel!),
        )
      else
        FilledButton.icon(
          onPressed: onAction,
          icon: const Icon(Icons.arrow_forward_outlined, size: AppIconSize.sm),
          label: Text(actionLabel!),
        ),
    ],
  ),
],
```
首页迁移（empty_states.dart 两方法整体替换，`_clearFilters` 不动）：
```dart
Widget _buildDataEmptyState(BuildContext context) {
  return EmptyStateView(
    icon: Icons.inventory_2_outlined,
    motif: BrandMotifVariant.jarCheck,
    title: '这里还没有物品',
    message: '点底部「录入」添加第一件物品',
    actionLabel: '去录入',
    onAction: () => AppNavigation.goToTab(2),
  );
}

Widget _buildFilterEmptyState(BuildContext context, ItemProvider itemProvider) {
  return EmptyStateView(
    icon: Icons.search_off_outlined,
    title: '没有找到匹配的物品',
    message: '换个关键词，或清除筛选条件再试试',
    actionLabel: '去录入',
    onAction: () => AppNavigation.goToTab(2),
    secondaryActionLabel: '清除筛选',
    onSecondaryAction: () => _clearFilters(itemProvider),
  );
}
```
注意视觉差：手写版无 Card 底、组件版有 Card（expand 居中+maxWidth 420）。迁移后首页空态多一张卡，与空间/通知空态统一，属有意收口，Golden 审 diff 确认。home_tab 需确认已 import empty_state_view / brand_motif（empty_states 是 part，同库 import 在 home_tab.dart 头部补）。
验收：五型各截一图；`flutter test` 全量；Golden empty 场景更新。回退：调用点逐文件 revert，组件扩参可保留。

---

## 5. 骨架三处（新增 widgets/skeleton.dart）

### 5.1 定位
加载分层：常驻内容不闪 > 乐观更新 > 骨架兜底首载。只做三处：首页物品列表、空间列表/网格、统计页**近 30 天消耗卡**（【修订】stats_tab:359-367 是该卡 FutureBuilder 的局部 spinner，非整页首载；统计其余部分由 provider 同步数据渲染，无首载等待，不做整页骨架）。其余 spinner 不动（操作型等待保留）。无第三方 shimmer 包，自绘脉冲，尊重 disableAnimations。

### 5.2 【修订】单控制器共享（原稿每块一个 controller，6 行×3 块=18 个，已改）
`SkeletonScope` 持唯一 AnimationController，`SkeletonBox` 为 Stateless 经 InheritedWidget 读动画；无 scope 时静态渲染（防误用不崩）。尺寸对齐真实卡：列表行走 CardDensitySpec（舒适缩略图 40/行高 72/间距 12，紧凑 32/56/8），原稿 60 缩略图与现卡不符已改。

```dart
// widgets/skeleton.dart
import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/card_density.dart';

/// 首载骨架作用域：全屏只建一个 AnimationController，所有 SkeletonBox 共享。
/// 用法：SkeletonScope(child: ListView(children: [ItemRowSkeleton(), ...]))
class SkeletonScope extends StatefulWidget {
  const SkeletonScope({super.key, required this.child});
  final Widget child;

  @override
  State<SkeletonScope> createState() => _SkeletonScopeState();
}

class _SkeletonScopeState extends State<SkeletonScope>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return _SkeletonPulse(
      animation: still ? null : _controller,
      child: widget.child,
    );
  }
}

class _SkeletonPulse extends InheritedWidget {
  const _SkeletonPulse({required this.animation, required super.child});
  final Animation<double>? animation;

  static Animation<double>? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SkeletonPulse>()?.animation;

  @override
  bool updateShouldNotify(_SkeletonPulse old) => animation != old.animation;
}

/// 骨架块：色阶脉冲，无扫光。width 为 null 时撑满父宽。
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.radius = AppRadius.md,
  });
  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final base = scheme.surfaceContainerHighest;
    final peak = scheme.surfaceContainerLow;
    Widget box(double t) => Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: Color.lerp(base, peak, t),
            borderRadius: BorderRadius.circular(radius),
          ),
        );
    final animation = _SkeletonPulse.of(context);
    if (animation == null) return box(0.5); // 减弱动效或无 scope：静态
    return AnimatedBuilder(
      animation: animation,
      builder: (_, __) => box(Curves.easeInOut.transform(animation.value)),
    );
  }
}

/// 首页列表行骨架：与 itemListCard 同高同距（密度档驱动）。
class ItemRowSkeleton extends StatelessWidget {
  const ItemRowSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final density = CardDensitySpec.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: density.cardSpacing),
      child: Container(
        height: density.listMinHeight,
        decoration: BoxDecoration(
          color: AppColors.cardSurface(context),
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        child: Row(
          children: [
            SkeletonBox(
              width: density.thumbnailSize,
              height: density.thumbnailSize,
            ),
            const SizedBox(width: AppSpacing.md),
            const Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonBox(width: 140, height: 16),
                  SizedBox(height: AppSpacing.sm),
                  SkeletonBox(width: 90, height: 12),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 首页首载骨架列表（6 行，禁滚动防误触）。
class ItemListSkeleton extends StatelessWidget {
  const ItemListSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return SkeletonScope(
      child: ListView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg, AppSpacing.xs, AppSpacing.lg, AppSpacing.lg),
        itemCount: 6,
        itemBuilder: (_, __) => const ItemRowSkeleton(),
      ),
    );
  }
}

/// 空间首载骨架：网格与 _buildSpaceList 网格分支同参（2 列/间距 12/比例 0.78）；
/// 列表模式复用 ItemRowSkeleton 行高近似空间卡。
class SpaceListSkeleton extends StatelessWidget {
  const SpaceListSkeleton({super.key, required this.isGrid});
  final bool isGrid;

  @override
  Widget build(BuildContext context) {
    if (!isGrid) return const ItemListSkeleton();
    return SkeletonScope(
      child: GridView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.gutter),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          childAspectRatio: 0.78,
        ),
        itemCount: 4,
        itemBuilder: (_, __) => LayoutBuilder(
          builder: (_, constraints) => SkeletonBox(
            height: constraints.maxHeight,
            radius: AppRadius.lg,
          ),
        ),
      ),
    );
  }
}

/// 统计消耗卡骨架：对齐 _buildConsumptionCard 加载后高度
/// （padding md×2 + 标题 18 + 2 + 数值行 22 + md + 图表 56 ≈ 134）。
class ConsumptionCardSkeleton extends StatelessWidget {
  const ConsumptionCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return const SkeletonScope(
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: EdgeInsets.symmetric(
              horizontal: AppSpacing.lg, vertical: AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SkeletonBox(width: 90, height: 14),
              SizedBox(height: AppSpacing.sm),
              SkeletonBox(width: 140, height: 20),
              SizedBox(height: AppSpacing.md),
              SkeletonBox(height: 56),
            ],
          ),
        ),
      ),
    );
  }
}
```
注：网格 cell 高由 LayoutBuilder 约束传入 SkeletonBox，不写 `height: double.infinity`。

### 5.3 【修订】接入判定：provider 先补首载状态（原稿 `isLoading && items.isEmpty` 无此字段，不可实施）
现码事实：Item/Space provider 无 isLoading；`_loadedHouseId` 在 await 前赋值（item_provider:66、space_provider:48），加载中与已加载不可分；首页 `_buildItemList`（home_tab:497-526）无加载分支，首载未回时直接落空状态（闪「这里还没有物品」）。补「成功加载过哪个家庭 + 失败标记」：

```dart
// item_provider.dart：字段区（_loadedHouseId 旁）新增
String? _loadedOkHouseId;
String? _loadFailedHouseId;

/// 该家庭物品是否成功加载过至少一次（骨架/空态判定用）。
bool hasLoadedFor(String houseId) => _loadedOkHouseId == houseId;
bool loadFailedFor(String houseId) => _loadFailedHouseId == houseId;
```
`loadItems` 改造：整体包 try/catch，成功两条路径（增量 L68-72、全量 L86 `_applyFilters()` 前）置 `_loadedOkHouseId = houseId; _loadFailedHouseId = null;`；catch 中仅当代次仍最新时置 `_loadFailedHouseId = houseId; notifyListeners();` 后 rethrow（调用方现有 catchError/超时逻辑不变）。`resetForServerSwitch`（L380）两字段一并置 null。
SpaceProvider 同形：`loadSpaces` 成功 notify 前置 `_loadedOkHouseId`，catch 置失败并 rethrow（现 loadSpaces 无 try，新增）；`resetForServerSwitch`（L71）清两字段。`loadCurrentLevel` 是本地切片不置位。

三处接入代码：
```dart
// ① 首页 home_tab.dart _buildItemList：spaceMatches 计算后、空态判定前插入
final houseId = context.read<HouseProvider>().currentHouse?.id;
if (houseId != null &&
    !itemProvider.hasLoadedFor(houseId) &&
    !itemProvider.loadFailedFor(houseId) &&
    itemProvider.allItems.isEmpty) {
  return const ItemListSkeleton();
}
if (items.isEmpty && spaceMatches.isEmpty) {
  return _buildEmptyState(context, itemProvider);
}
```
判定要点：已有数据刷新时 allItems 非空，不闪骨架；加载失败落回原空态（不新增错误面，失败提示仍走现有 SnackBar/重试链）；切家庭时旧 allItems 尚在则不显骨架（与现「旧数据暂显」行为一致，不在本篇改）。
```dart
// ② 空间 breadcrumb_browser.dart _buildSpaceList 开头（currentSpaces 取值后）
if (!spaceProvider.hasLoadedFor(houseId) &&
    !spaceProvider.loadFailedFor(houseId) &&
    currentSpaces.isEmpty &&
    currentSpace == null) {
  return SpaceListSkeleton(isGrid: isGrid);
}
```
`currentSpace == null` 限定顶层首载；进子空间是本地切片，无等待不显骨架。
```dart
// ③ 统计 stats_tab.dart _buildConsumptionCard（L362-370）waiting 分支替换
if (snapshot.connectionState == ConnectionState.waiting) {
  return const ConsumptionCardSkeleton();
}
```
仅换该卡；hasError 静默收起（SizedBox.shrink）保持。消耗为 0 时加载后卡高约 66，骨架 134 会回缩一次，接受（或按 `_consumptionFuture` 首次/刷新区分，刷新时 FutureBuilder 保留旧 data 不进 waiting，实际只首载出现）。
验收：冷启动三页无白屏、无空态闪现、无跳动；断网首载不永转骨架（落空态）；已有数据下拉/切 Tab 回来不闪；减弱动效静态；深色骨架可辨。单测：provider hasLoaded/loadFailed 置位（成功/失败/切服重置）各一。回退：删 skeleton.dart + 三处条件 + provider 两字段，独立提交。

---

## 6. 筛选抽屉（衔接 02 第三批）

02 已给完整代码（_showFilterSheet 复用分类/标签 builder、即时生效、已选行独立）。本篇只补规范定版：
- 抽屉形：isScrollControlled + 顶圆角 AppRadius.lg（与 bottomSheetTheme 一致）、drag handle、标题行「筛选」+ 已选计数、底部固定「清除 / 查看 N 件」。
- chip 用 AppFilterChip（filter_chip.dart 已有水波纹与 48 命中区），不引入 M3 FilterChip 双外观。
- 即时生效不做草稿态；「查看 N 件」只是关抽屉，计数实时取筛选后长度。
- 多选模式下过滤按钮禁用（02 已定）。
- 筛选空与 §4 联动：抽屉关后结果为 0 落首页筛选空态（清除筛选动作已备，§4.2）。
验收见 02 八项对照表，不重复。

---

## 7. 多选模式（batch_actions.dart / item_card.dart）

现状定版（【修订】按现码纠偏：无底部操作栏、不加包装层）：
1. **顶栏**：已有。home_tab 多选分支 AppBar（关闭钮+「已选择 N 个物品」+全选/移动/移家/删除/更多），space_tab 同形。N=0 **不自动退出**（写死：全选再点清零、逐个取消到 0 都停留在多选，移动/删除按钮已按 `_selectedItemIds.isEmpty` 禁用）；退出只走关闭钮/系统返回（PopScope 已拦截）。
2. **【修订】选中态 alpha**：现整卡 `primaryContainer` 实底（item_card:310 列表、:661 网格）过重且与「淡底分桶」token 脱节。改 `primary.withValues(alpha: AppDataPalette.tintSoft)`（0.12）+ primary 描边 1.5，**直接改 Card 的 color/shape 两处，不套 Container 包装层**（包装层会改外边距与水波纹裁切；且多选时列表分支本就不走 Slidable、网格分支在 Slidable 前 return，手势无叠加问题，改卡内属性零风险）。原稿 alpha 0.35 不在分桶（0.10/0.12）内，废弃。
3. **底部操作栏：不做**。现 AppBar 动作已覆盖移动/移家/删除/打印，底部栏会与 FAB/列表留白（fabClearance）打架。危险项删除已走确认对话框（batch_actions `_showConfirmDialog`）。
4. **语义与触感**：列表卡 Checkbox 自带语义；网格卡勾选圆是 IgnorePointer 无语义，补 Semantics selected。长按进入多选补 HapticFeedback.selectionClick()（现无）。

代码（item_card.dart 两处 + 语义）：
```dart
// 列表多选卡（原 L307-312）：margin 顺手对齐密度间距（原写死 md，紧凑档应为 8）
final density = CardDensitySpec.of(context); // 提前到 isSelectionMode 分支之前
if (isSelectionMode) {
  return Card(
    margin: EdgeInsets.only(bottom: density.cardSpacing),
    // 【修订】tintSoft 淡底 + primary 描边，替代 primaryContainer 实底
    color: isSelected
        ? Theme.of(context)
            .colorScheme
            .primary
            .withValues(alpha: AppDataPalette.tintSoft)
        : null,
    shape: AppShape.card(
      BorderRadius.circular(AppRadius.lg),
      side: BorderSide(
        color: isSelected
            ? Theme.of(context).colorScheme.primary
            : Colors.transparent,
        width: 1.5,
      ),
    ),
    child: ListTile( /* 原样不动 */ ),
  );
}

// 网格卡（原 L659-663）同改 color/shape；card 变量构造后、多选 return 前包语义：
if (isSelectionMode) {
  return Semantics(
    selected: isSelected,
    label: '${isSelected ? '已选' : '未选'}，${item.name}',
    child: card,
  );
}
```
item_card.dart 需确认已 import data_palette（现已用 tintSoft 于缩略图，L715，有）。
触感（home/space 两页 batch_actions 的 `_toggleSelectionMode` 进入分支，home 版在 home_sections/batch_actions.dart:15-25）：
```dart
void _toggleSelectionMode() {
  if (!_isSelectionMode && !context.read<HouseProvider>().canEdit) return;
  if (!_isSelectionMode) HapticFeedback.selectionClick(); // 【修订】进入多选触感
  setState(() {
    _isSelectionMode = !_isSelectionMode;
    if (!_isSelectionMode) _selectedItemIds.clear();
  });
}
```
需 import `package:flutter/services.dart`（home_tab/space_tab 头部核对）。
验收：进/退多选、全选/清零停留、N=0 动作禁用、危险二次确认、选中淡底+描边深浅可辨、网格 TalkBack 读已选/未选、长按触感。回退：item_card 两处 color/shape + 语义包装独立 revert，批量逻辑不动。

---

## 8. 编辑表单 AI 来源标记（ai_prefill.dart / basic_fields.dart / item_edit_shared.dart）

### 8.1 现状
已有：覆盖前全字段快照（13 键：name/quantity/unit/price/totalPrice/note/category/categoryId/space/subcategoryId/tags/customAttributes/image）、字段级撤销、SnackBar 来源提示（ai_prefill.dart:30-105）。缺：填完之后**哪个字段是 AI 猜的**在表单上看不出来，用户核对无锚点。
【修订】纠偏两点：① 三路 apply 末尾 `_aiPrefillBefore = null`（:229/:382/:593），二次预填**不会**先撤销上一次，`_beginAiPrefill` 的还原分支只在预填中途异常时才可能命中；标记集按「每次预填重新生成、覆盖旧标记」设计，不依赖撤销链。② 字段多为 hintText/labelText 输入框（name/quantity/price/totalPrice/note）或 chip/选择器（category/subcategory/space/tags），没有统一 label 行，插入点逐字段定（§8.4 表），不能一处套用。

### 8.2 【修订】标记状态 + 守卫（解决程序化赋值误清标记）
关键缺陷（原稿）：controller listener 会被预填的程序化 `.text =` 触发，标记刚生成就被自己清掉。定版双保险：**守卫标志 + 值比对**。标记生成时同时存 AI 填入值，listener 只在文本偏离 AI 值时清标记——预填写入发生在标记生成前（标记集为空，listener 无事可做）、撤销写入的是旧值（偏离 AI 值，清标记正是想要的）、用户手改偏离即清、价格↔总价联动改写（price onChanged 写 totalPrice）偏离 AI 总价也清（该值已由用户输入派生，正确）。

```dart
// form_sections/ai_prefill.dart：ItemAiPrefill 内，_aiPrefillBefore 旁新增
/// 本次预填实际改动的字段键 -> AI 填入值（快照键同名）。
/// categoryId 并入 category 展示、image 不展示（封面来源另有角标），不入集。
final Map<String, String> _aiFilledValues = {};
Set<String> get _aiFilledFields => _aiFilledValues.keys.toSet();

/// 预填/撤销的程序化赋值期间为 true，listener 见此直接返回。
bool _applyingAiPrefill = false;

static const _aiMarkableKeys = {
  'name', 'quantity', 'unit', 'price', 'totalPrice', 'note',
  'category', 'space', 'subcategoryId', 'tags', 'customAttributes',
};

void _clearAiFilled(String key, {bool rebuild = true}) {
  if (_aiFilledValues.remove(key) != null && rebuild && mounted) {
    setState(() {});
  }
}

void _clearAllAiFilled() => _aiFilledValues.clear();

/// controller 字段手改清标记：守卫期不动作；文本仍等于 AI 值不清。
void _onAiFieldEdited(String key, TextEditingController controller) {
  if (_applyingAiPrefill && _aiFilledValues.isEmpty) return;
  final aiValue = _aiFilledValues[key];
  if (aiValue != null && controller.text != aiValue) {
    _clearAiFilled(key);
  }
}

Map<String, TextEditingController> get _aiControllers => {
      'name': _nameController,
      'quantity': _quantityController,
      'unit': _unitController,
      'price': _priceController,
      'totalPrice': _totalPriceController,
      'note': _noteController,
    };

final Map<String, VoidCallback> _aiListeners = {};

@override
void initState() {
  super.initState();
  _aiControllers.forEach((key, controller) {
    void listener() => _onAiFieldEdited(key, controller);
    _aiListeners[key] = listener;
    controller.addListener(listener);
  });
}

/// 宿主 dispose 在 controller.dispose() 之前调用（item_form_page:817 起）。
void _detachAiListeners() {
  _aiControllers.forEach((key, controller) {
    final listener = _aiListeners[key];
    if (listener != null) controller.removeListener(listener);
  });
  _aiListeners.clear();
}
```
宿主接线（item_form_page.dart `_ItemFormPageState.dispose` 首行加 `_detachAiListeners();`，在六个 controller dispose 之前；mixin 不自带 dispose，避免 controller 已释放后 removeListener 断言）。

三处既有方法改造（顺序写死）：
```dart
void _beginAiPrefill() {
  if (_aiPrefillBefore != null) {
    _restoreAiPrefill(_aiPrefillBefore!);
  }
  _clearAllAiFilled();          // 【修订】新预填覆盖旧标记
  _applyingAiPrefill = true;    // 【修订】守卫开
  _aiPrefillBefore = _aiPrefillSnapshot();
}

void _restoreAiPrefill(Map<String, String> before) {
  _applyingAiPrefill = true;
  _nameController.text = before['name'] ?? '';
  _quantityController.text = before['quantity'] ?? '';
  _unitController.text = before['unit'] ?? '';
  _priceController.text = before['price'] ?? '';
  _totalPriceController.text = before['totalPrice'] ?? '';
  _noteController.text = before['note'] ?? '';
  final subId = before['subcategoryId'] ?? '';
  final image = before['image'] ?? '';
  // 【修订】空串还原为 null（原码把 '' 写回 _selectedCategory/_selectedSpaceId）
  String? orNull(String? v) => (v == null || v.isEmpty) ? null : v;
  setState(() {
    _selectedCategory = orNull(before['category']);
    _selectedCategoryId = orNull(before['categoryId']);
    _selectedSpaceId = orNull(before['space']);
    _selectedSubcategoryId = subId.isEmpty ? null : subId;
    _selectedTags = decodeAiPrefillTags(before['tags'] ?? '');
    _customAttributes = decodeAiPrefillAttrs(before['customAttributes'] ?? '');
    _imagePath = image.isEmpty ? null : image;
    _localPickedFile = null;
  });
  _clearAllAiFilled();          // 【修订】撤销即全清标记
  _applyingAiPrefill = false;
}

void _showAiPrefillUndo(Map<String, String>? before, String source) {
  _applyingAiPrefill = false;   // 【修订】守卫关（所有出口）
  if (before == null || !mounted) return;
  final now = _aiPrefillSnapshot();
  final changed = now.entries.where((e) => e.value != before[e.key]).toList();
  // 【修订】先生成标记再判空：无变化清集后 return，不留旧标记
  _aiFilledValues
    ..clear()
    ..addEntries(changed
        .where((e) => _aiMarkableKeys.contains(e.key))
        .map((e) => MapEntry(e.key, e.value)));
  if (changed.isEmpty) return;
  setState(() {}); // 标记出现需重建表单
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text('已按$source填入 ${changed.length} 个字段（来源：$source，请核对）'),
      action: SnackBarAction(
        label: '撤销',
        onPressed: () => _restoreAiPrefill(before),
      ),
    ),
  );
}
```
注：apply 中途抛错未走到 `_showAiPrefillUndo` 时守卫残留 true，但 listener 守卫条件含 `_aiFilledValues.isEmpty`，标记非空后手改仍能清，不会永久锁死。`source` 参数原已用于 SnackBar 文案（原稿称未用有误），保留。

### 8.3 标记组件与共享 mixin 钩子
```dart
// widgets/ai_source_tag.dart 独立文件（import material + theme/app_spacing + theme/app_text）
Widget aiSourceTag(BuildContext context, bool show) {
  if (!show) return const SizedBox.shrink();
  final scheme = Theme.of(context).colorScheme;
  return Semantics(
    label: 'AI 填入，请核对',
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.tertiaryContainer,
        borderRadius: BorderRadius.circular(AppRadius.xs),
      ),
      child: Text('AI 猜的',
          style: AppText.labelSmall(context)
              .copyWith(color: scheme.onTertiaryContainer)),
    ),
  );
}
```
用 tertiary（身份色，非警告语义）不用 warning——AI 猜测不是警告。
价格/备注/标签/扩展属性在共享 mixin `item_edit_shared.dart`（表单+详情双页共用），标记走可选钩子，详情页默认无标记：
```dart
// widgets/item_edit_shared.dart：ItemEditShared 内新增（默认 no-op）
bool aiFilled(String key) => false;
void clearAiFilled(String key, {bool rebuild = true}) {}
Widget aiTag(String key) => const SizedBox.shrink();

// pages/add/item_form_page.dart：_ItemFormPageState 内覆写桥接
@override
bool aiFilled(String key) => _aiFilledValues.containsKey(key);
@override
void clearAiFilled(String key, {bool rebuild = true}) =>
    _clearAiFilled(key, rebuild: rebuild);
@override
Widget aiTag(String key) => aiSourceTag(context, aiFilled(key));
```

### 8.4 【修订】逐字段插入点与非 controller 清标记点

| 字段 | 控件现状 | 标记插入 | 手改清标记 |
|---|---|---|---|
| name | TextFormField hintText（basic_fields:182） | decoration `suffixIcon: Padding(right: sm, child: aiSourceTag(context, _aiFilledValues.containsKey('name')))` + `suffixIconConstraints: BoxConstraints(minWidth: 0, minHeight: 0)` | controller listener ✓ |
| quantity+unit | Row：数量框 flex3 + 单位 Dropdown flex2（quantity_fields:27） | Row 上方条件行：任一被标记时显 `Row(children: [Text('数量/单位', bodySmall), SizedBox(sm), aiSourceTag(...)])`（单位下拉 suffix 是箭头不可占） | quantity listener ✓；unit 下拉 onChanged 与自定义单位对话框回填处加 `_clearAiFilled('unit')`（controller 同步赋值会触发 listener 值比对，双保险） |
| price/totalPrice | TextFormField hintText（item_edit_shared buildPriceSection） | 同 name 的 suffixIcon，键 price/totalPrice，钩子版 `aiTag('price')` | listener ✓（含联动改写） |
| note | TextFormField labelText 备注（item_edit_shared buildNoteField） | suffixIcon `aiTag('note')` | listener ✓ |
| category | label 行「分类 *」+ chip Wrap（basic_fields:206） | label 行改 Row，尾随 `aiSourceTag(context, _aiFilledValues.containsKey('category'))` | chip onTap setState 内加 `_clearAiFilled('category', rebuild: false)`（同 also 清 subcategoryId，因分类切换已重置二级） |
| subcategoryId | label 行「二级分类（选填）」+ 添加钮（basic_fields:255） | label 旁 tag | chip onTap、添加后自动选中处加 `_clearAiFilled('subcategoryId', rebuild: false)` |
| space | label 行「位置 *」+ InkWell 选择器（basic_fields:382） | label 行尾随 tag | `onSpacePicked`（item_form_page:158）setState 后加 `_clearAiFilled('space')`；`_onSpaceChanged` 可能自动改分类，一并 `_clearAiFilled('category')` |
| tags | label 行「标签（选填）」+ 添加钮（item_edit_shared buildTagSection:68） | label 旁 `aiTag('tags')` | chip onTap setState 内 `clearAiFilled('tags', rebuild: false)`；showAddTagDialog 添加成功处 `clearAiFilled('tags')` |
| customAttributes | 扩展信息卡标题行（item_edit_shared buildExtendedInfoSection:247） | 标题「扩展信息」旁 `aiTag('customAttributes')`，不逐属性 | buildAttributeInput 各 onChanged 赋值后加 `clearAiFilled('customAttributes', rebuild: false)`——grep `customAttributes\[` 全点（现约 8 处：text/number/link/date/select/multi_select 等分支）+ durationFieldBuilder 两页实现内同加 |

提交成功或离开表单标记随 State 销毁，无需清；折叠组内字段（price/tags/note/subcategory）被标记时，预填后应自动展开更多详情（现有 `_expandMoreDetails` 联动核对：标记字段命中折叠组则展开，否则标记藏在折叠里等于没标）。

### 8.5 验收
扫码/识图/对话三路预填后标记与实际改动字段一致（改动计数含 image/categoryId 时标记数可少于 SnackBar 计数，属设计）；手改任一字段标记消失、其余保留；价格改动连带总价标记消失；撤销后全消失；无变化预填不留旧标记；未预填表单无标记；详情页无标记（钩子默认）；`flutter test test/ai_prefill_snapshot_test.dart` + 新增标记单测（diff 键集、值比对清标记、守卫期不清、撤销清空、非 controller 清键）。回退：标记集+tag+钩子独立提交 revert，快照撤销链不动（restore 空串→null 修正可保留）。

---

## 9. 批次顺序与总验收

1. 主题批 A（divider/progress/switch/segmented）→ 批 B（listTile 只钉颜色）→ button 紧凑例外（§1.3）→ 批 C（button/FAB/navBar）
2. A2 收尾 + 深色核对（可与主题批并行，不同文件）
3. 空状态：补 message/action（§4.1 #3/#14/#18/#20/#25/#28）→ 组件扩 secondaryAction → 首页手写两处迁移
4. 骨架：provider 首载状态 → skeleton.dart → 三处接入
5. 多选外观定版（02 工具条批之后；与 02 无代码冲突可提前）
6. AI 来源标记

每批：`flutter analyze` 零新增、`flutter test` 相关文件、Golden 审 diff 后冻结、深浅各截一图。全部静态方案，未真机验证；数值以 token 与冻结色表为准，实施时与现代码冲突以现代码注释契约为准并回写本篇。

## 修订落实对照（2026-12-31，原「点检修订」逐项去向）

| 原修订项 | 落实位置 | 处置 |
|---|---|---|
| divider indent 缩进通栏线 | §1.1、§1.2 dividerTheme | 只钉 color/thickness，indent/endIndent/space 不进主题 |
| listTile title=bodyLarge 放大 dense、波及低估 | §1.1、§1.2 listTileTheme | 不钉字号/内距/shape/minVerticalPadding，只钉颜色；dense 三态证据入文 |
| button minimumSize 48 撑高紧凑行 | §1.3 | 紧凑例外 8 组清单 + minimumSize/shrinkWrap 代码，批 C 前置 |
| navigationBar height 64 凭 M3 默认 | §1.1、§1.2 | 现码未写 height=默认 80，定版 80；label 改 base.labelMedium |
| 统计 L367 是消耗卡局部 spinner | §5.1、§5.3③ | 只换消耗卡骨架，不做整页 |
| 首页/空间首载判定无代码 | §5.3 | provider 补 hasLoadedFor/loadFailedFor + 三处接入判定代码 |
| SkeletonBox 每块一个 controller | §5.2 | SkeletonScope 单控制器 + Stateless SkeletonBox 完整代码，尺寸对齐密度档 |
| AI listener 被程序化赋值触发 | §8.2 | _applyingAiPrefill 守卫 + AI 值比对双保险，完整代码 |
| category/space/tags/customAttributes 无 controller | §8.4 | 逐字段清标记点表（chip onTap/onSpacePicked/共享 mixin 钩子/属性 onChanged 全点） |
| _markAiFilled source 未用、changed==0 顺序 | §8.2 | source 本就用于 SnackBar（纠偏）；先生成标记再判空写死 |
| basic_fields 无 label 行、插入点逐字段核 | §8.4 | suffixIcon/label 行/条件行三类插入点逐字段表 |
| 空状态 28 处、action 占用核对 | §4.1 | 25 组件调用+3 手写全表，4 处 action 已占、筛选空 3 处补清除 |
| 多选包装层改边距/水波纹、alpha 0.35 不在分桶 | §7 | 不加包装层，直接改 item_card 两处 color/shape，alpha 改 tintSoft 0.12 |
| （核对新增）二次预填不先撤销、restore 空串写回、网格无图占位深色同色、avatar 非统一白字 | §8.1、§8.2、§3.3、§2 | 已纠偏并给代码/实测数 |
