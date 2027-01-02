# 07 购物清单 / 借出 / 盘点 / 订单导入：页面级代码实施

> 基线：HEAD `e10c503`，v1.15.4+127。只读核对后写，未改仓库代码。
> 四项各自独立成批、独立提交、独立回退，互不依赖。顺序建议：借出（最小）→ 购物 → 盘点 → 订单（与 impl/00 V3-4 一致）。
> **点检修订（2026-12-31，HEAD 仍 `e10c503`）**：修正多处行号、借出排序原地改 provider 列表、盘点乐观更新的核验人与计数口径、订单紧凑行回调缺失。静态核对，未编译。
> **二次点检修订（2026-12-31，HEAD `e10c503` 复核）**：逐行重核四文件行号/符号（一次点检仍有多处漂移，见各节标注）；代码段按可编译标准补全（变量来源、插入位置、签名变更）；此前以「⚠️ 须定/二选一」悬置的分支全部定版（购物总价口径与恢复入口、盘点 silent 校准竞态、订单筛选冻结快照）；验收命令与 impl/00 §7.1 对齐。仍为静态核对，未编译、未跑测试。

---

## 一、购物清单：划线沉底 + 运行总价

文件：`app/lib/pages/home/shopping_list_page.dart`（700 行）

### 现状（二次点检修订：行号重核）

- 已勾选行不隐藏：只记模式 `_checkedOnly`（L61）与手动条目 `checked`（L612）都保留行并显示勾选时间，但**无划线、无变淡、无沉底**，与待购行混排在分类组内（`_buildBody` L436-536，分组 L480-485、渲染 L490-512，`_buildItemRow` L538-607，`_buildManualRow` L609-650）。
- 无任何价格展示：`Item.price`（models.dart:268，`double?`，单价口径见 item_card.dart:453 `price × quantity件`）现成，`utils/money_format.dart` 有 `formatCurrency`（L22），未估价口径已有先例（item_card.dart:450-453「未估价」不显 ¥0.00），购物页未用。
- 手动条目只有 name/qty（添加 L361，`checked`/`checkedAt` 勾选时写入 L632-634），无价格字段——总价只能覆盖低库存物品，手动条目须标注不计入。
- 页面结构：`build` L366-434 是 Scaffold + Column（本机标注 + Expanded(`_buildBody`)），**无 bottomNavigationBar**；`items` 只在 `_buildBody` 的 FutureBuilder builder 内可见（L453-535）。总价条只能加在 FutureBuilder 数据分支内，不能挂 Scaffold 层（那里拿不到 items）。
- 已有恢复入口两处：行内取消勾选（L554-557）+ 底部「查看/恢复已勾选」按钮（L524-531）→ `_showCheckedOnlySheet`（L270 起）。沉底后行本身可见，sheet 对清单内条目冗余；但 `_checkedOnly` 可能含已不在低库存清单的 id（物品被删/补货后不再低库存，持久化标记不清理，L136-138 原样加载），这类 id 沉底组里不出现，sheet 是其唯一恢复/清理出口。

### 改法

**1. 排序沉底**：改 `_buildBody` 分组段 L480-485，先拆待购/已购再分组；已购组渲染段插在手动添加卡（L502-512）之后、模式提示文案（L513-522）之前：

```dart
// 已勾选（只记模式）沉底：待购按分类分组，已购单独一组置于手动添加之后
bool isDone(Item it) => _checkedOnly.contains(it.id);
final pending = items.where((it) => !isDone(it)).toList();
final done = items.where(isDone).toList()
  ..sort((a, b) => (_checkedAt[b.id] ?? 0).compareTo(_checkedAt[a.id] ?? 0));
final groups = <String, List<Item>>{};
for (final item in pending) {
  groups.putIfAbsent(item.category ?? '未分类', () => []).add(item);
}
final sortedKeys = groups.keys.toList()..sort(); // 原 L485，保留
```

```dart
// 插在手动添加卡之后（原 L512 `],` 之后、L513 模式提示之前）
if (done.isNotEmpty) ...[
  const SizedBox(height: AppSpacing.md),
  AppSectionTitle('已买到（${done.length}）', first: true),
  Card(
    child: Column(
      children: [for (final item in done) _buildItemRow(item)],
    ),
  ),
],
```

手动条目在手动卡内沉底：渲染 L507 的 `for (final entry in _manualItems)` 改为拷贝排序（**不要原地 sort `_manualItems`**，会改变 `_persistManual` L149-152 的持久化顺序）：

```dart
for (final entry in ([..._manualItems]
  ..sort((a, b) => (a['checked'] == true ? 1 : 0)
      .compareTo(b['checked'] == true ? 1 : 0))))
  _buildManualRow(entry),
```

Dart `sort` 非稳定：手动条目同组内相对顺序不保证；条目少可接受，若要严格保序用带下标的装饰排序。已购组内取消勾选走现有逻辑（L554-557 `_uncheckOnly`），setState 后行自动回待购组。注意勾选入库模式成功后行直接移出清单（`_checkItem` L238 调 `_refreshList`，定义 L314-319），沉底只作用于只记模式与手动条目，符合语义；入库进行中的 `_pendingChecked` 行不沉底（仍在待购组显示勾选态，失败回退 L230）。

恢复入口定版（二次点检修订，此前为「二选一」）：底部按钮 L524-531 改为**仅当存在不在清单内的已勾选 id 时显示**，清单内条目靠沉底组行内取消，不再开 sheet：

```dart
final staleChecked =
    _checkedOnly.where((id) => !items.any((it) => it.id == id)).length;
// 原 L524 条件 `_checkedOnly.isNotEmpty` 改为 `staleChecked > 0`，
// 按钮文案改 '查看/恢复已勾选（不在清单 $staleChecked）'，onPressed 不变。
```

同步改 SnackBar 文案 L252「可从底部「查看已勾选」恢复」→「已移到「已买到」，可取消勾选恢复」（否则指向已不存在的常驻入口）。

**2. 划线变淡**：`_buildItemRow` 标题 L568-572（二次点检修订：原稿误写 L582-586，那是步进器 tooltip）与副标题 L573-577；`_buildManualRow` 标题 L619、副标题 L621-623：

```dart
final done = _checkedOnly.contains(item.id);
title: Text(
  item.name,
  maxLines: 2,
  overflow: TextOverflow.ellipsis,
  style: done
      ? TextStyle(
          decoration: TextDecoration.lineThrough,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        )
      : null,
),
subtitle: Text(
  /* 原文案不变 */,
  style: done
      ? TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)
      : null,
),
```

手动行同理以 `checked`（L612 已有局部变量）判。已购行步进器（L581-603）两个 IconButton 的 `onPressed` 在 done 时置 null——已买到行改待购数无意义且不进总价，避免误触后取消勾选发现数量被改。不用 Opacity（订单页 L405 注释已立规矩：不用 Opacity 造第四级表面；二次点检修订：原稿误引 L424）。

**3. 运行总价**：定版口径（二次点检修订，此前三处悬置）：① 待购为空（全已购或只有手动条目）**不显示总价条**，不显假 ¥0.00；② `_pendingChecked`（入库进行中）与已购同口径**不计入**；③ 手动待购条目存在时明示「手动条目未计入」。buyCount 随步进器 setState（L585/L599）变化，总价在 build 内现算自动跟随，无需新状态。

结构改动：FutureBuilder 数据分支（L487 起）`return ListView(...)` 改为 `return Column(children: [Expanded(child: ListView(...原样...)), if (pending.isNotEmpty) _buildTotalBar(pending)])`。空态（L471-478）、loading/error 分支不带总价条，天然满足①。注意 ListView 原 padding L488 保留在 Expanded 内。

```dart
Widget _buildTotalBar(List<Item> pending) {
  var total = 0.0;
  var unpriced = 0;
  for (final it in pending) {
    if (_pendingChecked.contains(it.id)) continue; // 入库进行中不计
    final p = it.price;
    if (p == null) { unpriced++; continue; }
    total += p * _buyCountFor(it, _thresholds[it.id] ?? 0);
  }
  final scheme = Theme.of(context).colorScheme;
  final manualPending =
      _manualItems.where((e) => e['checked'] != true).length;
  return SafeArea(
    top: false,
    child: Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg, vertical: AppSpacing.md),
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Row(children: [
        Text('待购预估', style: AppText.bodyMedium(context)),
        const Spacer(),
        if (manualPending > 0)
          Text('手动条目未计入 · ',
              style: AppText.bodySmall(context)
                  .copyWith(color: scheme.onSurfaceVariant)),
        if (unpriced > 0)
          Text('$unpriced 件未估价未计入 · ',
              style: AppText.bodySmall(context)
                  .copyWith(color: scheme.onSurfaceVariant)),
        Text(formatCurrency(total),
            style: AppText.titleMedium(context)
                .copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
      ]),
    ),
  );
}
```

底色用 `surface` + 顶边框，不用原稿的 `surfaceContainerLow`：浅色下它等于页面底（app_theme.dart:113 scaffoldBackgroundColor），总价条会与列表融成一片无分界。需新增 import `../../utils/money_format.dart`（`AppSpacing`/`AppText` 已 import，L15/L17；`FontFeature` 由 material 导出，无需 dart:ui）。360dp 下「待购预估 + 手动条目未计入 · N 件未估价未计入 · ¥X」可能挤压：两段标注同时出现时真机验，必要时标注改第二行或只留未估价一段。

### 操作顺序

1. 分组拆分 + 已购组渲染 + 恢复按钮条件 + SnackBar 文案；2. 两处标题/副标题划线变淡 + 已购步进器禁用；3. 总价条 + import + Column 结构；4. 跑测试。

### 验收

- 只记模式勾选后行沉到「已买到」组、划线变淡、步进器禁用、取消勾选回待购组；手动条目在手动卡内沉底且重启后顺序不变。
- 步进器改待购数总价即时变化；未估价标注件数；已勾选与入库进行中不计入；只有手动条目/全已购时无总价条；手动待购存在时有「未计入」明示。
- `_checkedOnly` 含不在清单 id 时底部恢复按钮出现且 sheet 可恢复；全部在清单内时按钮不出现。
- 命令（与 impl/00 §7.1 对齐）：`cd app && flutter analyze --no-pub lib/pages/home/shopping_list_page.dart && flutter test --no-pub --exclude-tags ui_golden test/shopping_list_scope_test.dart`。注意：无购物页 widget 测试（shopping_list_scope_test 只测作用域键），沉底/总价靠真机走查；如加测，优先抽总价纯函数再单测，不要为测而测页面。

### 回退

单文件改动，整批 revert 即可；无持久化格式变化（checked/checkedAt 不动）。

---

## 二、借出：逾期天数角标

文件：`app/lib/pages/loan/loan_list_page.dart`（222 行）

### 现状（二次点检修订：行号整体偏移约 12 行）

`_LoanTile._dueState`（L134-155）已算出逾期分支，但文案只有「已逾期」无天数；「今天到期」（L146-149）之外无剩余天数。排序按 provider 原序（过滤 L47-49），逾期不置顶。逾期 error 字 + surfaceContainerLow（L142-145）、warning 只做文字色（app_colors.dart:8 契约，L147 注释为对比度说明）已成立，本次补天数与排序，不动颜色契约。已归还/已取消单目前照样挂到期胶囊（L205-215 无条件渲染），逾期归还单会显「已逾期」误导。
与 impl/00 §1.2 的字面差异（二次点检标注）：00 定版状态胶囊为「中性卡面底 + 6dp 状态圆点 + 语义字色」，本页胶囊是 surfaceContainerLow 底、无圆点；V3-4 未要求改此项，本批维持现状，如要对齐 00 另开一批，不要混入。

### 改法

**1. 天数文案**：改 `_dueState` L134-155。天数差用 UTC 归一化算（二次点检修订：原稿本地午夜 `difference().inDays` 在夏令时切换周差 23/25 小时会被截断少算一天；且原稿称归一化「顺带修时区偏移」不成立——`parseServerDate`（server_time.dart:35-47）本就落本地当日零点，现状 `dd == today` 是对的，归一化只是防御）：

```dart
(String, Color, Color) _dueState(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  final dd = loan.dueDate;
  if (dd == null) {
    return ('未设到期', scheme.onSurfaceVariant, scheme.surfaceContainerLow);
  }
  final now = DateTime.now();
  final diff = DateTime.utc(dd.year, dd.month, dd.day)
      .difference(DateTime.utc(now.year, now.month, now.day))
      .inDays; // 正=剩余，负=逾期
  if (diff < 0) {
    return ('逾期 ${-diff} 天', scheme.error, scheme.surfaceContainerLow);
  }
  if (diff == 0) {
    return ('今天到期', AppColors.of(context).warning,
        scheme.surfaceContainerLow);
  }
  if (diff <= 7) {
    return ('剩 $diff 天', AppColors.of(context).warning,
        scheme.surfaceContainerLow);
  }
  return ('${_dateStr(dd)}到期', scheme.onSurfaceVariant,
      scheme.surfaceContainerLow);
}
```

「剩 N 天」只在 ≤7 天显示，与首页临期阈值设置 `expiringThresholdDays`（settings_provider.dart:58，默认 7 但可改）无关，不要误接——借出到期与物品过期是两套口径。>7 天只显月日无年份，跨年借出（如 12 月借、次年 2 月到期显「2月X日到期」）可接受，与现状一致。

已归还/已取消不挂胶囊：改 build 副标题 L204-215，`SizedBox` 与胶囊 Container 一起包 `if (loan.isActive) ...[...]`（只包 Container 会留一段空距）。`_dueState` 本身不加 isActive 判断（返回值非空类型，build 层隐藏即可；L159 的解构保留无副作用）。

**2. 逾期置顶排序**：改 build 过滤段 L47-49。⚠️ `_showAll` 时 `loans` 直接引用 `provider.loans` 原列表，原地 sort 会污染 provider 顺序（影响其他消费方）——必须先拷贝。定版 rank（二次点检修订：原稿 rank=2 把「进行中无到期」与「已归还」混排，未实现其自述的已归还沉底）：逾期 0 < 进行中有到期 1 < 进行中无到期 2 < 已归还/已取消 3；同 rank 按到期日升序，再按 loanedAt 降序、id 兜底（Dart sort 非稳定，无兜底键时等值行顺序每次 rebuild 可能跳）：

```dart
final now = DateTime.now();
final todayUtc = DateTime.utc(now.year, now.month, now.day);
int rank(ItemLoan l) {
  if (!l.isActive) return 3;
  final dd = l.dueDate;
  if (dd == null) return 2;
  return DateTime.utc(dd.year, dd.month, dd.day).isBefore(todayUtc) ? 0 : 1;
}
final loans = List<ItemLoan>.of(
    _showAll ? provider.loans : provider.loans.where((l) => l.isActive))
  ..sort((a, b) {
    final r = rank(a).compareTo(rank(b));
    if (r != 0) return r;
    final da = a.dueDate, db = b.dueDate;
    if (da != null && db != null) {
      final d = da.compareTo(db); // 逾期最久/到期最近在前
      if (d != 0) return d;
    }
    final t = b.loanedAt.compareTo(a.loanedAt);
    return t != 0 ? t : a.id.compareTo(b.id);
  });
```

「全部」视图同样适用。筛选条逾期计数定版（二次点检修订：原稿谓词是省略号不可编译，且「点选过滤可选」悬置）：**只计数、不做筛选**，并入「进行中」chip 文案（L67-71），不新增第三个 chip（360dp 下 Row 已有两 chip，再加易溢出），不新增过滤状态：

```dart
final overdueCount = provider.loans.where((l) =>
    l.isActive &&
    l.dueDate != null &&
    DateTime.utc(l.dueDate!.year, l.dueDate!.month, l.dueDate!.day)
        .isBefore(todayUtc)).length;
// L68 label 改为：
// '进行中 (${provider.loans.where((l) => l.isActive).length}'
// '${overdueCount > 0 ? ' · 逾期 $overdueCount' : ''})'
```

`todayUtc` 在 Consumer builder 内算一次，排序与计数共用（上面排序代码块即在该作用域）。计数为 0 不显「逾期 0」（守 impl/00 §1.1 计数为 0 禁用语义色/不噪音）。

可测性：`_dueState` 与排序都埋在 widget 内，现有 loan_detail_timeline_test（详情流水署名）、loans_api_tz_test（时区偏移）均不覆盖本页。建议把天数差抽顶层纯函数 `int? loanDueInDays(DateTime? due, DateTime today)` 放本文件，`_dueState`/rank/计数三处共用，并补单测（昨天/今天/+3/+30/跨夏令时日期/null）；不抽则只能真机验，验收时明说。

### 验收

构造到期日：昨天→「逾期 1 天」红字置顶；今天→「今天到期」；3 天后→「剩 3 天」；30 天后→日期；无到期进行中排在有到期之后、已归还之前；已归还逾期单无胶囊且沉底；「全部」视图顺序同规则；逾期计数与列表一致、为 0 不显示。命令：`cd app && flutter analyze --no-pub lib/pages/loan/loan_list_page.dart && flutter test --no-pub --exclude-tags ui_golden test/loan_detail_timeline_test.dart test/loans_api_tz_test.dart`（+ 新增纯函数单测如抽）。

### 回退

单文件 revert。无数据变化。

---

## 三、盘点：乐观更新不整页刷新

文件：`app/lib/pages/inventory/inventory_check_page.dart`（673 行）、`app/lib/providers/inventory_provider.dart`（168 行）、`app/lib/models/models.dart` L1451-1511

### 现状（二次点检修订：行号与服务端语义重核）

每次勾选 `_setResult`（L73-93）：await check → `await _load()` 整页重拉，`_load` L55-71 置 `_loading=true`，build L343 整页换成 spinner，**滚动位置丢失、列表闪烁**。批量 `_markAllPresent`（L98-161）结束同样整页重拉（L146）。顶部计数来自 `detail.assignment.foundCount` 等服务端字段（chip L368-374），本地无法直接改（模型不可变，`InventorySnapshotItem` L1451-1493 const 构造 L1463-1474 无 copyWith，`InventoryAssignmentDetail` L1496-1511 同）。
服务端语义已核（server/app/routers/inventory.py）：`_recount` L114-145 按 check 结果计数、total 含已删项，与本地按 result 现算一致；`check_item` L571-666 upsert 时 `chk.note = body.note`（L624，**note=null 会清掉旧备注**）、`chk.checked_by` 更新为当前用户（L622）。客户端所有 `_setResult` 调用都不传 note（L205、L558），即每次改判服务端都会清备注、换核验人。页面本身不显示 `assignment.status`（仅 `_locateBySpace` L223 用 myAssignments 的 status 筛候选），故本地不更新 status 不影响本页；分派列表的计数/status 由 provider `check()` 成功后 `loadMyAssignments`（inventory_provider.dart:151-167）刷新，不受本批影响。

### 改法

**1. 模型加 copyWith**（models.dart `InventorySnapshotItem`，插在 `isSkipped` getter L1478 后）。⚠️ 二次点检修订：原稿 `checkedNote: note ?? this.checkedNote` 与服务端语义冲突——改判时 note=null 必须清备注、核验人必须能清（当前用户显示名客户端无现成来源：无 auth provider，prefs 只有 username，与服务端 actor_names 显示名口径不同，不要拿 username 冒充）。用哨兵值区分「不改」与「清 null」：

```dart
static const Object _unset = Object();

InventorySnapshotItem copyWith({
  String? result,
  Object? checkedNote = _unset,
  Object? checkedByName = _unset,
}) =>
    InventorySnapshotItem(
      itemId: itemId, name: name, quantity: quantity, unit: unit,
      result: result ?? this.result, onLoan: onLoan,
      borrowerName: borrowerName, deleted: deleted,
      checkedNote: identical(checkedNote, _unset)
          ? this.checkedNote
          : checkedNote as String?,
      checkedByName: identical(checkedByName, _unset)
          ? this.checkedByName
          : checkedByName as String?,
    );
```

`InventoryAssignmentDetail` 不需要 copyWith（构造只有 assignment/items 两字段，L1500 直接重构即可，原稿称两处都加是多余的）。

**2. 本地乐观更新替代整页重拉**：抽 `_applyLocal` + 改 `_setResult` L73-93。定版要点（二次点检修订）：① 回滚只还原该行旧值，不整表还原 `prev`（整表还原会抹掉期间批量/校准的更新）；② 入口加 busy/batch 守卫——行按钮虽在 busy 时禁用（L556），但扫码路径 `_locateByItem`（L205）与 AppBar 扫码按钮（L326-330）不受禁用，可重入；③ 乐观时清 checkedByName（避免显示上一位核验人），成功后 silent 校准补齐真名；④ provider/houseId 在 await 前捕获：

```dart
int _mutationGen = 0; // 乐观变更代次，silent 校准防覆盖用（见第 3 点）

void _applyLocal(String itemId, String result, String? note) {
  final detail = _detail;
  if (detail == null || !mounted) return; // 批量 await 后页面可能已销毁
  _mutationGen++;
  setState(() {
    _detail = InventoryAssignmentDetail(
      assignment: detail.assignment,
      items: [
        for (final it in detail.items)
          it.itemId == itemId
              ? it.copyWith(
                  result: result, checkedNote: note, checkedByName: null)
              : it,
      ],
    );
  });
}

Future<void> _setResult(InventorySnapshotItem item, String result,
    {String? note}) async {
  if (!mounted || _busyItemId != null || _batchRunning || _detail == null) {
    return;
  }
  final provider = context.read<InventoryProvider>();
  final houseId = _houseId;
  final prevItem = _detail!.items.firstWhere(
      (it) => it.itemId == item.itemId, orElse: () => item);
  setState(() => _busyItemId = item.itemId);
  _applyLocal(item.itemId, result, note); // 先本地改行，滚动与列表不动
  try {
    await provider.check(houseId, widget.assignmentId,
        itemId: item.itemId, result: result, note: note);
    if (mounted) _load(silent: true); // 校准核验人/他人改动，不置 _loading
  } catch (e) {
    if (mounted) {
      // 只回滚该行
      final detail = _detail;
      if (detail != null) {
        _mutationGen++;
        setState(() {
          _detail = InventoryAssignmentDetail(
            assignment: detail.assignment,
            items: [
              for (final it in detail.items)
                it.itemId == item.itemId ? prevItem : it,
            ],
          );
        });
      }
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyErrorDetail(e.toString()))));
    }
  } finally {
    if (mounted) setState(() => _busyItemId = null);
  }
}
```

注意 `_applyLocal` 内含 setState，调用前 `_busyItemId` 的 setState 与它相邻两次 rebuild 可合并为一次（把 `_busyItemId = item.itemId` 并入 `_applyLocal` 的 setState 前先赋值），实施时顺手合并即可，不影响正确性。`friendlyErrorDetail` 现有 import 已覆盖（L67/L88 在用）。

**3. 顶部计数本地派生 + silent 校准**：chip L368-374 的 `a.foundCount` 等改为从 `items` 现算（在 `_buildBody` L350 后算好）：

```dart
final found = items.where((i) => i.result == 'present').length;
final missing = items.where((i) => i.result == 'missing').length;
final skipped = items.where((i) => i.result == 'skipped').length;
// 共 items.length（与服务端 total_count 同源：快照长度，inventory.py:214/540）
```

口径与服务端 `_recount` 一致（已核，见现状），不再是原稿的「实施时确认」。silent 校准定版为**必做**（不是原稿的「推荐兜底」）：不做则核验人永远空白、他人改判不可见。给 `_load` 加参数并防竞态——silent 请求在途时用户又勾下一件，旧快照返回会覆盖新乐观态，故用 `_mutationGen` 校验，期间有新变更则丢弃本次校准（下一次成功会再校准）；silent 失败保留现有 detail、不进错误态（build L344 `_error != null` 优先于 detail，置 _error 会把好列表换成错误页）：

```dart
Future<void> _load({bool silent = false}) async {
  if (silent && _detail == null) silent = false; // 无本地数据时按首载走
  final genAtStart = _mutationGen;
  if (!silent) {
    setState(() {
      _loading = true;
      _error = null;
    });
  }
  try {
    final d = await context
        .read<InventoryProvider>()
        .assignmentDetail(_houseId, widget.assignmentId);
    if (!mounted) return;
    if (silent && genAtStart != _mutationGen) return; // 期间有新乐观变更，丢弃
    setState(() => _detail = d);
  } catch (e) {
    if (!silent && mounted) {
      setState(() => _error = friendlyErrorDetail(e.toString()));
    } // silent 失败静默保留本地态
  } finally {
    if (!silent && mounted) setState(() => _loading = false);
  }
}
```

下拉刷新 `onRefresh: _load`（L353）与重试 `onRetry: _load`（L346）tear-off 兼容可选命名参数，仍走非 silent。盘完最后一件：本地计数即时满格；status 转 done 由服务端 `_recount` 完成、经 provider `loadMyAssignments` 反映到分派列表，本页无完成态 UI 需要更新（现状即如此，非本批新增缺口）。

**4. 批量同理**：`_markAllPresent` 循环 L125-140 内每成功一件调 `_applyLocal(item.itemId, 'present', null)`（与 `_batchDone++` 的 setState L139 合并：先 `_applyLocal` 再 setState 计数，或把计数并入同一帧，实施时取一）；失败行不本地改、汇总文案不变；取消语义不变（项间生效 L126，已成功保留）。结束 L146 的 `await _load()` 改 `_load(silent: true)` 校准一次（不 await 阻塞汇总 SnackBar L153-160 亦可，保留 await 但 silent 不闪屏；注意 silent 的 gen 校验：批量期间每次 `_applyLocal` 都递增 `_mutationGen`，结束校准的 genAtStart 在批量后取，不受影响）。

**5. provider 侧**：`check()`（inventory_provider.dart:151-167）成功后 `loadMyAssignments` 刷新分派计数，保留不动。代价明示：批量 N 件 = N 次 check + N 次 loadMyAssignments（现状已有，非本批引入），本批不优化。

### 验收

- 勾选任意行：无 spinner、滚动位置不变、行状态与顶部计数即时变；核验人先消失、silent 校准后显示当前用户真名；改判后旧备注消失（与服务端一致）。
- 断网勾选：该行回滚原状态/原核验人 + 错误提示，其他行不受影响。
- 快速连勾两件：第二件乐观态不被第一件的 silent 校准覆盖。
- 批量全部标在位：逐行变绿、进度计数走、结束无整页闪烁；中途取消已成功保留；单件失败汇总不变。
- 扫码定位勾选与按钮勾选同路径；busy 期间扫码不重入。
- 命令：`cd app && flutter analyze --no-pub lib/pages/inventory/inventory_check_page.dart lib/models/models.dart && flutter test --no-pub --exclude-tags ui_golden test/inventory_concurrent_load_test.dart test/inventory_detail_actor_test.dart`。注意两测试分别覆盖 provider 并发加载与核验人模型解析，均不覆盖本页乐观更新；copyWith 哨兵清 null 建议补一条模型单测（checkedNote/checkedByName 清除与保留两分支）。

### 回退

两文件一批 revert（页面 + models copyWith；provider 不动，二次点检修订：原稿称三文件）；copyWith 为新增方法，回退无副作用。服务端接口不变。

---

## 四、订单导入预览：状态筛选 + 紧凑行

文件：`app/lib/pages/add/order_batch_preview_page.dart`（534 行）

### 现状（二次点检修订：行号重核）

- 顶部已有三态统计 chip（Row L279-296，chip L281-288，「缺数量按 1 件补全」按钮 L290-294），但**不可点筛选**；100 行时找缺字段行靠滚。
- 每行大卡约 130dp（状态胶囊 L435-438 + 品名 TextField L440-456 + 数量/单价/日期行 L458-500 + 提示行 L501-516），100 行 ≈ 18 屏（全展开口径）。
- `_rowState(i)` L113-120 三态现成，计数 getter L122-138 现成；控制器按原始下标（声明 L45-49、初始化 L78-92）；行高问题源于所有行都展开编辑字段。品名/数量有 onChanged setState（L455/L470），单价/日期无（L476-497，L53 注释说明靠 `_dirty` 快照 L62-73 捕捉）。
- ListView.builder 已懒加载（L298-304）；但每次 build 都全量跑 `_duplicateRows()`（L250，O(行数×全部物品)）与三个计数 getter，100 行时每次按键 rebuild 都有此开销——本批不新增同级开销（见下），既有开销不在本批优化范围。

### 改法

**1. 状态筛选（冻结快照定版）**：二次点检修订——原稿「筛选下编辑使行即时消失是预期行为」与后文 ⚠️ 自相矛盾，且实际后果不可接受：缺字段筛选下在数量框键入「1」，onChanged（L470）即时 rebuild，行当场消失、焦点丢失、单价/日期没机会补。定版为**点 chip 时冻结可见下标快照**，编辑期间行不消失、状态胶囊与顶部计数实时更新，再点同一 chip 刷新快照、点「全部」解除：

```dart
_RowState? _filter; // null=全部
List<int>? _filteredRows; // 点 chip 时冻结的可见下标（原始下标）

void _applyFilter(_RowState? state) {
  setState(() {
    _filter = state;
    _filteredRows = state == null
        ? null
        : [
            for (var i = 0; i < widget.drafts.length; i++)
              if (_rowState(i) == state) i,
          ];
  });
}
```

build 内 ListView（L298-304）改为先算局部量再用（不要把 getter 在 itemCount/itemBuilder 各算一遍）：

```dart
final visibleRows = _filteredRows ??
    [for (var i = 0; i < widget.drafts.length; i++) i];
// Expanded(child: visibleRows.isEmpty
//   ? const Center(child: Text('该状态下暂无行'))  // 筛选结果为空占位
//   : ListView.builder(
//       padding: const EdgeInsets.all(AppSpacing.lg),
//       itemCount: visibleRows.length,
//       itemBuilder: (context, k) => _buildRow(context, visibleRows[k], dupRows),
//     ))
```

控制器按原始下标 i 取，过滤只改可见映射，编辑状态不丢；`_confirm`（L173-245）遍历全部草稿，**筛选不影响入库范围**，确认按钮计数仍是全量就绪数。批量补全 `_fillMissingQuantity`（L162-171）后冻结快照不自动刷新（行变就绪仍留在缺字段视图，胶囊实时变「就绪」），用户再点 chip 刷新——验收时按此口径，不要当 bug。

chip 可点化：`_buildStatChip`（L336-352）签名加 `selected` 与 `onTap`，Semantics 补 `button: true, selected: selected`（现只有 container+label L337-339，可点后读屏须报按钮与选中态），Container decoration 加选中边框 `border: selected ? Border.all(color: fg) : null`，外包 InkWell（圆角裁剪用 InkWell 的 borderRadius: BorderRadius.circular(AppRadius.pill)）。顶部加「全部 N」chip（`_applyFilter(null)`，selected = _filter == null）。布局定版：现有 Row（L279-296）含 Spacer + 补全按钮，加第四个 chip 在 360dp 必溢出——改 `Wrap(spacing: AppSpacing.sm, runSpacing: AppSpacing.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [...四 chip..., if (_incompleteCount > 0) 补全按钮])`，删 Spacer 与 SizedBox 分隔。

**2. 紧凑行**：就绪/跳过行默认折叠为一行摘要，点开才展开编辑；缺字段行默认展开（需要补）。加 `final Set<int> _expanded = {};`，`_buildRow` 在 L403 `dimmed` 之后、`return Container`（L406）之前插入：

```dart
final expanded = _expanded.contains(i) || state == _RowState.incomplete;
if (!expanded) {
  final priceText = _priceC[i].text.trim();
  final dateText = _dateC[i].text.trim();
  return Container(
    margin: const EdgeInsets.only(bottom: AppSpacing.sm),
    decoration: BoxDecoration(
      borderRadius: const BorderRadius.all(Radius.circular(12)),
      color: dimmed ? scheme.surfaceContainerHighest : scheme.surface,
    ),
    child: ListTile(
      dense: true,
      leading: _buildRowStateChip(context, state),
      title: Text(
          _nameC[i].text.trim().isEmpty ? '（未命名）' : _nameC[i].text,
          maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('×${_qtyC[i].text}'
          '${priceText.isEmpty ? '' : ' · ¥$priceText'}'
          '${dateText.isEmpty ? '' : ' · $dateText'}'
          '${dupRows.contains(i) ? ' · 已有同名' : ''}',
          maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: IconButton(
        tooltip: _skip[i] ? '取消跳过' : '跳过此行',
        onPressed: () => setState(() => _skip[i] = !_skip[i]),
        icon: Icon(_skip[i] ? Icons.undo_outlined
            : Icons.remove_circle_outline,
            size: AppIconSize.md,
            color: dimmed ? scheme.onSurfaceVariant : scheme.outline),
      ),
      onTap: () => setState(() => _expanded.add(i)),
    ),
  );
}
```

与原稿差异（二次点检修订）：① 删编辑 IconButton——整行 onTap 已展开，双 IconButton + 状态胶囊在 360dp 下把标题挤没；展开入口靠整行点按，读屏由 ListTile 语义承载。② 摘要补日期、品名空兜底「（未命名）」（跳过行可无品名）、副标题限一行省略。③ 单价摘要显原文：非法输入（如「abc」）会显「¥abc」，与展开态所见一致、入库时 parseDouble（L187）严格解析丢弃，不另做格式化掩盖。紧凑行高约 56-64dp（含 margin）；100 行全就绪约 8 屏，缺字段行仍展开，混合场景按比例——impl/00 V3-4「18 屏→8 屏」是全就绪口径，验收不要拿混合草稿对 8 屏。

展开态收起按钮：现有 `_buildRow` 主体 Column（L430-518）末尾加，仅当 `state != _RowState.incomplete` 时显示（缺字段强制展开，收起按钮点了也收不掉，不要给假入口）：

```dart
if (state != _RowState.incomplete)
  Align(
    alignment: Alignment.centerRight,
    child: TextButton(
      onPressed: () => setState(() => _expanded.remove(i)),
      child: const Text('收起'),
    ),
  ),
```

单价/日期 onChanged 定版为**不加**（二次点检修订，推翻一次点检 ⚠️①）：摘要在收起动作的 setState 时现读控制器文本，天然最新；两字段不影响 `_rowState`/计数/查重，加 onChanged 只会让每次按键全页 rebuild（含 `_duplicateRows` 全量查重）无收益。`_dirty` 快照（L62-73）照常捕捉两字段修改，离开保护（PopScope L253-270）不受影响。

跳过行分支：跳过缺字段行 → state=skipped 变紧凑；取消跳过 → 回 incomplete 自动展开。`_expanded` 含已补全行时保持展开直到手动收起。`_importing` 期间筛选/展开/跳过仍可点（现状跳过亦然），入库清单已在 `_confirm` L180-190 收集完毕，改跳过只影响界面计数不影响已提交批次——维持现状，不在本批加禁用。

**3. 批量助手保留**：「缺数量按 1 件补全」（L290-294，方法 L162-171）与离开保护 `_dirty`（L62-73）不动；补全后缺字段行变就绪，但若在 `_expanded` 中或处于冻结筛选视图，不自动折叠/消失（见上定版），与原稿「自动折叠」说法不同，以本版为准。

### 验收

- 点「缺字段 N」只剩缺字段行且展开可编辑；编辑补全过程中行不消失、计数实时减一、胶囊变就绪；再点同一 chip 快照刷新行消失；点「全部」恢复全量；筛选为空有占位文案。
- 就绪行紧凑一行（品名/数量/单价/日期/同名提示），点开编辑、收起后摘要更新；跳过/取消跳过在紧凑态可用；缺字段行无收起按钮。
- 顶部四 chip + 补全按钮 360dp/1.3× 字号不溢出（Wrap 换行）；chip 读屏报按钮与选中态。
- 脏检查、确认入库计数（筛选不影响）、CSV/截图双通道回退层数（L225-232）不受影响。
- 命令：`cd app && flutter analyze --no-pub lib/pages/add/order_batch_preview_page.dart && flutter test --no-pub --exclude-tags ui_golden test/order_extract_json_recovery_test.dart test/order_extract_numbers_test.dart`（两测试覆盖解析层不覆盖本页；无专属页面测试，真机 100 行草稿验证滚动、筛选与编辑不丢焦点）。

### 回退

单文件 revert；草稿数据结构与入库接口不变。

---

## 总验收与提交粒度

四批四提交，每批：`flutter analyze --no-pub` 相关文件零新增告警、`flutter test --no-pub --exclude-tags ui_golden` 不新增失败（impl/00 §7.1 门禁口径，二次点检修订：原稿裸 `flutter test` 会带 Golden，与 00 不一致）、真机走对应验收条目。四页均不在 Golden 场景内（ui_golden_preview_test 无此四页），本批不更新 Golden 基线。任一批出问题单独 revert，不牵连其余。
