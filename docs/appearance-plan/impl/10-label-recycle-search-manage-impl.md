# 实施文档 10：标签 / 回收站 / 断舍离 / 搜索 / 分类管理 / 备份 / AI 设置

基线：HEAD `e10c503`，v1.15.4+127（2026-12-31 经 GitHub 只读核对，未 clone、未改仓库代码）。
配套概念图：label-print / recycle / declutter / search / categories / backup / ai-settings。
总纪律：暖米白 #F3F4EF / 卡面 #FAFAF7 / 鼠尾草绿 #3B6E5A，无阴影色阶分层，超椭圆圆角，正常状态无绿色成功标记，warning 只做文字/图标色不做容器底。

先说清已落地、不要重做的：标签绑码中禁用打印/分享/热敏（v1.15.4 A2）、断舍离「留着」可撤销（v1.14.0 F3）、分类删除文案与服务端对齐（v1.15.4 A6）、备份全量恢复独立危险分区（v1.14.0 F3-B2.2）、备份指南四样必备含 documents/（v1.13.15 M10）、搜索历史 chip（聚焦且空词下拉，search_filter.dart:100-260）、搜索无结果空态带「清除筛选」（empty_states.dart:68-129）、本机 AI 测试连接（ai_provider_detail_page.dart:97-190 → `AiProviderProvider.testConnection`）、家庭 AI 测试连接（family_ai_card.dart:471-495 → 服务端 `POST /api/houses/{id}/ai-config/test`，仅屋主）。本篇做的是这些之后的剩余缺口。

> 【修订落实标注】文末「点检修订」已逐条并入正文并删除原文末节：§1 标签第四态 unknown、§2 deletedAt sentinel + ceil 口径 + 保留期未知不编数、§3 restoreItem 真实代码 + freed 回滚 + 仅最后一件可撤销、§4 命中映射接口 + 分组 builder、§5 计数口径定版、§6「上次完整备份」措辞、§7 AI 两路径复用现有实现（核对后修正原修订「无 models 拉取」的判断，见 §7）。每节末补粗略工时（单人、含单测与 Golden 人工审 diff，不含真机与发版等待）。

---

## 1. 标签：绑码状态前置（app/lib/pages/qr/qr_label_page.dart，505 行）

### 现状
- L130 `_binding`、L140 initState 自动 `_bindCodeIfNeeded()`、L144-178 绑码逻辑：无短码且 payload 为 `tidy://item|space/{id}` 时 POST bind-code，成功换 `tidy://bind/{code}` 并回填 `_shortCode`，失败降级 UUID 深链 + SnackBar 告知（L164-175）。
- L180-186 `_showBindingSnack`；打印/分享/热敏入口在 `_binding` 时禁用（L188-192、234-238、265-269，AppBar L314-330，底部按钮 L420 起）。
- 缺口：① 绑码**失败后**降级标签仍可直接打印，用户可能把临时深链贴上实物，之后详情页重新生成短码，两张标签并存且旧的无短码；② 状态只在生成中有一行提示（L336-354），已绑定/已降级无常驻状态行；③ 失败后无「重试绑码」入口，只能退出重进。
- 【修订落实】三态不够：payload 已是 `tidy://bind/{code}` 但 `widget.shortCode` 为 null 时（调用方只传 payload），按短码判定会误判降级并弹确认；未知格式 payload（L150 `!isItem && !isSpace` 直接 return、不绑码）也不应显示「短码未生成 + 重试」，重试永远 no-op。须第四态 unknown。

### 改法
新增四态枚举，状态行常驻预览上方，失败态打印/分享改为二次确认（不硬禁——离线场景深链标签仍可用，硬禁会堵死）。bound 同时认 `_shortCode` 与 payload 前缀 `tidy://bind/`；fallback 只认 item/space 深链；其余 unknown 只显示中性说明、无重试、无确认。

```dart
enum _BindState { binding, bound, fallback, unknown }

String? get _displayCode {
  if (_shortCode != null && _shortCode!.isNotEmpty) return _shortCode;
  const prefix = 'tidy://bind/';
  if (_payload.startsWith(prefix)) {
    final code = _payload.substring(prefix.length);
    if (code.isNotEmpty) return code;
  }
  return null;
}

_BindState get _bindState {
  if (_binding) return _BindState.binding;
  if (_displayCode != null) return _BindState.bound;
  if (_payload.startsWith('tidy://item/') ||
      _payload.startsWith('tidy://space/')) {
    return _BindState.fallback; // 本应绑码而未绑上：失败降级
  }
  return _BindState.unknown; // 未知格式：本就不绑码，不催重试
}
```

重试复用 `_bindCodeIfNeeded`：它开头有 `_shortCode` 非空与 `_binding` 双守卫（L145-146），失败态短码为空、可重入，连点不会并发绑码。

```dart
Future<void> _retryBind() async {
  if (_binding || _bindState != _BindState.fallback) return;
  ScaffoldMessenger.of(context).removeCurrentSnackBar();
  await _bindCodeIfNeeded();
}
```

【修订落实】失败提示二选一，定版只留常驻状态行：删 `_bindCodeIfNeeded` catch 里的失败 SnackBar（L168-174），保留 `debugPrint`（L166）。状态行已含「未生成 + 重试」，SnackBar 再说一遍只会顶掉后续操作反馈。注意 v1154_guard_test 只断言生成中文案，不受影响。

状态行替换 L336-354 的 `if (_binding)` 块：

```dart
Padding(
  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
  child: Row(children: [
    if (_bindState == _BindState.binding) ...[
      const SizedBox(width: 16, height: 16,
          child: CircularProgressIndicator(strokeWidth: 2)),
      const SizedBox(width: AppSpacing.sm),
    ],
    Expanded(child: Text(switch (_bindState) {
      _BindState.binding => '标签生成中，生成后可打印或分享',
      _BindState.bound => '已绑定短码 $_displayCode，打印后扫码直达',
      _BindState.fallback => '短码未生成，当前为深链标签；建议重试后再打印',
      _BindState.unknown => '标签内容已生成，可打印或分享',
    }, style: AppText.bodySmall(context))),
    if (_bindState == _BindState.fallback)
      TextButton(onPressed: _retryBind, child: const Text('重试')),
  ]),
),
```

失败态输出二次确认：在 `_shareLabel/_printLabel/_printThermal` 的 `_binding` 检查之后各插入（或抽 `_confirmFallbackIfNeeded()` 三处共用，推荐抽取，返回 bool）：

```dart
Future<bool> _confirmFallbackIfNeeded() async {
  if (_bindState != _BindState.fallback) return true;
  final ok = await showActionConfirmDialog(
    context: context,
    title: '短码未生成',
    message: '这张标签只有深链、没有短码。贴上实物后若再生成短码，'
        '会出现两张不同的标签。建议先重试绑码。仍要继续吗？',
    confirmLabel: '仍要继续',
    danger: false, // 深链仍可扫，不是危险操作
  );
  return ok == true && mounted;
}
// 三个入口：if (!await _confirmFallbackIfNeeded()) return;
```

import 新增 `../../widgets/danger_confirm_dialog.dart`（`showActionConfirmDialog` 所在文件，备份页/断舍离页同款 import）。

### 操作顺序
1. 加枚举、getter 与确认方法；2. 删失败 SnackBar、换状态行；3. 三个输出入口加确认；4. 热敏预览区（L381 起「58mm 热敏直印预览」标题下）同步一行 fallback 提示，避免只看热敏预览的人漏看。
验收：飞行模式进标签页→状态行显示未生成+重试（无 SnackBar 重复）→点打印弹确认→取消不打印；恢复网络点重试→状态变已绑定、payload 变 bind 码；已绑码物品进入直接显示已绑定无闪烁；构造 payload=`tidy://bind/AB12`、shortCode=null 进入→显示已绑定 AB12、不弹确认；未知格式 payload→中性说明、无重试、打印不弹确认。
回退：整文件 revert；状态行与确认互相独立，可只退确认保留状态行。
粗略工时：0.5 天（含四态单测/守卫断言更新）。

---

## 2. 回收站：剩余天数倒计时（服务端 + 客户端）

### 现状
- 服务端保留期默认 30 天（`server/app/services/recycle.py:62-76`，环境变量 `TIDY_RECYCLE_RETENTION_DAYS` 可覆盖、0 关闭、非法回退 30），启动惰性清理 `purge_expired_recycle`（L79-164，v1.15.4 A1 已修：join 空间只删 `Space.type=='recycle'` 且 `deleted_at < cutoff`，cutoff = now − days）。
- `deleted_at` 服务端有（models.Item，recycle.py:54 首次入回收站时写 `utc_now_naive()`），但 **`ItemOut` 未暴露**（schemas.py:272-307 无此字段），客户端 Item 模型也无 deletedAt（models.dart:258 起，只有 originalSpaceId/originalHouseId）。客户端现在算不出剩余天数——这是本节唯一需要动服务端的地方。
- 回收站不是独立页，是空间体系里的特殊空间。卡片在 space_tab.dart：网格 `_buildGridItemCard`（L438-466，metaText=`×数量` L447）、列表 `_buildItemCard`（L470-497，subtitle=分类 L482）；两处 `isSpecialSpace = spaceType == 'recycle' || spaceType == 'trash'`（L440/473），pending 不在此列。
- 【修订落实】Item.copyWith 全字段 `?? this.x` 模式（models.dart:402-470），新增 deletedAt 若照抄则**无法清回 null**，恢复后本地模型残留旧值。须 sentinel 写法（见改法 3），不能只靠整表重载兜底。

### 改法（四步，服务端先行）
1. `server/app/schemas.py` ItemOut 加一行（放在 original_house_id 后，L278）：
```python
deleted_at: OptionalInstantDT = None  # v12 软删时间（naive UTC，序列化补 Z，与 created_at 同口径）
```
时区定版：deleted_at 存 `utc_now_naive()`，用现成的 `OptionalInstantDT`（schemas.py:19-21）序列化补 Z，与 created_at 同口径，客户端 `DateTime.parse` 后即 UTC，勿再手写 naive 解析。
2. 保留期天数让客户端知道，不要在客户端硬编码 30：`GET /api/health`（main.py:308-316，勿写成 /health）响应加 `"recycle_retention_days": recycle_retention_days()`（recycle.py:67 现成函数，main.py:80 已 import 过同名函数，注意作用域：health 在模块级，需模块级 import 或函数内 import）。【修订落实】客户端读不到该字段（旧服务端/请求失败）时**不默认 30 编数**：retentionDays 记 null，倒计时降级为「回收站中」不带天数，说明条不写具体天数（见改法 4）；设置页/服务器连接页的 health 信息行顺带显示该值（可查来源），无现成展示位则只在回收站说明条注明「保留期由服务端配置」。客户端进入回收站时读一次 health 即可，不落 prefs（避免切服务器后串值；要缓存必须按服务器档案命名空间，不值得）。
3. 客户端 models.dart Item 加 `final DateTime? deletedAt;`（构造参数、fromJson 解析 `deleted_at` 用 `_parseDateOrNull`、toJson `'deleted_at': _dateToJson(deletedAt)`，照 originalSpaceId 的位置 L263/299/335/371）。copyWith 用 sentinel，只改 deletedAt 一字段、不重构全表：
```dart
class Item {
  // ...既有字段...
  final DateTime? deletedAt;
  static const Object _unset = Object(); // sentinel：区分「不传」与「传 null 清空」

  Item copyWith({
    // ...既有参数不变...
    Object? deletedAt = _unset,
  }) => Item(
        // ...既有赋值不变...
        deletedAt: identical(deletedAt, _unset)
            ? this.deletedAt
            : deletedAt as DateTime?,
      );
}
// 清空：item.copyWith(deletedAt: null)；保留：item.copyWith(name: 'x')
```
（originalSpaceId/originalHouseId 有同类问题，但恢复路径走 loadItems 整表重载、不靠 copyWith 清理，本节不扩围；将来本地 patch 恢复时再同法处理。）
4. 展示：【修订落实】只对 recycle 生效，trash/pending 不动。space_tab 两处卡片先算 `final isRecycle = spaceType == 'recycle';`（保留 isSpecialSpace 管滑动动作），再替换文案：
```dart
// 列表卡 L482
subtitle: isRecycle
    ? recycleRemainingLabel(item.deletedAt, retentionDays)
    : item.category ?? '未分类',
// 网格卡 L447（数量在回收站无意义）；defaultSubLines 保持分类
metaText: isRecycle
    ? recycleRemainingLabel(item.deletedAt, retentionDays)
    : '×${item.quantity}',
```
纯函数放 utils 并单测。【修订落实】天数口径改 ceil：服务端在 `deleted_at < now − retention` 时清理，即到期时刻 = deletedAt + retention 天；剩余时长向上取整到天，刚移入显示「剩 30 天」、到期前最后一刻显示「剩 1 天」、过期未清（等下次启动惰性清理）显示「即将自动清理」。原 inDays 截断口径在边界差一天，弃用。now 注入以便单测：
```dart
String recycleRemainingLabel(DateTime? deletedAt, int? retentionDays,
    {DateTime? now}) {
  if (retentionDays != null && retentionDays <= 0) return '不会自动清理';
  if (deletedAt == null || retentionDays == null) return '回收站中';
  final remain = deletedAt.toUtc()
      .add(Duration(days: retentionDays))
      .difference((now ?? DateTime.now()).toUtc());
  if (remain <= Duration.zero) return '即将自动清理';
  final left = (remain.inMicroseconds / Duration.microsecondsPerDay).ceil();
  if (left <= 3) return '剩 $left 天自动清理'; // 渲染层对 ≤3 天用 error 字色
  return '剩 $left 天';
}
```
回收站列表顶部加一行说明条（只在 space.type=='recycle' 时插入列表头）：retentionDays 已知且 >0 时「物品在回收站保留 $retentionDays 天，到期自动彻底删除；恢复后不再计时。」；=0 时「回收站自动清理已关闭，物品不会到期删除。」；null 时「物品在回收站中，恢复后回到原位置。」（不写天数）。垃圾桶**不**同理：`purge_expired_recycle` 只删 recycle（recycle.py:101-110），trash 数量归零入桶虽写 deleted_at 但不被自动清理，显示倒计时是假信息；pending 同理不显示。

### 操作顺序与验收
服务端字段+health 字段先发（向后兼容，旧客户端忽略新字段）→ 客户端模型（含 sentinel 单测：copyWith(deletedAt:null) 清空、不传保留）→ 展示。验收：移入回收站显示「剩 30 天」（ceil 口径）；改服务端 deleted_at 为 28 天前显示「剩 2 天」且字色转 error；deleted_at 为 30 天零 1 小时前显示「即将自动清理」；retention=0 显示不会自动清理；旧服务端（health 无字段）只显示「回收站中」不编天数；垃圾桶/待处理无倒计时；恢复后回普通空间无残留文案、本地 deletedAt 为 null。
回退：客户端展示可单独 revert，服务端多字段无害保留。
粗略工时：服务端 0.5 天 + 客户端 0.5~1 天（含 ceil/sentinel 单测与 health 契约测试更新）。

---

## 3. 断舍离：撤销补齐（app/lib/pages/stats/declutter_page.dart，440 行）

### 现状
- 「留着」已可撤销：L274-296 SnackBar 撤销把 id 从 `_dismissed` 移除并持久化。
- 「犹豫」沉底（L302-305、犹豫 chip L250-259 可点删取消），无撤销可接受。
- 缺口：「移入回收站」只有结果 SnackBar（L344-350），**无撤销**——移错了要去回收站手动恢复。移入走 `_declutter`（L322-356）：确认框 → `itemProvider.deleteItems([item])`（L336，内部逐个 DELETE 后统一 `loadItems` 重载，item_provider.dart:800-822）→ `_freedCount++ / _freedValue += price×quantity / _dismissed.add(id)`（L339-343，注意此处 `_dismissed` 只改内存、未持久化，重启后物品在回收站本就不进候选）。
- 【修订落实】原稿的 `restoreFromRecycle(item)` 不存在。现成路径是 `ItemProvider.restoreItem(item, targetSpaceId)`（item_provider.dart:852-855，现无调用方）：内部 `_itemsApi.move(item.id, targetSpaceId)` + `loadItems(item.houseId)`，**抛异常、不返回 bool**，须 try/catch。targetSpaceId 须取服务端已记的 `originalSpaceId`——但候选卡里的 `item` 是移入**前**的快照，其 originalSpaceId 是旧值/null，不能直接用；`deleteItems` 已在内部 loadItems 重载，故移入成功后从 `itemProvider.allItemsSnapshot` 按 id 取 fresh item，其 originalSpaceId 才是服务端刚记的原位置。fresh item 找不到或 originalSpaceId 为空时不能撤销，只能提示去回收站手动选位置。

### 改法
只改 `_declutter` 成功分支（L338-350），撤销时同步回滚 freed 统计与 `_dismissed`：

```dart
if (ok > 0) {
  final freedValue = (item.price ?? 0) * item.quantity;
  setState(() {
    _freedCount++;
    _freedValue += freedValue;
    _dismissed.add(item.id); // 移回收站后不再出现在清单（不持久化，见现状）
  });
  // deleteItems 内部已 loadItems：取服务端回填 originalSpaceId 的 fresh item
  final fresh = itemProvider.allItemsSnapshot
      .where((i) => i.id == item.id)
      .firstOrNull;
  final targetSpaceId = fresh?.originalSpaceId;
  messenger.removeCurrentSnackBar(); // 连移时顶掉上一条：仅最后一件可撤销
  messenger.showSnackBar(SnackBar(
    content: Text(targetSpaceId == null || targetSpaceId.isEmpty
        ? '「${item.name}」已移入回收站，可在回收站恢复'
        : '「${item.name}」已移入回收站'),
    action: (targetSpaceId == null || targetSpaceId.isEmpty)
        ? null
        : SnackBarAction(
            label: '撤销',
            onPressed: () async {
              try {
                await itemProvider.restoreItem(fresh!, targetSpaceId);
              } catch (_) {
                messenger.showSnackBar(const SnackBar(
                    content: Text('撤销失败，请到回收站手动恢复')));
                return; // 失败不回滚 freed/dismissed，物品确实还在回收站
              }
              if (!mounted) return;
              setState(() {
                _dismissed.remove(item.id); // 候选清单是缓存快照，移除即重现
                _freedCount = _freedCount > 0 ? _freedCount - 1 : 0;
                _freedValue -= freedValue;
                if (_freedValue < 0) _freedValue = 0; // 浮点兜底
              });
              // 不 _persistIds：_declutter 的 _dismissed 本就未持久化，
              // 在此持久化会把其余已断舍 id 一并写死，改变既有语义。
            },
          ),
  ));
}
```

要点：
- 【修订落实】freed 回滚与 `_dismissed` 回滚同生共死，只在 restoreItem 成功后执行；失败保留统计（决断确实发生了）并告知去回收站手动恢复，不静默。
- 【修订落实】连移多件时 SnackBar 互相顶掉，验收口径定版为**仅最后一件可撤销**（前几件去回收站恢复，文案不承诺逐个撤销）；不做 SnackBar 队列（队列会让撤销入口滞留数十秒、与清单状态脱节）。
- `firstOrNull` 需 `package:collection` 或手写循环；declutter_page 现未 import collection，手写 `for` 查找或加 import 二选一，勿假设已有。
- 候选卡大图化（概念图）不在本批：现卡无缩略图（L231-319 只有名称/闲置信息/三按钮），加 72dp 图需接 RemoteImage/BudgetedFileImage 并处理无图占位，单独立项；闲置信息行（L263-269）与三按钮等宽口径不变，移出不用危险红（L330 注释已定，勿改）。

验收：移入→撤销→物品回原空间、重回候选清单、「本次决断」件数与释放价值同步回退；移入→不撤销→回收站可见剩余天数（§2）；连移三件→只有第三件有撤销入口，前两件在回收站可恢复；断网点撤销→提示去回收站手动恢复、统计不回滚；originalSpaceId 为空（构造数据）→无撤销按钮、文案指路回收站。
回退：只退成功分支 SnackBar 一段。
粗略工时：0.5 天（含 widget 测试：撤销成功/失败两路）。


---

## 4. 搜索：分组结果（app/lib/providers/item_provider.dart + app/lib/pages/home/home_tab.dart）

### 现状
- 搜索是首页内联过滤：`_matchesSearchQuery`（item_provider.dart:300-341）按序匹配名称/分类/标签/备注/空间名（`_spaceNames` 缓存 L28）/日期/扩展属性（`_itemAttributes` 缓存 L26），`_applyFilters`（L229-288）再叠加分类、标签、空间筛选并排序，结果 `items` 单列表平铺，无分组、无「搜的是什么」提示。
- 已落地勿重做：历史 chip（search_filter.dart:100-260，聚焦且空词下拉、点击填词、清空调 `_clearSearchHistory` L57）、空间名命中已有独立「空间」分组卡（home_tab.dart:520-585，限高 28% 屏高、与物品列表独立计数）、无结果空态带清除筛选（empty_states.dart:68-129）。缺的只有物品结果按命中原因分组。
- 列表组装在 home_tab `_buildItemList`（L496-586）：`itemProvider.items` → GridView.builder（L532-543）或 ListView.builder（L549-558），上方可能叠空间分组卡。GridView 无法放跨列段头，分组 builder 须换 sliver 组装（见改法 2）。

### 改法（不新建搜索页，在现有列表上分组）
1. 【修订落实】命中映射接口：命中判定依赖 provider 内部缓存，UI 不能自己算。`_matchesSearchQuery` 改为返回命中类型，`_applyFilters` 一次算完并缓存映射，UI 只读映射、不重算：

```dart
// item_provider.dart 顶层（或 domain/ 下新文件，二选一后全仓统一 import）
enum SearchHit { name, categoryTag, space, noteOther }

class ItemProvider extends ChangeNotifier {
  Map<String, SearchHit> _searchHits = const {};

  /// 当前搜索词下各物品的命中原因（itemId → SearchHit）。
  /// 仅含通过全部筛选（搜索+分类+标签+空间）的物品，与 [items] 同步更新；
  /// 搜索词为空时为空表。UI 分组只读此映射，勿在 build 里重算命中。
  Map<String, SearchHit> get searchHits => Map.unmodifiable(_searchHits);
  SearchHit? searchHitOf(String itemId) => _searchHits[itemId];

  /// 返回命中类型；搜索词为空或未命中返回 null（调用方区分：
  /// 空词 = 全通过，非空且 null = 不通过）。
  SearchHit? _searchHit(Item item) {
    if (_searchQuery.isEmpty) return null;
    final query = _searchQuery.toLowerCase();
    if (item.name.toLowerCase().contains(query)) return SearchHit.name;
    if (item.category?.toLowerCase().contains(query) ?? false) {
      return SearchHit.categoryTag;
    }
    if (item.tags?.toLowerCase().contains(query) ?? false) {
      return SearchHit.categoryTag;
    }
    if (item.note?.toLowerCase().contains(query) ?? false) {
      return SearchHit.noteOther;
    }
    final spaceName = _spaceNames[item.spaceId];
    if (spaceName?.toLowerCase().contains(query) ?? false) {
      return SearchHit.space;
    }
    // 日期、扩展属性：沿用现有 L323-339 逻辑，命中归 noteOther
    // ...
    return null;
  }
}
```

`_applyFilters` 相应改：先算 `final hit = _searchHit(item);`，搜索通过条件 = `_searchQuery.isEmpty || hit != null`，其余分类/标签/空间筛选与排序不变；过滤完成后 `_searchHits = {for (final i in _filteredItems) if (hitOf(i) != null) i.id: hitOf(i)!}`（实现时在 where 闭包里暂存 hit 映射，避免二次计算）。优先级即现有 if 链顺序：名称 > 分类/标签 > 备注 > 空间 > 日期/属性——同时命中备注与空间名的物品归「备注等」段、不进位置段，这是定版口径，验收按此写。`resetForServerSwitch`（L386-400）同步清 `_searchHits`。

2. 【修订落实】分组 builder：段头与件数口径定版为**当前筛选后**口径——分组对象是 `itemProvider.items`（已叠加分类/标签/模式筛选与排序），各段件数之和 = items.length，段内保持现有排序；搜索词为空不分组、走原 builder。段序固定：名称匹配 → 位置匹配 → 标签/分类 → 备注等，空段不显示。列表与网格共用 sliver 组装（替换 home_tab L529-559 的 listWidget 构造，空间分组卡的 Column 包裹 L576-585 不变）：

```dart
// home_tab _buildItemList 内，query 非空时：
final hits = itemProvider.searchHits;
const order = [
  (SearchHit.name, '名称匹配'),
  (SearchHit.space, '位置匹配'),
  (SearchHit.categoryTag, '标签/分类'),
  (SearchHit.noteOther, '备注等'),
];
final sections = <(String, List<Item>)>[
  for (final (hit, label) in order)
    if (items.where((i) => hits[i.id] == hit).isNotEmpty)
      (label, items.where((i) => hits[i.id] == hit).toList()),
];
// 兜底：映射缺失的物品（理论上不应发生）归入末段，勿静默丢件
final grouped = sections.fold<int>(0, (s, e) => s + e.$2.length);
assert(grouped == items.length);

Widget listWidget = SlidableAutoCloseBehavior(
  child: CustomScrollView(
    controller: itemScrollController,
    slivers: [
      for (final (label, sectionItems) in sections) ...[
        SliverToBoxAdapter(child: Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.xs),
          child: Text('$label ${sectionItems.length}',
              style: AppText.bodySmall(context).copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w500)),
        )),
        if (isGridView)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            sliver: SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: density.gridColumns,
                crossAxisSpacing: density.cardSpacing,
                mainAxisSpacing: density.cardSpacing,
                childAspectRatio: 0.78, // 与现 GridView 一致，勿改
              ),
              itemCount: sectionItems.length,
              itemBuilder: (context, index) => _buildGridItemCard(
                  context, sectionItems[index], itemProvider, spaceProvider),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            sliver: SliverList.builder(
              itemCount: sectionItems.length,
              itemBuilder: (context, index) => _buildItemCard(
                  context, sectionItems[index], itemProvider, spaceProvider),
            ),
          ),
      ],
      const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.lg)),
    ],
  ),
);
```

注意：滚动锚点逻辑（home_tab L504-518 视图切换 jumpTo）在 sliver 组装下仍用同一 controller，可保留；段头样式与现有「空间 N」分组头（L608-620）对齐，不新造样式。热门空间/标签不做（无数据依据，不发明）。

验收：搜空间名→位置段出现（同时命中名称/备注的物品按优先级归前段，属预期）；搜物品名→名称段在前；叠加分类筛选→段头件数随筛选后总数变、各段和=列表总数；网格模式段头跨整行、卡片比例不变；清词回全列表无残留段头；历史 chip 与空间分组卡行为不变。
回退：分组 builder 与枚举可独立 revert；只退 builder 保留映射无害。
粗略工时：1~1.5 天（provider 映射 + 双模式 sliver 组装 + 命中优先级单测）。

---

## 5. 分类管理：使用计数与删除影响（category_manager_page.dart 300 行 + category_provider.dart / tag_manager_page.dart 274 行）

### 现状
- 卡片只有图标+名称+编辑/删除（L119-170），**不显示使用计数**；`_categoryUsageCache` 是 `Map<String,bool>`（L26）只用于删除图标变灰（L156-158），逐个异步查 `isCategoryUsedByItems`（L44-50）——分类 N 个就发 N 次全量 `list()`（category_provider.dart:221-224，`_itemsApi.list()` 不带 houseId）。
- 删除确认已带影响数（L280-299，v1.15.4 A6），但 affected 按 `i.category == category.name` 名字匹配当前家庭快照，与服务端口径不一致。
- 【修订落实】口径核对结果：分类是**全局字典**（无 house 维度），服务端 `delete_category`（server/app/routers/categories.py:96-115）清的是**全库**所有 `category_id == 该分类` 的物品引用（含回收站/垃圾桶/待处理等特殊空间、含其他家庭），只清 id、保留 category 名称文字。标签同理全局（tags.py:74 起 delete_tag 同事务按逗号拆分精确清洗全库 tags 串）。而 `allItemsSnapshot` 只是当前家庭已加载物品——用它计数必然与服务端删除影响不一致（多家庭/特殊空间时偏小），原稿「本地派生计数」方案作废。

### 改法
计数口径定版：**与服务端删除清引用同口径**（全库、含特殊空间、按 id），一次全量 list 算完，替代 N 次 bool 查询。卡片计数与删除确认共用同一份数，不再出现两个数字。

1. `CategoryProvider` 新增（复用已有 `_itemsApi`，isCategoryUsedByItems 删除或保留转调，二选一并清理调用方）：
```dart
/// 全库分类使用计数（categoryId → 件数），口径与服务端 delete_category
/// 清引用一致：不带 houseId、含特殊空间。失败抛异常，调用方显示「—」勿显示 0。
Future<Map<String, int>> categoryUsageCounts() async {
  final items = await _itemsApi.list();
  final counts = <String, int>{};
  for (final i in items) {
    final cid = i.categoryId;
    if (cid != null) counts[cid] = (counts[cid] ?? 0) + 1;
  }
  return counts;
}
```
2. 页面：`Map<String,bool> _categoryUsageCache` 换 `Map<String,int>? _usageCounts`（null=未加载/加载失败）；`_refreshUsageCache` 改一次调用 `categoryUsageCounts()`，try/catch 失败置 null 不崩页。现有三处调用点（L40 加载、L77-81 build 内长度变化触发、L267 恢复默认后、L297 删除后）保留位置、只换实现；build 内 addPostFrameCallback 触发刷新的既有模式不顺手重构。卡片加 subtitle，子分类数从 `provider.subcategories` 本地数（已加载，无额外请求）：
```dart
subtitle: Text(_usageCounts == null
    ? '— 件物品'
    : '${_usageCounts![category.id] ?? 0} 件物品'
        ' · ${provider.subcategories.where((s) => s.categoryId == category.id).length} 个子分类'),
```
删除图标颜色改按 `(_usageCounts?[category.id] ?? 0) > 0`。删除确认 affected 改同口径：`final affected = _usageCounts?[category.id];`，为 null（计数加载失败）时文案降级为不带数字的「删除后物品保留，仅清空它们对该分类的引用…」，不拿当前家庭快照冒充全库数；文案其余不变，并注明含回收站等特殊空间物品（与卡片计数一致，避免用户对不上首页筛选件数——首页筛选是当前家庭+排除特殊空间口径，本就不同，属预期）。
3. 标签管理同理：`TagProvider` 需新增 ItemsApi 依赖（现只有 MetaApi，tag_provider.dart:10-15），加 `tagUsageCounts()` 一次 `list()` 后按逗号拆分精确计数（口径同 item_provider `_hasTag` L291-298 与服务端 delete_tag，复用勿子串）；tag_manager_page 卡片加计数、删除确认 affected（现 L255-260 当前家庭快照）改同源，失败降级同上。

验收：卡片计数与删除确认数字一致；回收站里有该分类物品时计数包含它、删除后其 category_id 被清（与服务端一致）；多家庭时计数为全库数（文案已注明）；断网进页面显示「— 件」不显示 0、不崩；改名后计数不丢（按 id）。
回退：恢复 bool 缓存一段即可，计数展示独立；provider 新方法保留无害。
粗略工时：0.5 天（分类+标签同批，含计数纯函数单测）。

---

## 6. 备份：危险区与状态前置（backup_transfer_page.dart 984 行 / backup_guide_page.dart 483 行）

### 现状
已落地：三区块划分（L33）、零家庭恢复入口（L66-67）、全量恢复独立危险分区+danger 确认（L88、246-256、841-843）、本机设置导出明文密钥警告已前置到生成文件之前（L337-348，v1.14.0 F3-B2.3）、指南四样必备（guide L91-92）。
缺口：① 页面顶部无「上次备份时间/状态」，用户不知道自己多久没备；② 本机设置恢复覆盖零确认（恢复设置按钮 L320-327 直接调 `_importSettings`）；③ 密钥警告只在导出流程弹窗里，区块本身无常驻提示。
【修订落实】`backup_reminder_service.dart` 记录的是**完整备份**导出时间：`markBackedUp()`（L55-64）仅在完整 JSON / 未超限 ZIP 导出成功后调用（backup_transfer_page.dart:675），CSV 与本机设置导出不计入；`lastBackupAt()`（L36-40）读 `backup_last_export_at`，`getIntervalDays()`（L17-20）默认 30、0=关闭提醒。状态卡文案必须写「上次完整备份」，勿泛化为「上次备份」。

### 改法
1. 顶部状态卡：进页读 `BackupReminderService().lastBackupAt()` 与 `getIntervalDays()`，显示「上次完整备份：N 天前 / 今天 / 从未完整备份」；超过提醒间隔（interval>0 且距今 ≥ interval 天）用 warning 字色（不做底）；无记录显示「暂无完整备份记录」，不编造。导出完整备份成功后（markBackedUp 调用处）刷新状态卡。CSV/设置导出不刷新此卡（口径一致）。
2. 本机设置恢复加确认：`_importSettings` 入口先 `showActionConfirmDialog(danger: true)`，文案明示将覆盖当前 AI 配置与本机设置、不可撤销；确认后走现有导入与 AI 内存态重载路径（勿绕过既有重载逻辑）。
3. 密钥警告常驻：本机设置区块副标题加一行「备份文件含明文密钥，仅分享给可信对象」，与 L337-348 导出弹窗警告并存（弹窗是最后防线，常驻行是事前知情）。
验收：从未完整备份显示暂无记录；只导出过 CSV/设置仍显示暂无完整备份记录；完整导出后状态卡变「今天」；恢复设置先弹确认、取消不覆盖；警告在点导出前可见。
回退：三处独立 revert。
粗略工时：0.5 天。

---

## 7. AI 设置：诊断入口前置（ai_settings_page.dart 882 行）

### 现状（【修订落实】含对原修订判断的修正）
原稿与点检修订都判断「无测试连接 / 无 models 拉取、需新写请求」，核对后**不成立**，两条路径都已有现成实现：
- 本机路径：`AiProviderProvider.fetchAvailableModels(providerId)`（ai_provider.dart:964-1001，GET `{apiBaseUrl}/models`，带 Authorization + customHeaders，超时 `aiProbeTimeout`=30s L14）与 `testConnection(providerId, modelId)`（L1004-1057，POST `{apiBaseUrl}{apiPath}`，max_tokens=5，返回 `(bool, String)`，异常转人话「连接失败：请检查网络与模型配置」）。入口在提供商详情页（ai_provider_detail_page.dart:97-190，选模型→测试→结果弹窗）；注意详情页 canTest 只看 `provider.apiKey.isNotEmpty`（L99），而 testConnection 用 `getEffectiveApiKey`（含内置 Key）——口径不一致，本节顺手对齐。
- 家庭路径：服务端 `POST /api/houses/{house_id}/ai-config/test`（server/app/routers/ai.py:357-412，仅屋主 403、body `{provider_id, model_id}`、返回 `{ok, message}`，Key 只在服务端、上游错误经 `_sanitize` 脱敏、SSRF 校验已内置），客户端入口在 FamilyAiCard（family_ai_card.dart:471-495，`_testing` 防连点、结果 toast）。ai_settings_page 本就内嵌 `FamilyAiCard`（L71），家庭测试在本页已可达。
- 真正缺口只剩：本机提供商**列表卡**（ai_settings_page `_buildProviderList` L300-407）无内联测试，必须点进详情页再选模型；测试结果不留行内（弹窗/toast 即逝）；上游原始错误 message 直达界面（testConnection 把 error.message 原样返回，虽不含 Key，但可能是英文技术串）。

### 改法（复用两路径，不新写 HTTP 层）
1. 本机列表卡加「测试」按钮 + 行内结果：状态存页面 State `Map<String, _DiagState>`（providerId → testing/ok/message，不持久化，避免过期状态误导）。测试模型取该 provider 第一个已启用模型（`aiProvider.getModelsForProvider(id).where((m) => m.isEnabled).firstOrNull`），无启用模型或无有效 Key 时按钮禁用并在结果行提示原因（「未配置 Key」/「无已启用模型，先到详情页添加」）。canTest 口径与 testConnection 对齐：用 `aiProvider.getEffectiveApiKey(provider).isNotEmpty`。
```dart
Future<void> _testLocalProvider(
    AiProviderProvider aiProvider, AiProvider provider) async {
  if (_diag[provider.id]?.testing ?? false) return; // 防连点
  final model = aiProvider.getModelsForProvider(provider.id)
      .where((m) => m.isEnabled).firstOrNull;
  if (model == null) { /* 结果行提示无已启用模型 */ return; }
  setState(() => _diag[provider.id] = const _DiagState.testing());
  final (ok, message) =
      await aiProvider.testConnection(provider.id, model.modelId);
  if (!mounted) return;
  setState(() => _diag[provider.id] = _DiagState.done(ok, message));
}
```
结果行文案：成功「连接正常 · {model.name}」；失败显示 testConnection 返回的人话/上游 message 并截断长度，原始错误不进日志新增输出（现有 debugPrint L1053 只打异常对象、不含 Key，保持；**禁止**把 apiKey/headers 写进任何日志或结果行）。不做「可用模型 N 个」展示——fetchAvailableModels 虽现成，但部分服务商 /models 不可用会把诊断做成假失败；要显示模型数另开一档「拉取模型列表」入口，不与连通性诊断混。
2. 家庭路径不新增入口：FamilyAiCard 已在本页，测试按钮与屋主限制保持现状；仅在家庭卡测试结果由 toast 改为行内结果（与本机一致、可回看），非屋主成员看到的是只读态、不显示测试按钮（服务端 403 是最后防线，UI 不给假入口）。文案注明家庭测试经服务端中转、消耗屋主额度极小（max_tokens=5）。
3. 详情页既有测试入口保留（可选模型），与列表内联测试共用 testConnection，不双写。

验收：错 Key 在列表卡点测试→行内显示失败原因；断网→「连接失败：请检查网络与模型配置」；正确配置→「连接正常 · 模型名」；连点不重复请求；无 Key/无启用模型按钮禁用且有原因；家庭卡屋主可测、成员无按钮；日志与界面均无 Key。
回退：删列表卡按钮与结果行、家庭卡结果改回 toast，零影响既有路径。
粗略工时：0.5~1 天（两路径均复用，主要是行内状态与文案；若按原稿新写 HTTP 层则翻倍且重复造轮子，不做）。

---

## 批次与总验收

顺序：2 服务端字段（先发版）→ 1 标签、3 断舍离、5 分类计数（互不依赖可同批）→ 4 搜索分组 → 6 备份、7 AI 诊断 → 2 客户端倒计时（等服务端字段上线后）。
粗略总工时：约 5~6.5 天（§1 0.5 + §2 1~1.5 + §3 0.5 + §4 1~1.5 + §5 0.5 + §6 0.5 + §7 0.5~1，含单测与 Golden 人工审 diff，不含真机验证与服务端发版等待）。
每批：`flutter analyze` 无新增告警；相关单测（新增 recycleRemainingLabel ceil 边界、deletedAt sentinel、searchHitOf 优先级、分类/标签计数、标签四态五组纯函数/守卫测）；Golden 受影响场景人工审 diff；真机过一遍各节验收行。
总回退：每节独立 revert，不跨节混提交。
