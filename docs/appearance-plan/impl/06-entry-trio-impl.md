# 06 录入三件套实施：落点明示 / AI 确认卡 / 识图置信 / 扫码真实化

基线：HEAD `e10c503`，v1.15.4+127。只读核对，未改代码、未运行代码。概念图：`images/pages/entry.webp`、`ai-chat.webp`、`ai-vision.webp`、`scanner.webp`。
> **点检修订（2026-12-31）**：落点条数据源更正（contextSpaceId 在入口页恒空）、确认卡补全字段与图片删除问题、识图改卡的导航栈、扫码三面更正与 scanWindow 坐标。静态核对，未编译。
> **二次点检修订（2026-12-31）**：逐行复核行号/符号（多处行号偏差已改，见各节）、代码段按可编译标准重写（原落点条与 scanWindow 代码段不可直接落码）、补遗漏分支（订单导入/扫码标签的落点假承诺、对话图片生命周期全链、confidence 第三条 prompt/解析链与正则兜底污染、识图无模型卡死、lookup 模式扫 QR、手输短码归一化）、与 impl/00 的批次映射和冲突对齐（§五）。

先说清两件已落地、不要重做：① 识图裁剪/旋转后「识别」按钮不可达的死路已在 v1.13.15 M11 修复（`ai_vision_scan_page.dart:304-340` `_buildActionButtons`，`showRecognize` 在 L309，有图且未处理就显示识别按钮）；② 扫码成功触觉已在 v1.15.4 W4 落地（`barcode_scanner_page.dart:123` `HapticFeedback.selectionClick()`）。本文件做的是其余四件。

文件账（二次点检修订补全）：`add_tab.dart` 573 行、`ai_chat_page.dart` 1608 行、`ai_vision_scan_page.dart` 970 行、`barcode_scanner_page.dart` 918 行、`entry_defaults_store.dart` 55 行、`item_form_page.dart` 840 行；另有三处本文件必须连带改的：`form_sections/ai_prefill.dart` 595 行（三路预填 `_applyBarcodeResult:105`/`_applyVisionResult:233`/`_applyChatResult:385`）、`form_sections/vision_flow.dart` 331 行（表单内识图 prompt L183 起 + 表单内扫码入口 L317-330）、`item_form_page.dart:630-720`（表单内识图第三套解析 `_parseAiVisionResponse/_parseVisionResultFromJson/_parseVisionResultFromKeyValue`）。`mobile_scanner` pubspec `^7.1.0`、lock 锁定 **7.5.0**，API 以锁定版为准。

---

## 一、录入落点明示（「将存入 厨房 · 冰箱」）

### 现状
- 录入 Tab（`add_tab.dart:76-160` build；二次点检修订：原文写 76-170，实际 `_buildEntryCards` 从 L164 起）只有标题「选择录入方式」（L143-146）+ 五张入口卡（vision/chat/barcode/order/manual，L174-213），用户点进去之前不知道物品会落到哪个空间。标题下现有间距 `AppSpacing.xl - AppSpacing.xs`（L147），下方是 `Expanded + ListView`（L148-154）；L135 注释写明五卡约 582dp 一屏全见是刻意收紧的结果——**插入落点条约占 40dp，会把小屏/大字号下的一屏全见顶成滚动**，须同时把 L147 间距降到 `AppSpacing.md` 并在 360×640、textScale 1.3 下验（二次点检修订补）。
- 落点逻辑在表单 `_initializeDefaults`（`item_form_page.dart:273-340`）：空间页上下文（`_resolveContextSpace` L347-356，整批固定，L306-314 写入 `_selectedSpaceId`/`_pinnedSpace`/`store.contextSpaceId`）> 上一件实际保存位置（`EntryDefaultsStore.spaceId`，同家庭，L315-324，带 `_spaceCarryoverBanner`）> 无默认（用户手选）。`_pinnedSpace` 只防 AI 结果覆盖（`ai_prefill.dart:416` 一带），用户仍可在表单改位置——落点是**默认值不是保证**，文案口径见下。
- `EntryDefaultsStore`（55 行）只有 id，没有名称；空间名要经 `SpaceProvider.getSpaceById` 解析（表单内 L350、L362 两处同款）。`Space` 模型有 `parentId`（`models.dart:157` 起），`SpaceProvider.getSpacePath(space, includeSelf: true)` 已存在（`space_provider.dart:359-364`），分隔符是 `' - '` 不是概念图的「·」——显示「厨房 - 冰箱」或在落点条内替换分隔符，二选一写死，不要两处各拼一份（二次点检修订）。

### 改法
⚠️ **数据源（点检更正，二次点检复核成立）**：`contextSpaceId` 只在表单初始化时写入（item_form_page.dart:312），且手动/扫码/识图/对话四个入口点击先 `beginBatch()` 清空（add_tab.dart:454,472,530,565），所以录入 Tab 上读它**恒为 null**。真实上下文是 `SpaceProvider.currentSpace`（空间页下钻层级，`space_provider.dart:26`），表单 `_resolveContextSpace` 正是读它并做家庭/特殊空间校验。落点条必须复用同一判定，抽共用函数供表单与落点条同源，防口径漂移。

⚠️ **二次点检修订：原代码段不可落码**——它读 `store.contextSpaceId`（恒空，确定态永不显示），且 `add_tab.dart` 未 import `space_provider.dart`。下面是重写后的共用组件（新文件 `widgets/entry_destination_bar.dart`），判定与 `_resolveContextSpace` 逐条对齐：currentSpace 非空、经 `getSpaceById` 取新鲜对象、属当前家庭、type 非 trash/recycle（pending 允许，与表单一致）：

```dart
// widgets/entry_destination_bar.dart
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart' as models;
import '../providers/house_provider.dart';
import '../providers/space_provider.dart';
import '../theme/app_icon_size.dart';
import '../theme/app_spacing.dart';
import '../theme/app_text.dart';

/// 与 item_form_page._resolveContextSpace 同口径的落点判定（抽共用后表单改调此函数）。
models.Space? resolveEntryContextSpace(
    SpaceProvider spaceProvider, String? houseId) {
  if (houseId == null) return null;
  final current = spaceProvider.currentSpace;
  if (current == null) return null;
  final fresh = spaceProvider.getSpaceById(current.id);
  if (fresh == null || fresh.houseId != houseId) return null;
  if (fresh.type == 'trash' || fresh.type == 'recycle') return null;
  return fresh;
}

class EntryDestinationBar extends StatelessWidget {
  const EntryDestinationBar({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final spaceProvider = context.watch<SpaceProvider>();
    final houseId = context.watch<HouseProvider>().currentHouse?.id;
    final space = resolveEntryContextSpace(spaceProvider, houseId);
    final text = space == null
        ? '录入时选择存放位置'
        : '默认存入 ${spaceProvider.getSpacePath(space, includeSelf: true)}，可在表单修改';
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md, vertical: AppSpacing.sm),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.place_outlined, size: AppIconSize.sm, color: cs.primary),
        const SizedBox(width: AppSpacing.xs),
        Flexible(
            child: Text(text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.bodySmall(context)
                    .copyWith(color: cs.onSurfaceVariant))),
      ]),
    );
  }
}
```

接入点：`add_tab.dart` 标题（L143-146）之后插入 `const SizedBox(height: AppSpacing.md), const EntryDestinationBar(),` 并把原 L147 间距改 `AppSpacing.md`。`add_tab.dart` 已 import house_provider（L14），只差新组件 import。文案两态：确定态「默认存入 {路径}，可在表单修改」；中性态「录入时选择存放位置」，不假装知道落点。上一件位置沿用发生在表单内，入口页不承诺。

⚠️ **二次点检修订：确定态对五入口中的两类是假承诺，原文只提了 AI 对话一处。**
1. **订单导入**（add_tab L445-452 `_navigateToOrderImport`，唯一不 `beginBatch()` 的入口）批量落 pending（`order_batch_preview_page.dart:145-152`），与 currentSpace 无关。
2. **扫码标签/深链/move**：lookup 扫 bind/深链是跳转详情/切空间 Tab（barcode_scanner_page.dart:333-431），move 是移库，都不「存入」currentSpace；只有商品条码进表单才走表单落点。
3. **AI 对话「确认入库」**位置来自 `result.location` 文本匹配、匹配不到落 pending/首个非 trash 空间（ai_chat_page.dart:905 起 `_confirmAndSave`，位置匹配约 L974-1000），**完全不读 currentSpace**；且兜底 `spaces.where((s) => s.type != 'trash')` 把 recycle 也算进来（现存口径问题，改时一并排除 recycle）。走「改一下」进表单则 `_pinnedSpace` 保护 currentSpace（ai_prefill L416）。

处理：落点条文案已用「默认存入…可在表单修改」收口手动/识图/扫码商品/对话改表单四路；订单导入与扫码标签两路在各自页面已有明确去向，不在落点条逐项声明（否则条文案不可读），但验收时须确认产品接受这一口径——若不接受，落点条只能挂在手动入口卡下而非 Tab 顶部。对话页单独处理：**不要在对话页顶部挂确定态落点条**；改为确认卡内明示最终匹配位置（见 §二，抽 `_resolveConfirmSpace(result)` 供卡片预览与 `_confirmAndSave` 共用：location 匹配 > currentSpace 合法值 > pending > 首个普通空间；确认时重算，空间已被删/改名则以重算结果为准并在成功消息里报出实际落点）。识图页可挂落点条（进表单走同一逻辑），但识图页目前未 import space_provider（已 import house_provider L20），补 import；对话页两者都已 import（L16-17）。

### 状态分支（二次点检修订补全）
- 无当前家庭（currentHouse null）：中性态，不崩。
- 切家庭：`loadSpaces` 清 currentSpace（space_provider.dart:56），落点条自动回中性态；切服务器 `resetForServerSwitch` 同理。
- currentSpace 已被删/属他家庭/type 为 trash/recycle：`resolveEntryContextSpace` 返回 null，中性态（与表单行为一致）。
- 只读角色：AddTab 的 canEdit 分支（L98）在前，天然不显示；但**对话页/识图页没有 canEdit 拦截**——对话页 viewerBlocked 只拦家庭公用线路（ai_chat_page.dart:111-119、1224-1231），本机模型下只读成员仍可进对话且 `_confirmAndSave` 无 canEdit 校验；识图页完全无 viewer 校验。落点条挂到这两页前先确认这是既有口径还是要顺手补拦，不要默认「天然覆盖」。
- 长路径：单行省略号已在代码段内；Semantics 读屏文案与可见文案一致即可，不另加。

### 验收
空间页下钻进录入 Tab 显示「默认存入 X - Y，可在表单修改」；从 Tab 栏直达显示中性文案；切家庭/删空间后回中性态；只读角色页不显示；360×640 与 textScale 1.3 下五卡仍一屏或可接受滚动（与 L135 的 E1 收紧口径对账）。

---

## 二、AI 结构化确认卡 +「AI 猜的」角标

### 现状（行号二次点检修订）
- 对话页识别结果是纯文本气泡：`_formatResultMessage`（`ai_chat_page.dart:180-200`，原文写 185-201）把字段拼成多行文本，末尾「请确认信息是否正确」；确认/修改/放弃三键在底部 `_buildConfirmBar`（L1372-1441，原文写约 1370-1440），文案现为「确认/修改/放弃」。
- 用户图片消息显示字面量 `[图片]`（L134-138）。
- 失败后输入框已清空（L140 `_textController.clear()` 在发送前），重试要重打；`_sendMessage`（L83-178）无参数，读 `_textController` 与 `_compressedImagePath`（发送时 L145-149 清空后者）。
- `VisionScanResult`（`ai_vision_scan_page.dart:925-970`）无置信字段、无字段来源标记；识图与对话共用此模型，另有表单内识图第三个构造点（item_form_page.dart:666、703）与对话构造点（ai_chat_page.dart:623）、识图构造点（ai_vision_scan_page.dart:858、905），共 **5 处构造**，加字段时逐处对账（有默认值则不强制改，但 confidence 填充点见第 2 步）。

### 改法（分两步，先呈现后模型）

**第 1 步：确认卡替换文本气泡（不动模型）。**
`_ChatMessage`（L1598-1608）加可选字段 `final VisionScanResult? result; final String? imagePath;` 及处理状态（见下）。`_addAiMessage(String)`（L67-69）扩可选命名参数 `result`；`_addUserMessage`（L63-65）扩 `imagePath`。成功分支（L163-165）改为 `_addAiMessage('', result: result)`；`_buildMessageBubble`（L1284 起）开头分支：`if (message.result != null) return _buildResultCard(message);`（须在 isSystem 分支之后或之前写死顺序，result 消息 isSystem 恒 false）。

⚠️ **二次点检修订：原卡片代码段三处粗略。** ① rows 漏 8 个字段（manufacturer/color/productionDate/shelfLife/purchaseDate/warrantyPeriod/warrantyExpireDate/description），`_formatResultMessage` 都展示，删掉等于确认前看不全；② 卡片无宽度约束/对齐，气泡是 `Align(centerLeft) + maxWidth 0.8`（L1310-1316），卡片须同款，否则满宽贴边；③ 无处理状态，历史卡片与待确认卡片无区别。下面是补全版（字段顺序与 `_formatResultMessage` 一致，分类与二级分类分行不合并，避免与现展示口径漂移；单价沿用现「x元」还是改「¥x.xx」二选一，下例取 ¥ 两位小数，与表单价格口径对齐时确认）：

```dart
Widget _buildResultCard(_ChatMessage message) {
  final r = message.result!;
  final cs = Theme.of(context).colorScheme;
  final rows = <(String, String)>[
    if (r.name.isNotEmpty) ('名称', r.name),
    if (r.category.isNotEmpty) ('分类', r.category),
    if (r.subcategory.isNotEmpty) ('二级分类', r.subcategory),
    if (r.brand.isNotEmpty) ('品牌', r.brand),
    if (r.manufacturer.isNotEmpty) ('厂商', r.manufacturer),
    if (r.spec.isNotEmpty) ('规格', r.spec),
    if (r.color.isNotEmpty) ('颜色', r.color),
    if (r.price != null) ('单价', '¥${r.price!.toStringAsFixed(2)}'),
    if (r.quantity != null) ('数量', '${r.quantity}${r.unit ?? '件'}'),
    if (r.location?.isNotEmpty ?? false) ('位置', r.location!),
    if (r.productionDate?.isNotEmpty ?? false) ('生产日期', r.productionDate!),
    if (r.shelfLife?.isNotEmpty ?? false) ('保质期', r.shelfLife!),
    if (r.expireDate?.isNotEmpty ?? false) ('过期日期', r.expireDate!),
    if (r.purchaseDate?.isNotEmpty ?? false) ('购买日期', r.purchaseDate!),
    if (r.warrantyPeriod?.isNotEmpty ?? false) ('保修期', r.warrantyPeriod!),
    if (r.warrantyExpireDate?.isNotEmpty ?? false)
      ('过保日期', r.warrantyExpireDate!),
    if (r.description.isNotEmpty) ('描述', r.description),
    // 二次点检修订：最终落点行，数据源 _resolveConfirmSpace（§一），
    // 与 _confirmAndSave 共用同一函数，卡上写哪就存哪。
    ('将存入', _confirmSpaceLabel(r)),
  ];
  final handled = message.handledLabel; // null=待确认；'已入库'/'已放弃'/'已跳转已有物品'
  return Align(
    alignment: Alignment.centerLeft,
    child: Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      constraints:
          BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.8),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('识别结果', style: AppText.titleSmall(context)),
          const SizedBox(width: AppSpacing.sm),
          _aiGuessBadge(context),
          if (handled != null) ...[
            const SizedBox(width: AppSpacing.sm),
            Text(handled,
                style: AppText.bodySmall(context)
                    .copyWith(color: cs.onSurfaceVariant)),
          ],
        ]),
        const SizedBox(height: AppSpacing.sm),
        for (final (k, v) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                      width: 64,
                      child: Text(k,
                          style: AppText.bodySmall(context)
                              .copyWith(color: cs.onSurfaceVariant))),
                  Expanded(child: Text(v, style: AppText.bodyMedium(context))),
                ]),
          ),
      ]),
    ),
  );
}
```

`_aiGuessBadge` 沿用原文代码段（tertiaryContainer 底 + onTertiaryContainer 字，与 impl/00「AI 来源标记色 tertiary、不用 warning」一致），可编译，无需改。标签列宽原文 48dp 装不下「生产日期/过保日期」四字，上例改 64。`rows` 全空分支：name/category 在解析层有兜底（category 默认「其他」），但仍可能只剩「将存入」一行——此时卡片照常渲染，不回退文本气泡。`_formatResultMessage` 保留还是删除写死：确认卡上线后它无调用方，删；若留作无障碍/复制文本，注明。

**处理状态与双份状态同步（二次点检修订细化）。** `_extractedResult` 与卡片 `result` 是同一对象引用，但 `_ChatMessage` 不可变，标记已处理须替换列表元素或给 `_ChatMessage` 加可变 `String? handledLabel` 字段（二选一，后者简单但破不可变惯例，注明）。各出口逐一对账：
- `_confirmAndSave` 成功（`addItem` L1098 起、成功清状态约 L1113-1122）：标「已入库」；无家庭提前 return（L912-920）、查重 cancel（`guardDuplicateAdd` L1075 起的 cancel 分支）**不标**，卡仍待确认；查重 viewExisting（L1084-1093）：标「已跳转已有物品」；`addItem` 抛错现无 try/catch，异常上抛且 `_extractedResult` 保留——补 catch 后不标、给重试提示。
- `_navigateToForm`（L877-903）：signal null（系统返回）不标、保留待确认；signal next/done 都清 `_extractedResult`（L891-899），标「已入库」（done 现无成功消息，卡片标记正好补上）。
- `_discardResult`（L1133-1138）：标「已放弃」。
- 新一轮发送 L142 `_extractedResult = null`：若上一张卡未处理就发新消息，旧卡须标「已放弃」或禁止在有待确认卡时发送，二选一写死（现行为是静默丢弃旧结果，确认栏消失）。

**用户图片气泡与图片生命周期（二次点检修订：原文只提气泡裂图，实际整链有问题）。**
- 现链：选图压缩到 `ai_chat_images/<ts>.jpg`（L788-796）；压缩失败回退 `_compressedImagePath = pickedFile.path`（L805-808）——**这是相册原图路径，后续任何 delete 都会删用户原图**，改生命周期前先堵这个回退（失败也要复制一份到 app 目录再用）。
- 识别成功且拍照来源时删除压缩副本（L154-160），但 `result.imagePath` 仍指向它（ai_chat_page.dart:633），且 `_parseFromJson` 从未传 `imageFromCamera`（默认 false）：于是「确认入库」把已删路径传给 `addItem(imagePath:)`（L1109），「改一下」进表单 `_adoptLocalImage` 因文件不存在静默跳过封面（cover_book.dart:224-226）。**拍照对话录入的封面现已丢失**，不只是气泡裂图。
- 改法：`_parseAiResponse/_parseFromJson` 签名加 `imageFromCamera` 并透传 `_pickedFromCamera`；删除时机后移到处理完成（入库成功/放弃/跳转已有）之后，统一走一个 `_cleanupResultImage(result)`，只删 app 目录内的副本；气泡缩略图用同一文件（`BudgetedFileImage(File(path), width: 80, height: 80)`，对话页已 import 该组件 L25、输入栏预览 L1491 同款），处理完成后文件被删则历史气泡裂图——二选一：① 处理后气泡图换占位图标+「图片已入库/已清理」；② 另存一份会话期缩略图、页面 dispose 时统一清理。相册来源压缩副本现从不删除（`ai_chat_images` 只增不减），同一清理函数覆盖。
- 气泡内图+文混排：纯图消息只显图，图+文上下排；删 `[图片]` 字面量（L134-138 的 displayText 构建随之改）。

底部确认栏保留三键，文案改「确认入库 / 改一下 / 放弃」。

**第 2 步：字段级来源与置信（动模型+prompt）。**
`VisionScanResult` 加 `final Map<String, double> confidence;`（默认 `const {}`）。⚠️ **二次点检修订：prompt/解析不是「双」而是三链五点。** prompt 三处：对话 `jsonSpec`（ai_chat_page.dart:240-267，另有 6 个示例 JSON 在 L278-297，加 confidence 字段后示例也要同步或明说示例省略）；识图页 prompt（ai_vision_scan_page.dart:646-660）；表单内识图 prompt（vision_flow.dart:183-197）。解析填充点：对话 `_parseFromJson`（L531 起）、识图 `_parseFromJson`（ai_vision_scan_page.dart:847 起）、表单 `_parseVisionResultFromJson`（item_form_page.dart:655 起）；两个 KeyValue 兜底（ai_vision_scan_page.dart:873 起、item_form_page.dart:680 起）不承载嵌套 confidence，填空表。
⚠️ **正则兜底污染（二次点检修订新增）**：对话第三段兜底 `_extractKeyValuePairs`（L502-527）用正则扫全文，confidence 嵌套对象里的 `"name": 0.9` 会被当顶层键、**覆盖前面真正的 name**（后匹配胜出）；`_repairJson`（L455-498）的字段名/未加引号值修复也会改写嵌套段。改法：解析前先把 confidence 子对象整体剥离再走 repair/extract，或 extract 时跳过 confidence 区间；单测须含「损坏 JSON + confidence」用例。识图 KeyValue 按行解析，confidence 行只会落进 `data['confidence']` 无害，但仍填空表。
解析容错规则写死：confidence 缺失/非 Map → 空表；键只收白名单字段名；值 num 或可解析字符串 → double，bool/其他类型丢弃；越界 clamp 到 [0,1]，NaN 丢弃。任何一步不许整单失败。
呈现规则：置信 <0.6 的字段行尾加小圆点 + 「不确定」。⚠️ 颜色口径（二次点检修订）：原文写 warning 圆点，与 impl/00 裁决「AI 来源标记 tertiary、不用 warning」及 app_colors「warning 只做文字/图标色」冲突——圆点用 tertiary、「不确定」字用 onSurfaceVariant，或明确登记为低置信专用例外并回写 impl/00，二选一。无置信数据时整卡只挂「AI 猜的」角标，不逐字段装。派生字段（expireDate 由生产日期+保质期推算、purchaseDate 代码纠正，ai_chat_page.dart:596-621）即使模型给了置信也不标，来源是代码不是模型。识图 prompt 只问 9 个字段（name/category/subcategory/brand/manufacturer/spec/color/price/description），confidence 只对这 9 个有意义；对话 quantity prompt 默认填 1，其置信无意义，卡上数量行不标。
表单预填低置信标记与 impl/00 V3-8（`_aiFilledFields` + tertiary「AI 猜的」标签，impl/09 §8）是同一件事：**并入 V3-8 做，不在本批另起一套**（二次点检修订对齐）；本批只保证 confidence 数据能经 `_applyVisionResult/_applyChatResult`（ai_prefill.dart:233/385）读到。

**失败可重试与取消（二次点检修订细化）。** 现 `_sendMessage()` 无参且读控制器，原文「`_sendMessage(retry: true)` 跳过读输入框」须落到签名：抽 `_send(text, imagePath, pickedFromCamera, {bool isRetry})`，`_sendMessage` 只负责从控制器取值。发送前存 `_lastSent = (text, imagePath, _pickedFromCamera)`；失败气泡（现 L174 纯文本）下加「重试」按钮调 `_send(..., isRetry: true)`，不重复加用户气泡。分支对账：
- 失败时图片文件还在（删除只发生在成功分支 L154-160），重试可复用；但用户失败后又选了新图时 `_pickedFromCamera` 已变，重试必须用存下的快照值。
- 重试时重新走候选链构建与 viewerBlocked 校验（L92-119），模型配置可能已变；被拦时给提示不静默。
- `_isProcessing` 期间文本框仍可输入（只有图片键 L1540、发送键 L1584 禁用，`onSubmitted` L1568 靠 L88 守卫挡），取消/重试设计不要假设输入框冻结。
- 取消：`_isProcessing` 期间输入栏右侧显示停止键，置代次计数 `_sendGeneration++`，await 返回后先查代次与 `mounted` 再 setState（现成功/失败分支 L161-176 无 mounted 检查，处理中退出页面会 setState 已 dispose 的 State——顺手修）。请求本身不中断（候选链 fallback 可能继续跑、继续耗额度），文案明说「已停止等待，结果将被丢弃」。
- 无结果分支（L167「没能理解」）也给重试？原文只给失败分支——二选一写死，建议同给（输入已清空，处境相同）。

### 状态分支
识别中（typing 指示保留）/ 成功出卡（待确认）/ 已处理卡（入库/放弃/跳转）/ 无结果可重试 / 失败可重试 / 取消丢弃 / 只读成员拦截（现有 viewerBlocked 不动；本机模型只读可进的口径见 §一）/ 未配置模型（入口已拦，但页内切模型后候选为空走 L99-105 分支，保留）。

---

## 三、识图：死路已修，补置信与结果呈现统一

现状（行号二次点检修订）：状态是 `_statusText` 字符串 + `_isProcessing` 布尔双驱动（L44-45），赋值点共 10 处（L444 移除图片、L467 旋转后、L515 裁剪后、L527 压缩中、L555 压缩失败、L621 识别中、L713 备用源、L736 成功清空、L753 失败、L812 解析异常清空）；处理中卡片转圈（`_buildProcessingIndicator` L342-360）；成功后 `pushReplacement` 直接跳表单（L740-749，原文写 736-753/741-750），用户在识图页看不到结构化结果；失败分两路——HTTP 失败/解析为 null 走 catch 的 SnackBar + 状态文案（L750-762），识别按钮仍在可重试；只有 `_parseAiResponse` 抛异常才弹重试弹窗（L820-847），且弹窗「手动录入」按钮只 `Navigator.pop` 关弹窗、**并不去手动录入**（L835-838，现存误导，改卡时一并修：真跳手动表单或改名「知道了」）。另：弹窗在 `parseOk` 回调内触发（L703-707 调用 `_parseAiResponse`），fallback 未耗尽时就可能弹窗、甚至多次——副作用移出 parseOk，只在全部候选失败后弹一次。

⚠️ **二次点检修订补现存卡死分支**：`_pickImage` 先置 `_isProcessing = true`（L525-528）再自动 `_startRecognition`；候选为空时 `_startRecognition` 弹 SnackBar 后直接 return（L590-614），**不复位 `_isProcessing`**，页面永久转圈、按钮全禁用。phase 枚举改造必须覆盖这条（无模型 → 回 picked 态）。

改法：
1. 成功不直接跳：状态加 `_pendingResult`，复用确认卡（§二组件抽共用，识图卡无「将存入」行或用落点条口径），识图页展示卡片 + 「进表单确认 / 重拍 / 放弃」三键。⚠️ 导航栈：现状 `pushReplacement` 进表单，表单保存 pop ContinueSignal 回到录入 Tab 下一层；改先出卡后进表单须用 `push<ContinueSignal>` 并逐信号处理——signal null（表单返回键）：回卡片，`_pendingResult` 保留；signal next（保存继续）：清 `_pendingResult` 与图片状态（表单 `_adoptLocalImage` 对拍照来源上传后删本地副本，cover_book.dart:241-246，识图页 `_selectedImage` 指向的文件可能已删，必须清），页内显示成功提示（复用 `_successHint` 机制 L46-58，内部赋值即可）等重拍；signal done（保存结束）：pop 识图页回录入 Tab。卡片阶段不删压缩图；「重拍/放弃」时按 §二同一清理口径删 app 目录副本（现识图页从不删压缩副本，`_pickImage` 每次新文件，只增不减——顺手收口）。出卡后编辑图片（裁剪/旋转/移除，L395-445）须作废 `_pendingResult` 回 picked 态，否则卡与图不一致。
2. 状态文案改显式枚举（小改）：`enum _VisionPhase { idle, picked, compressing, processing, done, failed }` 替代 `_statusText` 前缀判断，文案由 phase 映射，杜绝 M11 类回归。映射对账：idle=无图；picked=有图未识别（含裁剪/旋转后的「图片已更新」提示，文案可由 phase+子标记区分）；compressing=L527；processing=L621+L713（备用源文案是 processing 的子状态，保留 `_statusText` 只作备用源提示 L713，或 phase 带参数）；done=出卡；failed=L555/L753。`_isProcessing` 由 phase 派生（compressing/processing 为真），不要双驱动。无模型分支回 picked（见上卡死修复）。识图页无 viewerBlocked 校验（家庭线路只读成员会打到服务端 403），是否补与对话页同款拦截在此批定，不默认。
3. 置信呈现同 §二第 2 步；低置信字段在卡内标圆点（颜色口径同 §二裁决）。
4. 处理中加取消键（丢弃结果语义同对话页：代次计数 + mounted 检查，现 L734-762 成功/失败分支同样缺 mounted 检查）与已等待秒数（Timer 每秒 setState，dispose 时 cancel——现已有 `_successHintTimer` 的 dispose 先例 L63-66，照此办；长等待不装死）。

验收：裁剪/旋转后识别键可达（回归 M11）；成功先见卡；三信号（null/next/done）去向正确；失败重试不丢图；无模型不卡死；取消后可重拍；解析异常弹窗只弹一次且「手动录入」真达手动表单或改名。

---

## 四、扫码：取景框真实化、连扫计数、闪光灯状态

### 现状（行号二次点检修订）
- 取景框是装饰：遮罩挖孔 280×160（`_buildScanOverlay` L579-610，原文写 583-606）+ 四角角标（`_buildCornerBrackets` L612-664，原文写 609-650），但 `MobileScanner`（L564-567）未设 `scanWindow`，框外条码照样触发；方形二维码被引导进宽框。
- 闪光灯按钮 `isActive: false` 写死（L792-798），图标永不变；翻转同理（L799-805）。
- 连扫：保存后重开相机 + 页内提示条（`successHint` 字段 L39、initState L78-84），但没有已扫计数；每件都要进表单确认。循环在 `add_tab.dart:466-505`（原文写 487-520）。
- 触觉已落地（L123），不重做；失败恢复 `_resumeScan`（L543-555）无触觉。
- 调用点共两处：AddTab 连扫循环（add_tab.dart:483，`successHint` 传入）与表单内扫码（vision_flow.dart:323，`const BarcodeScannerPage(allowDeepLink: false)`，强制 lookup、无模式切换）。`initialMode: ScannerMode.move` 目前无调用方，move 只能靠页内 toggle（L698-722）进入。改构造参数时两处对账，表单处保持 const 可用（新参数给默认值）。

### 改法

**1. scanWindow 与框同矩形。** 框尺寸抽常量，遮罩、角标、scanWindow 三处共用，按模式切换比例：lookup 商品条码 280×160，move 标签二维码 240×240。
⚠️ **二次点检修订：lookup 不只是商品条码。** lookup + allowDeepLink 时同样扫 tidy:// 深链/bind 二维码（L132-153），宽框 + scanWindow 会把框外二维码挡掉、框内二维码被宽框误导。口径二选一：① lookup 框改 280×200 折中，文案「将条码/标签放入框内」；② 保持 280×160，接受标签须对准宽框中心（二维码在 160 高内可识别，真机验）。表单内入口（allowDeepLink:false）纯商品条码，宽框无此问题。另小屏宽 <312dp 时 280 框贴边，框宽取 `min(280, 屏宽-32)`、高按比例，scanWindow 与绘制同源同一计算函数。

⚠️ **二次点检修订：原代码段 `size` 未定义不可落码。** build 现为全屏 Stack（L561-577），用 LayoutBuilder 取约束重写：

```dart
Size _frameSizeFor(Size screen) {
  final base = _mode == ScannerMode.lookup
      ? const Size(280, 160)
      : const Size(240, 240);
  final maxW = screen.width - AppSpacing.xl; // 两侧各留 lg
  if (base.width <= maxW) return base;
  final scale = maxW / base.width;
  return Size(base.width * scale, base.height * scale);
}

// build 中：
LayoutBuilder(
  builder: (context, constraints) {
    final screen = constraints.biggest;
    final frame = _frameSizeFor(screen);
    return Stack(children: [
      MobileScanner(
        controller: _controller,
        scanWindow: Rect.fromCenter(
          center: Offset(screen.width / 2, screen.height / 2),
          width: frame.width,
          height: frame.height,
        ),
        onDetect: _onBarcodeDetected,
      ),
      _buildScanOverlay(frame),
      _buildCornerBrackets(frame),
      // …其余覆盖层不变
    ]);
  },
)
```

`_buildScanOverlay/_buildCornerBrackets` 的 280/160 字面量换传入的 `frame`。模式切换 `_switchMode`（L760-770）已 stop→setState→start，scanWindow 随 rebuild 更新，验切换后框与触发区同步。注意 mobile_scanner 7.5.0 的 scanWindow 以预览坐标计，预览 BoxFit 裁切（刘海/比例）下与遮罩绘制坐标可能偏移，须真机验框内外触发边界，偏差大时按插件文档的 `scanWindowUpdateThreshold` 与预览缩放修正，不许只改数字交差。横屏时框高 240 与底栏/顶栏重叠，真机一并验（或锁竖屏登记限制，与 impl/00 §3 末行口径一致）。

**2. 闪光灯/翻转真实状态。** 监听 controller 状态：

```dart
ValueListenableBuilder<MobileScannerState>(
  valueListenable: _controller,
  builder: (context, state, _) {
    final on = state.torchState == TorchState.on;
    return _buildActionButton(
      icon: Icons.flash_off_outlined,
      activeIcon: Icons.flash_on_outlined,
      label: '闪光灯',
      isActive: on,
      onTap: () => _controller.toggleTorch(),
    );
  },
)
```

（`_buildActionButton` 签名 L815-821 与上例对齐；`torchState`/`cameraDirection` 字段名以锁定版 7.5.0 源码为准核对，仓库内现无用例——只有 `hasCameraPermission` 在 L99 用过。翻转按钮同理读 `cameraDirection == CameraDirection.front`。无闪光灯设备/前摄时 toggle 无效，图标不跟随即为真实状态，不另加提示；`toggleTorch/switchCamera` 返回 Future，失败静默还是 SnackBar 写死。）

**3. 连扫计数。** 计数不在扫码页内（每件 pop 回 AddTab 循环，add_tab.dart:466-505），由 AddTab 维护并传入：`BarcodeScannerPage(successHint: savedHint, scannedCount: count)`，构造参数 `this.scannedCount = 0`（表单处 const 调用不受影响）。计数口径（二次点检修订细化）：只在 signal == next（保存继续）时 `count++`——现循环 L498-503 正是此分支，`savedHint` 同步在此赋值；signal done/null（保存结束/放弃/返回）循环退出不计数；扫到深链/bind 跳转详情或切 Tab 时 result 为 null 或页面被 pushReplacement，循环退出，计数清零于下次进入（`beginBatch` 同批）。显示：`scannedCount > 0` 且 lookup 模式时在提示条旁显示「已扫 N 件」胶囊（黑底白字沿用相机覆盖层约定）；move 模式不显示（移库不计数）；与 successHint 提示条（L510-541，top 位置随 allowDeepLink 让位）同屏时布局不重叠，真机验。N 的语义是「本批已保存件数」，文案不要写成「已扫」（扫了放弃的不算）——建议「本批已录 N 件」。
**手动输码入口（二次点检修订：原文「走 _handleBarcode 同路径」粗略）。** 裸 4 位短码过不了 `_parseTidyLink`（L318-331 只认 `tidy://bind/XXXX`，字符集 Crockford Base32 不含 0/O/1/I/L/U）；商品条码是纯数字串。输入归一化写死：trim+大写后，4 位且全在 bind 字符集 → 包装成 `tidy://bind/<码>` 再进 `_handleBarcode`；纯数字/ISBN → 原样进；其他 → 提示格式不对不进。竞态守卫：手动提交前置 `_hasScanned = true` 并 `_controller.stop()`（与 `_onBarcodeDetected` L114-125 同款），否则相机同时识别会双路处理；失败 `_resumeScan` 已负责复位+重启。模式口径：move 模式手输只接受 bind 短码（商品码会被 L156-159 挡回，提示文案要对用户说清）；allowDeepLink:false（表单内）手输 bind 码走 L134-136 同款拒绝。底栏加「输码」按钮弹输入框（键盘类型按模式：lookup 数字+字母、move 字母），相机权限被拒时这是唯一出路，必须有。

**4. 失败触觉与权限态。** `_resumeScan`（L543）加 `HapticFeedback.lightImpact()`，与成功 selectionClick 区分；注意 `_resumeScan` 也被「已取消移库」等非失败路径调用（L491），逐调用点确认触觉语义，别给取消也震。权限被拒用 `errorBuilder`。
⚠️ 点检更正（二次点检复核成立）：全仓 MobileScanner 共三处——录入扫码（barcode_scanner_page.dart:564）、邀请扫码（invite_scanner_page.dart:93）、盘点扫码（inventory_check_page.dart:649），没有标签扫码面；三处现均无 errorBuilder。三面替代入口现状不同：盘点已有「手输编码」（inventory_check_page.dart:638-644）；邀请有 `parseInviteCode` 纯码解析（invite_scanner_page.dart:120 起）但扫码页内无手输 UI；录入靠本节新增输码。组件参数化：`errorBuilder` 只负责权限态呈现+「去设置/手输」回调，替代入口由各页传入。`errorBuilder` 签名与错误类型（permissionDenied 等）以 7.5.0 为准核对；生命周期恢复 `_controller.start()`（L105-107）与权限态的交互真机验。
⚠️ **与 impl/00 的范围冲突（二次点检修订，见 §五）**：impl/00 把权限统一面排在 V4-1（PermissionDeniedView 接入扫码三面），V3-3 又写「权限 errorBuilder 三面共用」。本批（V3-3）只做录入面 errorBuilder + 输码出路，邀请/盘点两面等 V4-1 统一组件，避免做两遍；若排期改口径，回写 impl/00。

### 状态分支
lookup/move 两模式框比例与文案（lookup 含标签二维码口径见上）/ 表单内入口（无 toggle、无计数、宽框）/ 处理中遮罩 / 成功提示+计数 / 失败恢复+触觉 / 手输归一化三路 / 权限被拒 / 深链非录入入口拦截（现有文案不动）。

---

## 五、操作顺序、批次与 impl/00 对齐（二次点检修订新增）

impl/00 §1.2 裁决：批次编号以 V 版+批号为准，impl 内部旧编号按映射表。本文件批次 A/B/C 对应 **V3-1/V3-2/V3-3**，但有三处口径差须先对齐再开工：
1. **失败重试归属**：impl/00 V3-1 验收含「失败保留原文可重试」，原文把重试放批次 B。按 impl/00：重试（§二 `_send` 抽取）进 V3-1；取消+等待秒数（对话+识图）归 V3-2，与 impl/00 V3-2「取消与等待秒数」一致。
2. **表单低置信标记**：并入 V3-8（`_aiFilledFields`），V3-2 只交 confidence 数据与卡内标记，不另做表单圆点。
3. **权限面**：V3-3 只做录入面 errorBuilder+输码；三面统一 PermissionDeniedView 归 V4-1（impl/11 §2）。impl/00 V3-3「三面共用」字样待回写。
另 impl/00 V3-1 文件清单（add_tab/ai_chat/ai_vision）须补：新组件 `widgets/entry_destination_bar.dart`、确认卡共用组件文件、识图卡接入后 ai_vision 与 ai_chat 共用同一卡组件；V3-2 文件清单补 vision_flow.dart + item_form_page.dart（第三链）。

1. 批次 A（=V3-1，呈现层，低风险）：落点条共用组件三处接入（AddTab/识图；对话页改确认卡落点行）；对话确认卡替换文本气泡 + 图片气泡与图片生命周期收口；识图成功先出卡 + 三信号处理 + 无模型卡死修复；失败重试。
2. 批次 B（=V3-2，模型层）：confidence 字段 + 三链 prompt/解析 + 正则兜底剥离 + 低置信圆点；取消与等待秒数（对话+识图）。
3. 批次 C（=V3-3，扫码）：scanWindow 真实化（真机验）+ 闪光灯/翻转状态 + 连扫计数 + 输码归一化 + 录入面权限 errorBuilder。
每批单独提交；批次 C 必须真机验收后才算完成，静态审阅不算。

## 测试与验收

- 单测：confidence 解析容错（缺失/字符串/越界/bool/NaN）、损坏 JSON+confidence 不污染顶层字段（§二正则兜底用例）、确认卡行组装（空字段不渲染、全字段齐全）、落点条两态文案与 `resolveEntryContextSpace` 五分支（null/他家庭/trash/recycle/已删）、手输码归一化三路（bind/数字/非法）、`_resolveConfirmSpace` 四级回退。
- Golden：对话确认卡、识图结果卡、录入 Tab 落点条三场景新增基线，人工审 diff。注意 CI 现以 `--exclude-tags ui_golden` 排除 Golden（build-apk.yml:208-209），基线更新走本地 ui_golden 流程、CI 不守门，验收记录注明。
- 命令：`cd app && flutter analyze && flutter test`；Golden 更新走现有 ui_golden 流程。
- 真机：扫码框外不触发/框内触发（含 lookup 二维码）、二维码方框、闪光灯/翻转图标跟随、连扫 3 件计数与放弃不计数、权限拒绝出路、AI 失败重试不重打、拍照对话封面不丢、识图三信号去向。

## 回退
三批独立 revert；批次 B 的 confidence 为可选字段，回退不影响已入库数据；prompt 改动回退后旧解析仍兼容（多余字段忽略）——但注意回退 B 而保留 A 时确认卡无置信标记，属预期降级；批次 A 的图片生命周期改动回退会恢复拍照封面丢失的现存问题，回退说明里注明。
