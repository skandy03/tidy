# 简物 Tidy · 视觉规范终稿

> 面向：UI 工程师 / 设计复核｜初版基线：v1.3.9，随版本迭代修订至 v1.13.6（2026-12-24 token 全量点检）｜Flutter 3 / Material 3
> 依据：项目早期 `tidy-UI设计评审报告` §1.5 / §1.6 / §4.1 / §4.1.1 / §4.2 的冻结契约（评审报告原件不在本仓库，本文件为契约的落地定义与后续修订记录）
> 性质：**视觉定义文件**，不含工程实现代码。所有数值均可直接转为 token 常量；token 实现见 `app/lib/theme/app_theme.dart`、`app_spacing.dart`（含 `AppSpacing` / `AppRadius`）、`app_colors.dart`、`app_text.dart`、`data_palette.dart`，过期语义单一输出见 `app/lib/domain/expiry_semantics.dart`。
> 状态：✅ 与冻结契约**零冲突**；§8「裁决事项」仅列建议性说明，无待改契约项。§9 为色板豁免清单，§10 为 v1.13.0 token 全量点检对照与实现偏差登记。
> 名称：`redesign-vision` 为历史契约名，源自 v1.3.9 的重设计提案；本文件即**现行视觉规范**，契约已落地并随版本迭代至 v1.13.6，名称沿用不再变更。
> 单一数据源：`tidy/docs/redesign-vision.md` 是唯一现行版；`ui_review/redesign-vision.md` 已归档，仅作历史对照。

---

## 0. 设计原则（5 条，带可执行阈值）

| # | 原则 | 可量化约束 |
|---|---|---|
| P1 | **温润克制，不做开发者工具** | 主色鼠尾草绿 `#3B6E5A`；单屏 primary 实色填充面积 ≤15%；大面积只用 surface 层；页内彩色种类 ≤3（primary / warning / error） |
| P2 | **一义一色， rarity 给危险** | `error` 仅用于不可逆操作与「已过期」；`warning` 仅用于「今日/即将过期」；中性色只陈述状态；**禁止 success / danger 第二套词汇** |
| P3 | **层级靠色阶，不靠阴影** | 页面 ↔ 卡片用 `surface` / `surfaceContainerLow` 两级置换；阴影只留给弹层；`outlineVariant` 1dp 仅装饰，不作唯一分隔线索 |
| P4 | **4pt 栅格 + 8 级字阶收口** | 所有间距 ∈ {4,8,12,16,24,32}；圆角 ∈ {2,4,8,12,16,999}（6 档 `AppRadius`，`xxs=2 / xs=4` 仅限极小装饰角，v1.13.1 批次 1 落地）；字号只取 §2.1 的 8 级 pin role（titleSmall 走门面）；中文行高 ≥1.45×；触控目标 ≥48dp |
| P5 | **深色不是简单反色** | 深色页面底 `#121512`、卡 `#1E221E`、正文 `#E4E7E1`；UI 中**不得出现任何 `#FFFFFF` 背景块或 `grey[300/700]` 文字** |

---

## 1. 色彩系统

### 1.1 单一数据源（先读这一节，避免双源）

| 来源 | Token | 状态 |
|---|---|---|
| **新增（唯一新增字段）** | `AppColors.warning` — ThemeExtension 中**只有这一个颜色字段** | 🆕 |
| **直接复用 Material 3 `ColorScheme`** | `primary / onPrimary / primaryContainer / onPrimaryContainer / surface / onSurface / surfaceContainerLow / onSurfaceVariant / outline / outlineVariant / error / onError / tertiary / tertiaryContainer`（14 个 pin role，§1.2）；以及由 `fromSeed` 派生的 `surfaceContainerHighest` 等辅助 role（§1.2 注、§10） | ✅ 不另建常量 |
| **新增但非颜色** | `AppSpacing`（7 项）/ `AppRadius`（4 档，批次 1 扩至 6 档）/ `AppText`（8 级 pin role + `titleSmall` 门面 + `expiry`；批次 1 补 `statNumber`）/ `AppMotion`（批次 1）/ `AppShape`（批次 2） | 🆕 工具类 |
| **数据身份色板（非主题语义）** | `AppDataPalette`（11 组身份色表 + `functionIconTint = 0.12`，§9 第 3 类） | ✅ 深浅共用 pin HEX |
| **语义单一输出** | `ExpiryLevel`（5 级）+ `ExpiryInfo { level, label, colorToken, semanticsLabel }`（§6） | ✅ 不输出 bgToken/fgToken |
| **明令禁止** | `success`、`danger`、`warningContainer`、`green`、`orange` 自定义字段；页面内 `const Color(0x…)` / `Colors.white` / `withOpacity` 手写色 | ❌ |

> 关键：色板刻意没有「成功绿」。`later` 用中性 `onSurfaceVariant`，不用绿；若新增 `success` 会把「>30 天=绿=安全」的错误语义固化进系统（评审 §4.1.1）。
> `warning` 只做文字/图标色，**不造容器色**；需要容器时用 `surfaceContainerLow` 承托，避免引入未冻结的 HEX。
> `errorContainer / onErrorContainer` 虽是 M3 标准 role，但冻结色板未给数值 → 核心组件**不依赖**它们；若确需使用，直接读 `colorScheme.errorContainer`，禁止手写 HEX。

### 1.2 完整色板（Light / Dark HEX + 预览 CSS 变量 + 语义）

CSS 变量列供 `redesign-preview.html` 与前端对齐使用，数值与 Dart token 一一对应。

| Role | Light | Dark | CSS 变量 | 语义用途 |
|---|---|---|---|---|
| `primary` | `#3B6E5A` | `#9CD5B7` | `--primary` | 主操作按钮、进度指示、选中边框、品牌图形 |
| `onPrimary` | `#FFFFFF` | `#12392A` | `--on-primary` | primary 实底上的文字/图标 |
| `primaryContainer` | `#B9F0D4` | `#265743` | `--primary-container` | 统计卡底、选中 Chip 底、头像底、空态图形底 |
| `onPrimaryContainer` | `#1C4A38` | `#B9F0D4` | `--on-primary-container` | 上述容器上的文字/图标 |
| `surface` | `#FAFAF7` | `#121512` | `--surface` | 页面底（dark）、卡片底（light）、弹层底 |
| `onSurface` | `#1A1C19` | `#E4E7E1` | `--on-surface` | 正文、物品名、标题 |
| `surfaceContainerLow` | `#F3F4EF` | `#1E221E` | `--surface-container-low` | 页面底（light）、卡片底（dark）、搜索栏/未选 Chip/输入框底、内嵌块 |
| `onSurfaceVariant` 🔒 | `#5C615A` | `#A8ADA4` | `--on-surface-variant` | 次要信息、提示文字、`later`/`unknown` 过期文案、未选 Chip 文字 |
| `outline` | `#767B73` | `#7E847B` | `--outline` | 输入框/搜索栏边框、选中态外框 |
| `outlineVariant` | `#C4C9C0` | `#3A403A` | `--outline-variant` | 1dp 分隔线、非关键装饰描边（**对比度低，不作唯一线索**） |
| `error` 🔒 | `#B3261E` | `#F2B8B5` | `--error` | 已过期文字、不可逆操作主按钮、错误态图标 |
| `onError` | `#FFFFFF` | `#410E0B` | `--on-error` | error 实底上的文字 |
| `warning` 🔒🆕 | `#9A5B00` | `#FFB74D` | `--warning` | `today` / `soon` 过期文字、未配置提示点 |
| `tertiary` | `#6A5E8C` | `#CFC4F5` | `--tertiary` | 低优先级辅助：**仅**「复制/拆分」图标与标签，不承载正文 |
| `tertiaryContainer` | `#EFE1FF` | `#3B3160` | `--tertiary-container` | tertiary 的容器底（低频，非核心路径） |
| `surfaceContainerHighest` | M3 seed 派生 | M3 seed 派生 | — | 输入框底（`inputDecorationTheme.fillColor`）、滑动动作底、内嵌块（16 处；**未 pin HEX**，见 §10 偏差登记） |

🔒 = 必须 pin 死、不得由 seed 推导的三组之一。🆕 = ThemeExtension 新增字段。
> 其余 M3 派生 role（不 pin HEX、不新增扩展字段，直接读 `colorScheme.*`）：`secondary` / `secondaryContainer` / `onSecondaryContainer` / `onTertiaryContainer` / `errorContainer` / `onErrorContainer` / `scrim`（共 21 处，详见 §10）。其中 `errorContainer / onErrorContainer` 的核心组件不依赖，若确需使用直接读 `colorScheme.errorContainer`，禁止手写 HEX。

> **pin 策略说明（非改契约）**：`ColorScheme.fromSeed(#3B6E5A)` 生成的 `onSurfaceVariant` 不保证等于 `#5C615A/#A8ADA4`，三组 HEX 的 AA 结论是对具体数值实测的，必须 pin 死——`error / onSurfaceVariant` 由 `AppTheme` 写进 `ColorScheme.copyWith(...)`，`warning` 由 `AppColors` ThemeExtension 承载（见 `app/lib/theme/app_colors.dart`）。上表的 `tertiary / tertiaryContainer` 同样已按本表数值显式 pin（防止 seed 漂移，数值与冻结表一致，不构成契约变更）。

### 1.3 三级表面分层（替代阴影的唯一方式）

| 层级 | Light | Dark | 用途 |
|---|---|---|---|
| L0 页面底 | `surfaceContainerLow` `#F3F4EF` | `surface` `#121512` | Scaffold background |
| L1 卡片 / 搜索栏 / 未选 Chip | `surface` `#FAFAF7` | `surfaceContainerLow` `#1E221E` | 物品卡、统计卡、输入框 |
| L2 内嵌块 / 占位块 | `surfaceContainerLow` `#F3F4EF` | `surface` `#121512` | 缩略图占位、进度轨道、卡片内次级格 |

> 通过 L0/L1/L2 在深浅主题下的**对称置换**，只用手上已 pin 的两个中性 HEX 就能建立清晰层级，不需要 `Colors.black12` 或任何 `withOpacity`。
> **现行实现补充**：`inputDecorationTheme.fillColor` 与 16 处内嵌块实际使用 `surfaceContainerHighest`（M3 派生，比 `surfaceContainerLow` 深一档）作为 L2 变体，属 §10 登记的偏差；新代码优先用上表 L2 口径，既有用法不强制回改。
> 阴影：默认 **0**；仅 Dialog / FAB 允许 elevation 1–2，阴影色取 `onSurface` 低透明度（由 M3 提供），不得手写 `Colors.black12`。

### 1.4 对比度校核结论（WCAG 2.1，实测值）

| 组合 | Light | Dark | 结论 |
|---|---|---|---|
| `error` 文字 / `surface` | **6.25:1** | **10.77:1** | ✅ AA 正文；与契约 6.2/10.7 一致 |
| `warning` 文字 / `surface` | **5.19:1** | **10.63:1** | ✅ AA 正文；与契约 5.2/10.6 一致 |
| `onSurfaceVariant` / `surface` | **6.06:1** | **8.04:1** | ✅ AA 正文；与契约 6.1/8.1 一致 |
| `onSurfaceVariant` / L1 卡片底 | 5.73:1 | 7.05:1 | ✅ AA |
| `warning` / L1 卡片底 | 4.91:1 | 9.31:1 | ✅ AA |
| `error` / `primaryContainer` | 5.13:1 | 4.87:1 | ✅ AA（统计卡红数值可用） |
| `primary` / `onPrimary` | 5.89:1 | 7.67:1 | ✅ AA |
| `primaryContainer` / `onPrimaryContainer` | 7.90:1 | 6.52:1 | ✅ AA |
| `surface` / `onSurface` | 16.41:1 | 14.73:1 | ✅ AAA |
| `outline` / 底 | 3.92–4.79:1 | 4.20–4.79:1 | ✅ 满足 UI 组件边界 3:1；**不可作正文** |
| `outlineVariant` / 底 | 1.61:1 | 1.73:1 | ⚠️ 仅装饰，必须配合间距/文字，禁止作唯一分隔线索 |

**否决项复核**：`today → errorContainer` 作文字色在浅/深仅约 1.2:1 / 1.1:1，❌ 维持否决。`later → green/primary` ❌ 维持禁用（暗示"安全"，对食品保质期有风险）。

### 1.5 硬编码 → 语义色迁移表（批量整改口径）

| 现有写法 | 替代 token |
|---|---|
| `Colors.grey[600]` / `[700]` | `onSurfaceVariant` |
| `Colors.grey[400]` / `[500]` | `onSurfaceVariant`（次要文字）或 `outline`（图标/边界） |
| `Colors.grey[300]` | `outlineVariant`（仅装饰）；若是"未配置"状态 → `surfaceContainerLow` 底 + `warning` 提示点 |
| `Colors.black12` / `grey.withOpacity(.1)` | 删除阴影，改 L0/L1/L2 分层；必要时 Dialog elevation |
| `Colors.white` 背景 | `surface`（L1）或 `surfaceContainerLow`（L2） |
| `Colors.red` | `error`（仅不可逆/已过期）；临期改 `warning` |
| `Colors.green` | `primary`（补货/数量操作）；**过期档位一律不用绿** |
| `Colors.blue`（编辑） | `primary` |
| `Colors.purple` | `tertiary` |
| `Colors.orange` | `warning`；错误态改 `error` |

---

## 2. 排版阶梯（中文场景）

### 2.1 8 级 pin role + 门面 + 统计等宽 + 专用 expiry

`AppText` 把 8 级 role 逐一具名（**不得只做 body/label/title 三函数**）；页面禁止裸写 `TextStyle(fontSize:)` / `Text(height:)`，`height` 只在 `AppTheme.textTheme` 里定义一次。下表 8 行即 `app/lib/theme/app_theme.dart` 中 pin 的全部 role；`titleSmall` 由 M3 派生（未在 pin 列表内），v1.11.7 起 `AppText.titleSmall` 提供具名门面供分组标题等弱一档场景使用。

| Role | 字号 | 字重 | 行高 | 中文行高比 | 字距 | 用途 |
|---|---|---|---|---|---|---|
| `displaySmall` | 36sp | 400 | 46 | 1.28 | -0.5 | 统计页核心总额/大数字（单卡独占一行时用） |
| `headlineMedium` | 28sp | 500 | 38 | 1.36 | -0.3 | 双列统计卡数值、空态大标题 |
| `titleLarge` | 22sp | 600 | 30 | 1.36 | -0.2 | 页面标题、对话框标题、空态标题 |
| `titleMedium` | 16sp | 500 | 24 | 1.50 | 0 | 物品名、卡片标题、统计卡标题（**不是万金油**） |
| `bodyLarge` | 16sp | 400 | 24 | 1.50 | 0 | 对话框正文等提档场景（v1.8.3 补的 M3 标准档） |
| `bodyMedium` | 14sp | 400 | 22 | 1.57 | 0 | 正文、过期文字、按钮文字、错误详情 |
| `bodySmall` | 12sp | 400 | 18 | 1.50 | +0.1 | 次要信息、时间戳、数量、Chip/滑动按钮文字 |
| `labelSmall` | 11sp | 500 | 16 | 1.45 | +0.3 | 徽章、角标（**不用于 Chip 与可点区域**） |
| `AppText.expiry` | 14sp | 600 / 400 | 22 | 1.57 | 0 | 5 处过期文字统一；w600 仅 expired/today，其余 w400；默认 `maxLines: 1` + `TextOverflow.ellipsis` + `Semantics(label: "过期状态：$text")`；色按 `ExpiryInfo.colorToken` 取 |
| `AppText.titleSmall`（门面） | M3 派生 | — | — | — | — | 弱一档分组标题；读 `Theme.of(context).textTheme.titleSmall!`，无独立 pin 数值 |
| `AppText.statNumber`（v1.13.1 批次 1） | 沿用消费档 | — | — | — | — | `FontFeature.tabularFigures()` 等宽数字单入口，统计卡 / 金额 / 计数专用；与 `house_members_page:477` 既有用法一致 |

> `AppText` 现共 9 个具名 role 方法（8 级 pin + `titleSmall` 门面），另有 `expiry` Widget 与 `expiryColor` 工具函数；`statNumber` 落地后为第 10 个方法。
### 2.2 中文排印约束

- 字体：系统字体栈即可（PingFang SC / Microsoft YaHei / Noto Sans CJK SC），**不打包字体**；把 `textTheme` 集中定义一次比换字体更重要。
- 中文行高不低于 1.45×，因为 CJK 字面填满 em 框；英文可用 M3 默认值，但本 App 统一以上表为准。
- 中英混排时数字用 tabular figures（等宽数字），统计卡数值滚动/刷新时不跳动。
- 超过 2 行的物品名省略，不无限增高卡片；统计大数字允许放大但 `textScaleFactor` 上限 **1.3×**，避免溢出。
- 过期文案统一 `≥14sp`（过期页已收口到 `AppText.expiry` 单一出口，跨页逐字一致）；label 必须自解释（「已过期3天」「今日过期」「5天后过期」「—」），**字重不能是唯一线索**（soon 与 today 同色）。

---

## 3. 间距 / 圆角 / 组件分层

### 3.1 AppSpacing（4pt 栅格）

| Token | 值 | 典型用法 |
|---|---|---|
| `xs` | 4 | 图标与文字最小间隙、徽章内边距 |
| `sm` | 8 | 卡片内元素间距、Chip 间距 |
| `md` | 12 | Chip 左右内边距、卡片内分组间距 |
| `lg` | 16 | 卡片内边距、页面左右安全边距 |
| `xl` | 24 | 卡片之间间距、区块间距 |
| `xxl` | 32 | 页面大区块分隔、空态上下留白 |
| `gutter` | 16 | 列表左右 gutter（与 lg 同值，语义独立，便于统一调整）；空间 / 分类 / 物品卡片列表统一套 `gutter16`，仅通栏背景条（AppBar / 面包屑条 / 底部导航）允许 0 边距（v1.13.2 批次 1 补） |

> 禁止继续新增手写 `SizedBox(height:)`；所有纵向节奏用上述 token 组合。
> v1.13.2 批次 2：`AppTheme.inputDecorationTheme.contentPadding` 纵向由裸 `14` 收敛至 `AppSpacing.md(12)`；4 处页面裸覆写（10 / 15）同步收敛，输入框统一 48dp 命中档（§4.4）。
> 扩展信息（自定义属性）文本框默认单行 `minLines: 1 / maxLines: 3`，条目间距 `md12`（v1.13.2 批次 2，详见 §4.10）。

### 3.2 AppRadius

| Token | 值 | 用途 |
|---|---|---|
| `xxs` | 2 | 进度条端点、属性色条容器（v1.13.1 批次 1 补） |
| `xs` | 4 | 小徽章、预览容器、内嵌块（v1.13.1 批次 1 补） |
| `sm` | 8 | 缩略图、小徽章、内嵌块 |
| `md` | 12 | 输入框、小卡片、家庭选中行容器 |
| `lg` | 16 | 物品卡、统计卡、对话框、弹层 |
| `pill` | 999 | 搜索栏、Chip、状态徽章、数量步进器、头像堆叠 ripple |

> 进度条端点 `batch_progress.dart:188` 已收敛至 `AppRadius.xxs`（v1.13.1 批次 1），§4.7 已同步。`ai_chat_page.dart:1493` 输入框 `24` 为组件局部形态例外，不进 token。
### 3.3 图标与描边

- 图标统一 **outlined** 风格（v1.13.1 批次 1 消除 `check_circle` / `error` / `home` 实心残留后，全库禁止新增 filled；仅 `NavigationBar.selectedIcon` 两处按 M3 规范保留 filled 表达选中语义）；尺寸阶梯 v1.14.3 已收敛至 `app/lib/theme/app_icon_size.dart` 的 `AppIconSize` 全档清单：`micro=12 / badge=14 / xs=16 / sm=18 / md=20 / lg=24 / action=28 / section=32 / feature=36 / notice=40 / empty=48 / placeholder=56 / display=64 / qr=80`。其中 `10/11→micro(12)`、`22→lg(24)` 为 ≤2dp 栅格归整，其余逐位不变；`Icon(..., size:)` 禁止任何裸数字（含阶梯外），非 Icon 参数（头像堆叠 / BoxConstraints 等）不受约束。
- 描边 1dp `outlineVariant`；选中/错误强调 2dp `primary` / `error`。
- 所有 `IconButton` 需 tooltip + SemanticsLabel，命中区 ≥48×48dp；视觉图标可 24dp，靠 padding 撑开命中区。

### 3.4 形状族（v1.13.1 批次 2 落地）

- 核心卡片与头图引入 `AppShape`（基于 Flutter 3.50.2 内置 `RoundedSuperellipseBorder`，超椭圆 n≈4，曲率连续过渡），**只换形状族、不改 `AppRadius` 数值**。
- 迁移已完成（v1.13.2 批次 2）：`AppTheme.cardTheme.shape` 切 `AppShape.card(BorderRadius.all(Radius.circular(AppRadius.lg)))`，覆盖全库 110 处继承 `cardTheme` 的 `Card`；12 处 `Card` 自身显式 `RoundedRectangleBorder` 已全部迁至 `AppShape.card`（详情页 5 处、其他页 7 处），全库 `Card` 自身无显式 RRB 残留。
- 物品卡（网格/列表）、统计卡、首页/空间页共享卡及 14 处 `ClipRRect` 头图同族切换避免角缝；另 24 行 RRB 属 Dialog / InputBorder / Button / ListTile / 卡内子容器，不在 `Card` 形状族迁移范围。
- 选中态 morph：纸张档等非 pill 选中格做 `12 → pill` 半径形变（约 0.2s，走 `AppMotion.curve`），形状本身成为选中态第二线索；`AppFilterChip` 已是 pill 保持现状。

### 3.5 动效（v1.13.1 批次 1 落地）

- 全库微交互统一经 `AppMotion` 单弹簧入口：`SpringDescription(mass: 1, stiffness: 1400, damping: 64)`，阻尼比 ≈0.86，快速到位不过冲（M3 Expressive 观感）。
- `MediaQuery.of(context).disableAnimations == true`（系统「减弱动态效果」）时回退 `Curves.linear` 直达终态；形状 morph 同此口径。
- 只换曲线源，不改既有动效时长与目标值。

---

## 4. 关键组件视觉规则

> 以下规则只定义"长什么样、什么状态"，交互时序/业务逻辑属 Phase 2/3；颜色与尺寸均引用 §1–§3 的 token。


> **v1.15.3 C4 无障碍决策记录（1.6× 门槛）**：全局 `maxTextScaleFactor` 维持 1.3（见 `utils/a11y.dart`），1.3× golden 14 张（`docs/images/a11y/scale13_*.png`，7 场景 × 深浅）先行无截断；首页 / 详情 / 录入三页 1.6× 试点与 48dp 容器改 `minHeight` 留待真机走查通过后再放宽全局上限，本版不追 1.6× 全局与 2.0×；`highContrast` 由 `a11yMediaQueryBuilder` 一处提升 outlineVariant→outline，位置选择器 / 错误态 / 分类风险项单独改 outline；`boldText` 真机确认不糊。
> **v1.15.3 D3 空间层级深度弱化决策记录**：顶部容器 chip 切换层复用 `AppFilterChip`（全部 / 一级容器），物品仍在一级；**v1.15.4 F4-② 修订：原「浏览全部层级」chip 与 AppBar 树图标重复已删（chip 双删、仅顶部图标入口），层级页本体保留**；不改空间数据模型与拖拽；详情页完整位置路径常显（`summary_sections.dart` 位置 chip `maxLines: 2` + Tooltip），长路径在 1.3×/1.6× 不溢出。


### 4.1 首页物品卡（共享 ItemCard，home/space 复用）

| 区域 | 规则 |
|---|---|
| 容器 | radius `lg16`；底 L1（`surface` / `surfaceContainerLow`）；内边距 `lg16`；卡片间距 `xl24`；gutter `gutter16` |
| 缩略图 | **实现现值 40×40dp**（§4.1 早期 64dp 为旧稿），radius `sm8`；占位底 `RemoteImage.placeholderSurface`（浅 `surfaceContainerLow` / 深 `surfaceContainerHighest`）+ `onSurfaceVariant` 图标；无圆角溢色 |
| 物品名 | `titleMedium` 16/24 w500 `onSurface`，最多 2 行 |
| 次要行 | `bodySmall` 12/18 `onSurfaceVariant`：「位置 · 数量」，与标题间距 `xs4` |
| 过期文字 | `AppText.expiry` 14sp 右对齐或次行；颜色严格按 §6 过期语义色映射（5 级） |
| 数量步进 | pill，视觉高 36dp / 命中区 48dp；底 L2，图标 `onSurfaceVariant`；+1 用 `primary` 图标，**不占整块绿底** |
| 默认态 | 无阴影，靠 L0/L1 色阶分层；可选 1dp `outlineVariant` |
| 选中态 | 底 `primaryContainer` + 2dp `primary` 边框；文字切 `onPrimaryContainer`（light 7.90:1 / dark 6.52:1） |
| 按压态 | 用 M3 InkWell 自带 state layer，不自定义颜色 |
| 禁止 | 白底、灰底文字、渐变、彩色左边条、超过 3 种颜色 |

> **v1.15.3 B4 双档表（默认舒适，设置 → 系统设置 → 通用可切紧凑）**：
> | 档位 | 缩略图 | 卡片间距 | 列表最小行高 | 网格文字 padding | 网格列数 | 缩略图点击 |
> |---|---|---|---|---|---|---|
> | 舒适（默认） | 40dp | 12dp | 72dp | 12dp | 2 列 | 可单独点开大图（命中扩 48dp） |
> | 紧凑 | 32dp | 8dp | 56dp | 8dp | 3 列 | 禁用，整卡进详情 |
>
> **v1.15.3 C2 派生色登记**：`surfaceContainerHighest` 全库实盘 37 处派生值（含 `chipTheme.backgroundColor` 与深色 `RemoteImage` 占位底）；身份色 `AppDataPalette.category` 深色双档见 `categoryDark`（明度 +10%，深底对比度 4.12~7.70）。

### 4.2 统计卡（原首页"已过期 / 即将过期"两张；v1.13.1 批次 2 已由 §4.10 四格「今日待办」摘要替代，价格模式统计卡仍沿用本节口径）

- **视觉要求：常驻可见**，不随显示模式隐藏（行为修复属 Phase 1 评审 P0；视觉侧按"应始终显示"定义）。
- 双列等宽，radius `lg16`，底 `primaryContainer`，高 ≥96dp，内边距 `lg16`，卡间距 `lg16`。
- 数值 `headlineMedium` 28/38 w500 `onPrimaryContainer`；「已过期」卡数值改 `error`（4.87:1 / 5.13:1 实测通过），**不做整块红底**。
- 标签 `bodySmall` 12/18 `onPrimaryContainer`，文案自解释（「已过期」「7天内过期」）。
- 数字变化用等宽数字，避免宽度跳动；可点击卡需 48dp 以上高度与 SemanticsLabel。

### 4.3 筛选 Chip

| 状态 | 底 | 文字 | 边框 |
|---|---|---|---|
| 未选 | L2 `surfaceContainerLow` | `onSurfaceVariant` 12sp w500（用 `bodySmall`，不用 11sp `labelSmall`） | 1dp `outlineVariant` |
| 选中 | `primaryContainer` | `onPrimaryContainer` 12sp w500 | 1dp `primary` |
| 禁用 | L2 底 | `onSurfaceVariant`（视觉降级，仍需 ≥4.5:1） | 1dp `outlineVariant` |

- 高度 40dp 视觉 / **48dp 命中区**；radius `pill999`；左右内边距 `md12`；Chip 间距 `sm8`。
- 深色态**禁止白底 + 深灰字**（§1.3 反例 2）。

### 4.4 搜索栏（深色不白条）

- 底 L1：light `#FAFAF7` / dark `#1E221E`；**任何主题下都不得是 `#FFFFFF`**。
- 高度 48dp（v1.13.2 批次 2 由 44dp 收敛，§10.3 #4 已闭环），radius `pill999`，左右内边距 `lg16`；1dp `outline` 边框（深色 `#7E847B`，4.79:1）。
- 前置搜索图标 20dp `onSurfaceVariant`；hint `onSurfaceVariant`；输入文字 `onSurface`；清除图标仅在有输入时出现。
- 聚焦态：外层 Container 边框切 2dp `primary`，底色不变；禁止聚焦时变白（v1.13.2 批次 2 已落地，`InputDecoration` 三件套关闭保持不变，避免双层边框）。

### 4.5 空态

- 居中；图形 96dp 圆形底 `primaryContainer` + 64dp outlined 图标 `onPrimaryContainer`。
- 标题 `titleLarge` 22/30 w600 `onSurface`；说明 `bodyMedium` 14/22 `onSurfaceVariant`，最多 2 行。
- 主操作 FilledButton `primary`；「筛选无结果」场景追加次要 OutlinedButton「清除筛选」（用 `onSurfaceVariant` 文字 + `outline` 边框）。
- 上下留白 `xxl32`；两种空态文案必须不同（真无数据 vs 无匹配结果）。

### 4.6 错误态（替代现橙色）

- 图标 24dp `error`，置于 48dp 圆（底 L2），**不用橙色、不用整块红底**。
- 标题 `titleMedium` 16/24 w500 `onSurface`；详情 `bodyMedium` 14/22 `onSurfaceVariant`；错误码/次要信息 `bodySmall` `onSurfaceVariant`。
- 「重试」用 FilledButton `primary`（恢复类操作不是危险操作，不用 error）；失败类反馈不自动消失。

### 4.7 进度（批量 >3 件或预计 >1s）

- 顶部线性进度：轨道高 4dp 底 L2，指示条 `primary`，端点 radius `xxs2`（v1.13.1 由裸 `2` 收敛至 `AppRadius.xxs`，与 `batch_progress.dart:188` 一致）。
- 计数 `bodySmall` 12/18 `onSurfaceVariant`：「12 / 100 件」；取消按钮 TextButton `onSurfaceVariant`。
- 不使用 SnackBar 承载进度，不遮挡列表； indeterminate 用同色条循环动画，完成即回收。

### 4.8 危险确认对话框

- 底 `surface`，radius `lg16`，遮罩用 M3 scrim（`onSurface` 低透明度），**不手写黑半透**。
- 图标 24dp `error` 置于 40dp 圆（底 L2）；标题 `titleLarge` 22/30 w600 `onSurface`。
- 正文 `bodyMedium` 14/22 `onSurfaceVariant`：**必须列出受影响对象与数量**（例：「旧相机 · 收纳箱A / 红茶叶 · 厨房」），不能只写「选中的 N 个物品」。
- 按钮高 ≥48dp：取消 TextButton `onSurfaceVariant`（默认焦点）；不可逆主按钮 FilledButton `error` / `onError`。
- error 红**只出现在这里与「已过期」文字上**；可逆操作一律不用 error。

### 4.9 滑动动作按钮（§4.2 契约的视觉侧）

| 位置 | 动作 | 底 | 文字/图标 | 性质 |
|---|---|---|---|---|
| 左 1 | `-1` | L2 `surfaceContainerLow` | `onSurfaceVariant` | 可逆（中性） |
| 左 2 | `+1` | `primaryContainer` | `onPrimaryContainer` | 可逆（主色） |
| 右 1 | 复制 | L2 `surfaceContainerLow` | `onSurfaceVariant` | 可逆（中性） |
| 右 2 | 拆分 | L2 `surfaceContainerLow` | `onSurfaceVariant` 或 `tertiary` | 可逆（低优先级辅助） |

- **恒定映射**：不随显示模式、是否过期变化；每侧最多 1–2 个。
- 危险操作「扔掉 / 彻底删除」**移出滑动**，进多选顶栏 + 详情页「更多」；若保留必须固定位置 + 二次确认。
- 触控目标 **≥48dp**（现 30~40dp 不达标）；文字 **≥12sp**（现 11px 不达标）；图标 outlined 24dp。
- `extentRatio` 固定 **0.32（2 个）/ 0.16（1 个）**（与全库现行代码一致；规范与注释此前误写 0.4 / 0.2），消灭 16 处 0.25~0.55 的跳动。
- 语义标签自解释（如「减少数量」「增加数量」「复制物品」「拆分物品」），**颜色不得是唯一编码**。
- 补货收进详情页按钮，不再作为独立色块，消除「绿在普通态=+1、过期态=补货」的语义漂移。

### 4.10 首屏「今日待办」四格摘要（v1.13.1 批次 2 落地）

- 位置：首屏 `NestedScrollView` outer header，替换原 `HomeStatisticsBanner` 两张大卡 + 购物清单卡，放在搜索栏上方；价格模式「物品总价 / 日均成本」保留在摘要下方。统计页继续承担「回顾」职责（总价 / 日均成本 / 分布），不放待办。
- 四格：已过期（`error`）/ 临期（`warning`）/ 待购（中性 `onSurfaceVariant`）/ 借出未还（中性 `onSurfaceVariant`，受 `enableLoans` 门控，关闭时收敛三格）；数字走 `AppText.statNumber`（tabular-nums）。
- 数据源：`getExpiredItems` / `getExpiringItems` / `getLowStockItemsCount`（异步）/ `LoanProvider.activeCount`（随切家加载，非阻塞）；排除 `recycle` / `trash` 空间，切家后刷新。
- 每格可点直达对应筛选页，带 `Semantics` 标签与 ≥48dp 命中区；四项全 0 折叠为单行「今天没有需要处理的物品」，避免加载态闪烁（v1.13.2 批次 1 修复被覆盖的折叠分支）。
- **L1 卡面底纹**：四格与全 0 单行、未选筛选 Chip 统一走 `AppColors.cardSurface(context)`（浅 `surface` `#FAFAF7` / 深 `surfaceContainerLow` `#1E221E`），两种主题下均比 L0 页面底亮一档；禁止用 `surfaceContainerLow` 直接承托 L1 卡面（浅色态与 L0 同色导致隐形）。

### 4.10.1 物品详情页 Card 与区块口径（v1.13.2 批次 2 落地，方案 A）

- **严格 `gutter16`**：详情页 9 张 Card 全部 `margin: EdgeInsets.zero`，仅吃外层 `ListView` 的 16dp padding；与首页物品卡 / 空间列表 / 分类管理同轴，禁止同页混排不同缩进。
- **全页无描边**：继承 `cardTheme` 的 L0/L1 色阶分层（§1.3「层级靠色阶，不靠阴影/描边」）；「数量流水」「保修状态」两处 `side: BorderSide(outlineVariant)` 已移除，禁止同页混排描边；形状族统一 `AppShape.card`。
- **内边距统一 `AppSpacing.lg`（16）**：借出/归还、周期维护由 `md12` 收敛至 `lg16`；标题图标统一 `size: 20` + `AppText.titleMedium`，数量流水保持无图标。
- **区块顺序**：展示类信息 → 借出/归还 → 保修状态 → 周期维护 → 数量流水（只读历史）→ 附件；「使用+1」归属「数量与价格」卡标题行，仅当分类绑定「使用次数」属性时显示，不挂数量流水卡。
- **扩展信息**：文本属性默认单行 `minLines: 1 / maxLines: 3`，条目间距 `md12`，输入框统一 48dp 命中档。
- **头部附件数**：头部名片封面右侧摘要区，仅当附件数 > 0 时显示 `附件 N` 胶囊（复用 `_summaryChip` 与附件区加载计数，不另发请求）；无附件 / 旧服务端隐藏 / 复制拆分场景不显示、不留空位。

### 4.11 录入渐进披露（v1.13.1 批次 2 落地）

- 默认仅露「名称 * + 位置 * + 分类（默认值）+ 数量」与前置「套用模板」按钮；封面、二级分类、追踪模式、低库存提醒、价格、标签、备注收进默认折叠组「更多详情（选填，已填 N 项）」。
- 只改呈现层级，不动字段、校验规则与提交 payload；必填仍仅名称 + 位置。
- 联动：`_scrollToFirstError` 滚动前先自动展开折叠组；模板 / 扫码 / AI 预填命中选填字段时自动展开并更新「已填 N 项」；保留「展开全部」开关照顾老用户。
- 无图兜底沿用 `ItemThumbnail` 与网格头图的「分类色 15% 淡底圆 + `CategoryIcon`」，**不引入插画资产**。

---

## 5. 深色模式反白块清单（§1.3 六个反例逐条解法）

> 表中「反例位置」的行号是初版评审（v1.3.9）时的历史快照。v1.9.12 起 `home_tab` / `stats_tab` / `profile_tab` / `space_tab` 已拆成 `*_sections/` 下的 part 文件，行号不再对应当前代码；定位时以**页面名与控件语义**为准，勿按行号找。六项修复均已落地，此表保留为判定口径。

| # | 反例位置（历史行号） | 现状 | 替代方案（token 映射） | 校核 |
|---|---|---|---|---|
| 1 | `home_tab.dart:582` 搜索栏 | `Colors.white` → 深底白条 | 底 `surfaceContainerLow` `#1E221E` + 1dp `outline` `#7E847B`；文字 `onSurface` `#E4E7E1`；hint `onSurfaceVariant` `#A8ADA4`；聚焦 2dp `primary` `#9CD5B7` | 正文 12.91:1，hint 7.05:1，边框 4.79:1 ✅ |
| 2 | `home_tab.dart:663,676` Chip | 白底 + `grey[700]` 深灰字 | 未选：底 `#1E221E` + 字 `#A8ADA4` + 1dp `outlineVariant` `#3A403A`；选中：底 `primaryContainer` `#265743` + 字 `#B9F0D4` | 未选 7.05:1，选中 6.52:1 ✅ |
| 3 | `stats_tab.dart:142` 家庭选择器 | 白色圆斑 | 圆底 `primaryContainer` `#265743` + 字 `onPrimaryContainer` `#B9F0D4`；未选中态底 `#1E221E` + 字 `#A8ADA4` | 6.52:1 / 7.05:1 ✅ |
| 4 | `profile_tab.dart:309` 未配置状态 | `Colors.grey[300]` 浅灰块 | 底 `surfaceContainerLow` `#1E221E` + 字 `onSurfaceVariant` `#A8ADA4`，前置 6dp `warning` `#FFB74D` 圆点 + 文案「未配置」 | 文字 7.05:1，提示点 9.31:1 ✅ |
| 5 | `main.dart:335,357,413` 启动页 | 白底 / 黑半透 → 启动白闪 | 底 `surface` `#121512`；品牌图 `primaryContainer` + `onPrimaryContainer`；文案 `onSurface`；遮罩用 scrim，**不手写 `Colors.black54`**；启动页与 App 使用同一套 theme token，从首帧即深色 | 文字 14.73:1 ✅ |
| 6 | `error_state_view.dart:37,42,51` 错误态 | 橙色，语义错位 | 图标/文字改 `error` `#F2B8B5`；底 L2 `#1E221E`；重试按钮 `primary` `#9CD5B7` / `onPrimary` `#12392A`；**彻底移除 orange** | 错误 9.31:1（L2 底），按钮 7.67:1 ✅ |

**通用禁令（深色 & 浅色均适用）**：`Colors.white` 背景、`Colors.grey[300/400/500/600/700]` 文字/底、`Colors.black12` 阴影、裸 `Color(0x…)`、手写 `withOpacity/withValues` 改色、渐变统计卡。违反任一项即视为回归。

---

## 6. 过期语义色映射（复述冻结契约，供组件直接引用）

| level | token | Light | Dark | 字重 | 文案 |
|---|---|---|---|---|---|
| `expired` | `error` 🔒 | `#B3261E` | `#F2B8B5` | w600 | `已过期N天` |
| `today` | `warning` 🔒🆕 | `#9A5B00` | `#FFB74D` | w600 | `今日过期` |
| `soon` | `warning` 🔒🆕 | 同上 | 同上 | w400 | `N天后过期` |
| `later` | `onSurfaceVariant` 🔒 | `#5C615A` | `#A8ADA4` | w400 | `N天后过期` |
| `unknown` | `onSurfaceVariant` 🔒 | 同上 | 同上 | w400 | `—` |

- 输出单字段 `{ level, label, colorToken }`；5 处消费方只用 `TextStyle(color:)`，无 bgToken/fgToken。
- 字重由 `AppText.expiry` 按 level 派生，**不作为第 4 个数据字段**。
- `later` 禁用绿色；`soon/today` 同色相靠 label 自解释，字重不是唯一线索。

---

## 7. 交付检查清单（视觉验收）

- [ ] 主色由默认蓝 → `#3B6E5A`；浅/深各截 5 个主页面，肉眼无白块、无深灰字。
- [ ] 三组 pin 色（error / warning / onSurfaceVariant）在 Light/Dark 均与本表 HEX 完全一致。
- [ ] ThemeExtension 只有 `warning` 一个颜色字段；无 `success` / `danger`。
- [ ] `AppText` 具名 8 级 pin role + `titleSmall` 门面 + `AppText.expiry`（+ `AppText.statNumber`）；页面无裸 `fontSize:` / `Text(height:)` 新增。
- [ ] 间距全部来自 4pt 栅格；圆角全部来自 6 档 `AppRadius`（`xxs=2 / xs=4` 仅限极小装饰角）；卡片无阴影。
- [ ] 图标为 outlined 族（无新增 filled）；统计 / 金额数字走 `AppText.statNumber`。
- [ ] 核心卡与头图走 `AppShape` 超椭圆同族；动效经 `AppMotion`，系统减弱动效时直达终态。
- [ ] 身份色仅走 `AppDataPalette`；功能图标淡底 alpha 统一 `functionIconTint = 0.12`；折叠字段报错时自动展开。
- [ ] 滑动按钮 ≥48dp / 文字 ≥12sp / 映射恒定 / error 不在可逆操作上。
- [ ] 5 处过期文案与颜色一致；「无日期」显示「—」而非空白。
- [ ] 危险确认列出受影响对象与数量；主按钮 error、取消为默认焦点。

---

## 8. 裁决事项

**无契约冲突，无待裁决项。** 以下两点为说明性备注，不要求修改契约：

1. §1.2 中 `tertiary / tertiaryContainer` 已按冻结表数值显式 pin（防止 `fromSeed` 漂移，数值与冻结表一致，非契约变更）；三组必 pin 色（`error / onSurfaceVariant / warning`）仍是硬约束，tertiary 仅用于低优先级图标，不影响 AA 结论。
2. 阈值默认 30→7、无日期显示「—」属工程报告 §4.1 已标记的行为变更，本视觉规范按契约文案设计，不重复裁决。

---

## 9. 色板豁免清单（v1.9.10 C4 新增）

以下六类**不是**主题语义色、也不参与「页内彩色 ≤3」「禁裸色/禁白块」契约的判定。
列此清单是为了避免每轮点检把它们重复报成视觉回归——它们各自有明确的存在理由与边界。

| # | 豁免项 | 为什么豁免 | 边界（不得越界） |
|---|---|---|---|
| 1 | 相机 / 扫描覆盖层 | 相机取景、扫描框属系统级覆盖 UI，需高对比半透黑板保证取景可辨，非 App 主题 surface | 仅限扫描/相机页面覆盖层；不得外溢到普通页面 scrim |
| 2 | 图片预览 scrim | 大图预览的背景压暗用 scrim（`onSurface` 低透明度），是模态遮罩而非背景色块 | 只用 scrim，不手写 `Colors.black54/black26`；不用于非模态场景 |
| 3 | 数据身份色板（`AppDataPalette`） | 11 组：`category`（11 类 + fallback）、`attributeType`（6 类 + fallback）、`modelType`（2）、`entryMode`（4）、`memberAvatar`（6）、`ownerBadge`、`functionIcon`（3）、`sectionIconGreen`、`functionIconTint`、`tintSubtle`、`tintSoft`、`activityAction`（role 名分桶）、`chartSeries`（10）；表达「类型身份」，深浅共用 pin HEX，类似图表分类色 | 不进 `AppColors` 扩展、不与语义色混用；语义语境（错误/警告/主操作）仍读 `colorScheme`；`activityAction` 存 role 名而非 HEX，消费方解析到 `colorScheme.*` / `AppColors.warning` |
| 4 | 印刷卡 / 标签导出 | 热敏标签、打印卡片面向物理印刷，需固定墨色与尺寸，不随 App 深浅主题变化 | 仅限导出/打印输出物；屏内预览卡仍走主题 token |
| 5 | 功能图标身份色 | 分享/导入/备份（`functionIcon`）、屋主星标（`ownerBadge`）、功能分区图标绿（`sectionIconGreen`）属身份色，同第 3 类 | 容器一律 `surfaceContainerLow` 承托，不 pin 淡底 HEX（深色下会成白块，违反 P5）；淡底分桶统一走 `AppDataPalette.tintSubtle` = 0.10 / `functionIconTint` = 0.12 / `tintSoft` = 0.15（v1.13.2 批次 3） |
| 6 | 图片编辑浮层控件（v1.11.8 N-P3-5 新增） | 裁剪/旋转/删除/关闭等浮于任意亮度照片之上的控制钮圆底，需不透明深底（`Colors.black54`）保证图标可辨，主题 token 不适配 | 仅限图片预览/编辑浮层内的控件圆底；不得外溢到普通页面，不得新增 `black54` 用法 |

> 判定口径：上述豁免只针对**颜色来源**；字号、间距、圆角、对比度等其它契约仍全部适用。
>
> **v1.13.2 批次 3 `withValues(alpha:)` 登记**：全库 38 处中 23 处业务淡底已收敛至三档 `AppDataPalette` token；保留 15 处裸数字——第 1 类相机/扫描覆盖层 4 处（`barcode_scanner_page.dart:516/:578/:738/:823`）、扫码浮层 1 处（`invite_scanner_page.dart:67`）、设计灰底 1 处（`server_settings_page.dart:534`）、聊天气泡与徽标设计值 5 处（`ai_chat_page.dart:1264`、`ai_provider_detail_page.dart:568/:571`、`barcode_settings_page.dart:387/:390`），以及 4 处设计值（`space_cards.dart:340` 0.2、`family_ai_card.dart:724` 0.4、`inventory_check_page.dart:640` 与 `server_connection_page.dart:439` 0.5）；由 `test/data_palette_test.dart` 静态断言守住，不新增裸数字。

---

## 10. v1.13.0 token 全量点检对照与实现偏差登记（2026-12-24）

> 对 `app/lib/theme/` 全部 5 个文件与 `app/lib/domain/expiry_semantics.dart` 逐项扫描，并与 §1–§7 逐位比对。
> 结论：**所有已定义 pin 数值与规范逐位一致**，规范缺口集中在「未登记的 token / 派生 role」与「实现偏离契约」，登记如下。

### 10.1 token 单一数据源清单

| 文件 | 导出 token / 定义 | 引用文件数 | 规范章节 |
|---|---|---|---|
| `app_theme.dart` | `AppTheme.seed`、`lightPageBackground` / `darkPageBackground` / `pageBackground`、8 级 `textTheme`、14 个 pin `ColorScheme` role、`cardTheme`、`inputDecorationTheme` | 4 | §1.2 / §1.3 / §2.1 / §3.2 |

> **v1.14.3 组件字阶补充（R13 / 顶栏字阶点检）**：`AppTheme.build` 中 `appBarTheme / snackBarTheme / dialogTheme / chipTheme` 的文本样式统一取已 merge 中文行高与字体的 `textTheme`（即 §2.1 8 级 pin 字阶），**禁止回退 `base.textTheme`**（M3 默认英文字体与行高是 R12② 豆腐块的本体根因）。其中 `appBarTheme.titleTextStyle` 固定取 `textTheme.titleLarge`（22sp / w600 / 行高30 / 字距 -0.2，§2.1「页面标题」），**禁止用 `titleMedium` 16sp**；`snackBarTheme.contentTextStyle` 保留 `onInverseSurface` 色。
| `app_colors.dart` | `AppColors` ThemeExtension（唯一字段 `warning`）、`of(context)` 兜底 light | 21 | §1.1 / §1.2 / §6 |
| `app_spacing.dart` | `AppSpacing`（6 档 + `gutter`）、`AppRadius`（4 档，批次 1 扩 6 档） | 92 / 67 | §3.1 / §3.2 |
| `app_text.dart` | 9 个 role 方法、`expiry` Widget、`expiryColor` | 89 | §2.1 / §6 |
| `data_palette.dart` | `AppDataPalette` 11 组身份色与 `functionIconTint = 0.12` | 12 | §1.1 / §9 第 3、5 类 |
| `expiry_semantics.dart` | `ExpiryLevel`（5 级）、`ExpiryInfo`、`isExpiredByCalendarDay` | — | §6 |

### 10.2 已核验一致项（逐位比对，零差异）

- 14 个 pin `ColorScheme` role + `AppColors.warning` 的 Light/Dark HEX（§1.2 表 15 行）与 `AppTheme.build` / `AppColors.light` / `AppColors.dark` 逐位一致。
- 8 级 `textTheme`（字号 / 行高 / 字重 / 字距）与 §2.1 表逐位一致；中文行高比均 ≥1.45×。
- `AppSpacing` 7 项、`AppRadius` 4 项与 §3.1 / §3.2 表一致。
- `ExpiryLevel` 5 级与 `ExpiryInfo.colorToken` 三色收敛（`error / warning / onSurfaceVariant`）与 §6 一致。

### 10.3 实现偏差登记（不视为契约变更，逐条收敛）

| # | 偏差 | 现行实现 | 契约口径 / 处理 |
|---|---|---|---|
| 1 | `surfaceContainerHighest` 未在 §1.2 色板表登记 | `AppTheme.inputDecorationTheme.fillColor` + 15 处页面，共 16 处 | 本次已补入 §1.2 与 §1.3 注；M3 派生未 pin HEX，新代码优先用 L2 `surfaceContainerLow`，既有用法不强制回改 |
| 2 | 其余 8 个 M3 派生 role 未登记 | `secondary` 4 / `errorContainer` 4 / `onTertiaryContainer` 4 / `onSecondaryContainer` 3 / `secondaryContainer` 2 / `onErrorContainer` 2 / `scrim` 2 | 本次在 §1.2 注登记，一律读 `colorScheme.*`、不 pin HEX、不新增扩展字段 |
| 3 | 输入框 `contentPadding` 纵向 14dp 非 4pt 栅格 | — | v1.13.2 批次 2 已收敛至 `AppSpacing.md(12)`，4 处裸覆写同步改 12；48dp 命中档不变，§3.1 例外登记已移除 |
| 4 | 搜索栏高度与聚焦态不符 §4.4 | — | v1.13.2 批次 2 已收敛至 48dp + 聚焦 2dp `primary`（底色不变），§4.4 差异标注已移除 |
| 5 | 进度条端点半径不符 §4.7 | `batch_progress.dart:188` 裸 `2`，§4.7 原写 `sm8` | v1.13.1 批次 1 已统一到 `AppRadius.xxs = 2` 并同步 §4.7 |
| 6 | `withValues(alpha:)` 派生淡底 | — | v1.13.2 批次 3 已收敛 23 处至 `AppDataPalette.tintSubtle(0.10)` / `functionIconTint(0.12)` / `tintSoft(0.15)`；余 15 处逐条登记 §9 豁免与设计值，单测断言守住 |
| 7 | 非 theme 目录的 8 处裸 `Color(0x…)` | 相机覆盖层 1、头像描边 1、二维码标签卡 6 | 前两项属 §9 第 1 / 3 类豁免；二维码标签卡属 §9 第 4 类印刷卡豁免 |
| 8 | `ui_review/redesign-preview.html` CSS 变量表未同步 | 仅 16 个变量，未含 `surfaceContainerHighest` 等派生 role | 归 `ui_review/` 归档物，不再随现行规范维护 |

## 十一、v1.15.0 V8 组件治理（共享组件边界 · 抽象四条件 · token 五问 · 读屏验收）

> 本节省为「组件与无障碍治理条款」，不新增视觉 token；后续版本按本节验收，新代码不得绕过。

### 11.1 九类共享组件边界清单

| # | 组件 | 位置 | 允许职责（边界内） | 禁止（边界外） |
|---|---|---|---|---|
| 1 | 卡片容器 `Card` + `AppShape.card` | `theme/app_shape.dart` / `app_colors.dart` | 统一圆角、描边、L1 卡面底（`AppColors.cardSurface`） | 单页自带阴影 / 圆角 / 底色覆写 |
| 2 | 分节头 `AppSectionTitle` | `widgets/app_section_title.dart` | 图标 + 标题 + 副标题一行 | 卡头内嵌业务按钮（动作放 trailing） |
| 3 | 物品卡 `ItemCard`（列表 / 网格 / 三态） | `widgets/item_card.dart` | 每行唯一状态标记（借出中 > 过期文案）、数量角标、空间 badge | 卡内硬编码跳转；卡内直接改 provider |
| 4 | 筛选片 `AppFilterChip` | `widgets/app_filter_chip.dart` | 选中 / 未选态、计数角标 | 裸 `Chip` / `FilterChip`（`d7_visual_guard_test` 禁止） |
| 5 | 空态 / 错误态 `ErrorStateView` | `widgets/error_state_view.dart` | 图标 + 主文案 + 说明 + 可选主按钮 | 各页自绘空态插图与文案分叉 |
| 6 | 危险确认 `showActionConfirmDialog` | `widgets/danger_confirm_dialog.dart` | 标题 + 影响对象与数量 + 主按钮（danger 前置 error 图标） | 直接 `showDialog` 拼删除确认 |
| 7 | 数量 / 价格输入组 | `pages/item/detail_sections/quantity_fields.dart` | 数量、低库存阈值、价格（含步进） | 复制一份步进按钮 |
| 8 | 成员头像 `MemberAvatar` | `widgets/member_avatar.dart` | 服务端头像 > 本地头像 > 首字母彩圆三级回落 | 各页自拼 `CircleAvatar` |
| 9 | 状态词表 `StatusVocabulary` | `theme/status_vocabulary.dart` | 五态（已过期 / 临期 / 借出 / 待购 / 盘点）的颜色 / 文案 / 图标唯一来源 | 页面内再写死 `'借出中'`、`'进行中'` 等状态字面量 |

### 11.2 抽象四条件（四条同时满足才允许抽成共享组件）

1. **两处以上真实调用**（规划中的、假设中的不算）；
2. **交互语义一致**（同样的点按 / 长按 / 滑动 / 确认手势）；
3. **视觉 token 可完全表达**（不靠单页特例覆写或 `!` 断言）；
4. **有回归守卫**（`d7_visual_guard_test` 静态断言或 Golden 至少一项覆盖）。

### 11.3 token 新增五问（任答「否」就不新增）

1. 现有 `ColorScheme` role 或 `AppColors` 扩展能否表达？
2. 是否出现第三种取值（明 / 暗两套之外）？
3. 是否必须 pin HEX（派生色一律不 pin）？
4. 是否影响既有对比度阈值（浅页底 ≥3.4:1 / 纯白 ≥3.8:1 / 深底 ≥3.0:1）？
5. 是否有守卫测试（d7 / 对比度 / Golden）？

### 11.4 TalkBack 焦点顺序与动态数字读屏验收条款

- 焦点顺序按视觉阅读顺序：卡头 → 主信息 → 状态 → 动作；`MergeSemantics` 只包同一语义单元；
- 动态数字（数量 / 借出 / 待购 / 统计）必须带单位或量词，如「可用 3 件」而非裸「3」；
- 状态不能只靠颜色：颜色 / 图标 / 文案三要素至少两项在视觉上同时可见，读屏 `semanticsLabel` 必须给出完整状态短语；
- 可点卡片读屏需报「是什么 + 当前状态 + 点击后果」（例：`所在位置：储物间 / 第二层，点击直达空间`）；
- 验收：新增或改动的状态类 UI，须在测试中断言 `Semantics` 文案存在（范式见 `status_vocabulary_test.dart` / `activity_red_dot_test.dart`）。

---

*本文件为视觉设计产出；token 工程实现（`app/lib/theme/` 下的 `app_theme.dart` / `app_spacing.dart`（含 `AppSpacing` 与 `AppRadius`）/ `app_colors.dart` / `app_text.dart` / `data_palette.dart`）已随版本落地，v1.11.7 补 `titleSmall` 门面、v1.11.8 补 §9 第 6 类豁免、v1.13.0 补 §10 token 全量点检与偏差登记；v1.13.1 批次 1/2、v1.13.2 批次 1/2/3 均已落地并移除「规划」标注。*
