# 实施文档 11：新建页面与系统层

基线：v1.15.4+127，仓库 `skandy03/tidy` HEAD `e10c503`（2026-12-31 用 GitHub 只读工具核对，未 clone、未改仓库）。
覆盖：首次引导、权限被拒、离线队列、分享卡、临期日历、桌面小组件与通知样式、PDF 品牌化。
标注 **[产品决策]** 的需 Kun 先确认再开工；其余可直接按批次做。
标注 **[修订落实]** 的为 2026-12-31 文末点检修订已并入正文的定版口径，文末修订节已删除，不再单独对照。

依赖现状（pubspec 实测）：已有 share_plus ^13.3.1、permission_handler ^11.3.1、mobile_scanner ^7.1.0、image_picker ^1.1.2、printing ^5.14.0、pdf ^3.11.0、flutter_local_notifications ^17.2.0。无 connectivity_plus、无 home_widget、无 table_calendar、无 gal / image_gallery_saver——新增依赖须先过 Kun 的第三方评估规矩（读 README/源码、报安装清单、等同意）。

---

## 1. 首次引导（改造 NoHouseGuideView，不新建路由）

### 现状
`app/lib/widgets/no_house_guide_view.dart`（243 行，StatelessWidget）：零家庭时三入口，创建为主按钮、扫邀请码、输邀请码，home_tab 与 house_manager_page 两处引用。注释明确「空列表不自动建家」，此决策保留。加入入口有模块级 `TapThrottle _joinEntryThrottle`（无状态组件的防连点），创建入口无节流。
缺：罐体品牌标志（现 `Icons.home_outlined`）、创建后一键常用房间、连接服务器分流说明。

### 改法
1. 图标换现有 `BrandMotif(variant: BrandMotifVariant.jar, size: AppIconSize.display, color: cs.outline)`（widgets/brand_motif.dart 已有 `jar/jarCheck`，勿新建 jar_motif.dart；同目录 import `'brand_motif.dart'`）。
2. 顶部加一行服务器上下文（`Uri.tryParse(ApiClient.instance.baseUrl)?.host`，为空不显示），让用户知道家建在哪个服务器上；不新增加载。import `'../api/api_client.dart'`。
3. 创建家庭成功后接一键房间抽屉，预选客厅/厨房/卧室/卫生间/阳台 chip 多选，跳过则直接进首页。**[产品决策]** 预设房间清单与是否默认全选。

### [修订落实] houseId 取法、串行建房、去重
- `HouseProvider.createHouse(name)` 返回 `Future<void>`（house_provider.dart:396），内部 `_housesApi.create` 后 `_loadHouses()`，服务端自动生成特殊空间（pending/trash/recycle）。**不能假设创建返回值带 id**；也不能只取 `currentHouse?.id` 就完事——`_loadHouses` 在 currentHouse 为空时按 lastHouseId/isDefault/first 挑，存量 lastHouseId 指向旧家时会挑错。定版：创建前快照已有 house id 集合，创建后取差集为新家，差集为空再回退 `currentHouse?.id`，仍为空则放弃抽屉只提示已创建。
- 创建成功后父级（home_tab / house_manager_page）因 houses 非空立即重建、NoHouseGuideView 被移除，**它的 context 随即 unmounted**。定版：await 创建前先捕获 `Navigator.of(context, rootNavigator: true)` 与两个 Provider，抽屉用 `nav.context` 弹，SnackBar 用预捕获的 messenger；不要在创建后用原 context 弹抽屉。
- `SpaceProvider.addSpace`（space_provider.dart:136）每次按当时 `_spaces` 的同级 siblings 算 position（max+1），建完 `loadSpaces`（一次列表请求）+ `loadCurrentLevel`（本地过滤）。**必须串行 `await`，禁止 `Future.wait` 并行**——并行时各调用读同一份旧 siblings，position 会撞号。5 个房间 = 5 次 create + 5 次 list，抽屉确认后显示进度/禁用重复提交。
- 去重：新家的 `_spaces` 此时未必已加载，先 `await spaceProvider.loadSpaces(houseId)`，取顶层（parentId 为空、type 不在 pending/trash/recycle）已有空间名（trim 后）集合，预设清单先剔除重名再展示；全被剔除则不弹抽屉。用户在抽屉里自加同名也要在提交前再过滤一次。
- 部分失败不回滚：逐个建、首个失败即停（断网时避免每个都等 20 秒超时），已建的保留，提示「已建 X 个，Y 未建，可稍后在空间页补」；不做删除已建房间的补偿逻辑。
- 抽屉选中态放抽屉自己的 StatefulWidget，NoHouseGuideView 保持 Stateless，模块级节流器只管防连点、不承载选中态；创建入口顺带过同一节流器或加 in-flight 标志，防双击开两个命名弹窗。

### 代码骨架
```dart
// _createAndNotify 内，await 之前捕获（原 context 创建后会被父级重建移除）
final nav = Navigator.of(context, rootNavigator: true);
final houseProvider = context.read<HouseProvider>();
final spaceProvider = context.read<SpaceProvider>();
final beforeIds = houseProvider.houses.map((h) => h.id).toSet();
await houseProvider.createHouse(name); // Future<void>，无返回值
final created = houseProvider.houses.where((h) => !beforeIds.contains(h.id));
final houseId = created.isNotEmpty
    ? created.first.id
    : houseProvider.currentHouse?.id;
if (houseId == null || houseId.isEmpty) return; // 只报已创建，不弹抽屉
await _offerStarterRooms(nav.context, spaceProvider, houseId);

Future<void> _offerStarterRooms(
    BuildContext context, SpaceProvider sp, String houseId) async {
  await sp.loadSpaces(houseId); // 服务端已生成特殊空间，先拉齐再去重
  const special = {'pending', 'trash', 'recycle'};
  final existing = sp.spaces
      .where((s) => s.houseId == houseId && s.parentId == null &&
          !special.contains(s.type))
      .map((s) => s.name.trim()).toSet();
  const presets = ['客厅', '厨房', '卧室', '卫生间', '阳台'];
  final offered = presets.where((n) => !existing.contains(n)).toList();
  if (offered.isEmpty || !context.mounted) return;
  final selected = await showModalBottomSheet<Set<String>>(
    context: context, isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (_) => _StarterRoomsSheet(presets: offered), // Stateful 管选中态
  );
  if (selected == null || selected.isEmpty) return;
  final todo = selected.map((n) => n.trim())
      .where((n) => n.isNotEmpty && !existing.contains(n)).toList();
  var done = 0;
  for (final name in todo) {           // 串行写死，禁止 Future.wait
    try {
      await sp.addSpace(houseId: houseId, name: name);
      done++;
    } catch (_) { break; }            // 首个失败即停，已建不回滚
  }
  // done < todo.length 时提示已建/未建数（messenger 预捕获，见上）
}
```
验收：新账号注册→创建→选房间→首页空间齐且顺序与勾选一致；跳过不报错；已有同名空间不重复建；建到一半断网已建保留且有提示；被移出成员不自动建家行为不变。回退：整文件 revert。

---

## 2. 权限被拒（新建统一组件，替换散装）

### 现状
- 通知/精确闹钟：reminder_settings_page 实查系统权限（`Permission.notification.status` 等），已有去设置按钮与 lifecycle resumed 复查（L52-54）。
- 蓝牙打印：thermal_pairing_sheet 已有去设置按钮；两处 `openAppSettings` 均来自 `package:permission_handler/permission_handler.dart`（全仓仅此两处）。
- 相机：全仓 `errorBuilder` 搜索为 **0**，`MobileScanner` 恰三面且都无 errorBuilder，走插件默认错误面：
  - `pages/profile/invite_scanner_page.dart`（邀请扫码，手动输码入口在引导页，不在本页）
  - `pages/add/barcode_scanner_page.dart`（条码扫码，本页无手动回退；已有 lifecycle 观察者，但 `didChangeAppLifecycleState` 首行 `if (!_controller.value.hasCameraPermission) return;`——被拒后去设置开启再返回，resumed 不会重启相机，必须改）
  - `pages/inventory/inventory_check_page.dart` 的 `_CodeScannerPage`（盘点扫码，已有「手输编码」按钮与 `_manual()`）

### [修订落实] import 定版与 EmptyStateView 口径
原骨架缺 import 且大图标用 `cs.outline`，与 EmptyStateView 页面级口径（96dp `primaryContainer` 圆 + 64dp `onPrimaryContainer` 图标，compact 才 outline）不一致。定版：不另画一套，`PermissionDeniedView` 直接复用 EmptyStateView；但 EmptyStateView 只有一个 action（actionLabel/onAction），权限面需要「去设置 + 替代路径」两个动作，先给 EmptyStateView 加可选次动作（默认 null，现有调用与 Golden 不变），再薄封装：

```dart
// empty_state_view.dart 新增字段（默认 null，不影响现有空态）
final String? secondaryActionLabel;
final VoidCallback? onSecondaryAction;
// build 的 action 区下方追加：
// if (secondaryActionLabel != null && onSecondaryAction != null)
//   TextButton(onPressed: onSecondaryAction, child: Text(secondaryActionLabel!)),
```
```dart
// app/lib/widgets/permission_denied_view.dart
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart'; // openAppSettings

import 'empty_state_view.dart';

class PermissionDeniedView extends StatelessWidget {
  const PermissionDeniedView({super.key, required this.icon,
    required this.title, required this.reason,
    this.alternativeLabel, this.onAlternative, this.onResumed});
  final IconData icon; final String title; final String reason;
  final String? alternativeLabel; final VoidCallback? onAlternative;
  final VoidCallback? onResumed; // 从系统设置返回后由宿主重启相机/复查
  @override
  Widget build(BuildContext context) => EmptyStateView(
        icon: icon, title: title, message: reason,
        actionLabel: '去系统设置开启',
        onAction: () => openAppSettings(),
        secondaryActionLabel: alternativeLabel,
        onSecondaryAction: onAlternative,
      );
}
```
如需在组件内自绘（不走 EmptyStateView），import 必须齐：`material`、`permission_handler`、`../theme/app_spacing.dart`、`../theme/app_text.dart`、`../theme/app_icon_size.dart`，且页面级图标色用 onPrimaryContainer/primaryContainer 圆，不用 cs.outline 裸图标。`onResumed` 的落地：宿主 State 加 WidgetsBindingObserver，resumed 时调 `_controller.start()` 并复查权限（reminder_settings 已有同款模式）；barcode 页先去掉 hasCameraPermission 的早退或在 resumed 分支单独处理。

### [修订落实] errorBuilder 接入（三面先核后接，避免双面叠加）
三面现状均无 errorBuilder，不存在双面叠加，可直接各加一处。只对权限类错误显示权限面，其余错误（无相机、控制器异常）显示通用错误面+替代路径，不误报「去开权限」。签名以 mobile_scanner ^7.1.0 实际 API 为准对齐（errorBuilder 三参、错误码枚举名落地时核对）：
```dart
MobileScanner(
  controller: _controller,
  onDetect: _onDetect,
  errorBuilder: (context, error, child) {
    final denied = error.errorCode == MobileScannerErrorCode.permissionDenied;
    return PermissionDeniedView(
      icon: Icons.photo_camera_outlined,
      title: denied ? '相机权限未开启' : '相机暂时不可用',
      reason: denied ? '开启相机权限后即可扫码，也可以改用手动输入。'
                     : '相机启动失败，可以改用手动输入。',
      alternativeLabel: '手动输入',
      onAlternative: _manualFallback, // 见下表，各面不同
    );
  },
)
```
替代路径按面定版：邀请扫码 = `Navigator.pop(context)` 回引导页输邀请码；条码扫码 = pop 回录入表单手动填写；盘点扫码 = 现有 `_manual()`。接入顺序：扫码三面 → AI 识图（相机/相册，替代=手动填写）→ 提醒设置（通知，替代=仅应用内提醒，已有去设置按钮，只换面不换逻辑）。
验收：永久拒绝后三面都显示统一面且替代路径可达；去设置开启后返回自动恢复扫码（barcode 面重点验）；非权限错误不显示「去设置」误导文案。回退：删组件+还原调用点，EmptyStateView 次动作字段可留。

---

## 3. 离线队列 **[产品决策：先定范围，不得按旧骨架直接开工]**

### 现状
无离线队列、无 connectivity 依赖。api_client 主请求路径：超时经 `_guard` 转 `ApiException(0, '请求超时…')`，SocketException 不捕获直接向上抛，error_state_view 把异常翻译成人话。写操作离线即失败，无重试无暂存。存储侧已有 NamespacedPrefs 三作用域（device/account/house，account 键含服务器+账号哈希），LogoutCleanup 登出清 account+house 命名空间，切服务器走 `ServerSettingsProvider.switchTo` → `ApiClient.switchServer` + `reloadAllAfterServerSwitch` 清各 Provider 缓存。

### [修订落实] 风险定版（旧骨架作废部分）
- **禁止在 api_client 写请求层全局拦截入队并返回「已暂存」哨兵。** 全部调用方都假设成功返回是服务端真值：新建要拿 id、编辑带 CAS `expectedUpdatedAt`、数量增减写流水、乐观 UI 靠返回值对账。哨兵会让这些假设静默出错，比离线直接报错更糟。
- **超时 ≠ 未送达。** `ApiException(0)` 超时可能是服务端已处理、响应丢了；SocketException 也分连接前/发送后。无服务端幂等键时重放增减量、创建、删除类请求会重复执行。定版范围：只做**绝对值赋值类**可重放小写（如购物勾选的已勾/未勾、数量设为某值），在 Provider/服务层显式白名单入队；增减量、创建、删除要等服务端支持 clientMutationId 幂等键后再扩。冲突口径：服务端为准，队列条目遇 409/4xx 丢弃并汇总告知，不逐条让用户裁决。
- 入队触发只认明确的网络类失败（SocketException、超时 ApiException(0) 且非明文闸拦截），4xx/5xx 业务失败不入队。被动感知、零新依赖，不引入 connectivity_plus。
- **条目不存 token。** 条目绑定 `{serverUrl, accountKey, houseId, op, payload, createdAt}`，重放时用当前凭证，且仅当当前服务器+账号与条目一致、house 仍在当前家庭列表中才重放；不一致直接丢弃并告知，绝不串家/串服重放。
- **清队列时机写死三处**：①登出——队列键走 account 作用域（NamespacedPrefs 未知键默认 account，勿加进 deviceKeys），LogoutCleanup.clearAccount 本就会清，再把键名显式加进 `LogoutCleanup.keys` 并补单测防改作用域时漏清；②切服务器——在 `switchTo` 调 `_api.switchServer` **之前**按旧身份清队列（切换后 NamespacedPrefs 身份已变，旧队列会留在旧 account 前缀下，切回来又冒出来重放过期操作）；③家庭被删/被移出——flush 前校验 house 存在，不存在丢弃该家条目。401 强制登出走同一 LogoutCleanup 路径。
- **明文存储评估**：SharedPreferences 非加密，payload 只许白名单字段（id、勾选态、数量绝对值），禁止入队价格、备注、密码、AI Key 等敏感字段；若将来范围扩到含敏感字段，先做加密存储决策再扩。

### 骨架（白名单小写版）
```dart
// app/lib/services/outbox_service.dart
class OutboxEntry {
  const OutboxEntry({required this.id, required this.serverUrl,
    required this.accountKey, required this.houseId, required this.op,
    required this.payload, required this.createdAt});
  final String id, serverUrl, accountKey, houseId, op;
  final Map<String, dynamic> payload; // 仅白名单字段，绝对值语义
  final DateTime createdAt;
  Map<String, dynamic> toJson() => {/* ... */};
  factory OutboxEntry.fromJson(Map<String, dynamic> j) => /* ... */;
}

class OutboxService extends ChangeNotifier {
  static const String prefsKey = 'outbox_v1'; // account 作用域，勿进 deviceKeys
  static const Set<String> allowedOps = {'shopping_checked', 'quantity_set'};
  List<OutboxEntry> get pending => List.unmodifiable(_pending);
  final List<OutboxEntry> _pending = [];
  bool _flushing = false;

  Future<void> enqueue(OutboxEntry e) async {
    assert(allowedOps.contains(e.op)); // 非白名单/非绝对值操作不入队
    _pending.add(e);
    await _persist(); // NamespacedPrefs.setString(prefsKey, jsonEncode(...))
    notifyListeners();
  }

  /// 登出（LogoutCleanup）与切服务器（switchTo 换凭证前）调用。
  Future<void> clearAll() async {
    _pending.clear();
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.remove(prefsKey);
    notifyListeners();
  }

  Future<void> flush({required Future<void> Function(OutboxEntry) send,
      required bool Function(OutboxEntry) stillValid}) async {
    if (_flushing) return;
    _flushing = true;
    try {
      while (_pending.isNotEmpty) {
        final e = _pending.first; // 串行保序
        if (!stillValid(e)) { _pending.removeAt(0); continue; } // 串服/串家/家已删：丢弃
        try {
          await send(e);
          _pending.removeAt(0);
        } on ApiException catch (err) {
          if (err.statusCode >= 400 && err.statusCode < 500) {
            _pending.removeAt(0); // 4xx/409 服务端为准，丢弃并汇总告知
            continue;
          }
          break; // 5xx/网络：停本轮，保序待下轮
        } on SocketException { break; }
      }
      await _persist();
      notifyListeners();
    } finally { _flushing = false; }
  }
}
```
触发 flush：App resumed、任意请求成功后、用户点横幅「立即同步」。UI：首页顶部离线横幅（待同步 N 项，点击看队列页），队列页可单删/全清。
验收：飞行模式勾选购物项→横幅出现→恢复网络自动同步且服务端值正确；超时但服务端已处理时不重复增减（绝对值语义保证）；登出/切服务器后队列为空且不重放旧操作；冲突丢弃有告知。回退：关开关即停入队，已入队条目保留可手动清；删服务与横幅即完全回退。

---

## 4. 分享卡（新建，复用标签卡捕获管线）

### 现状
无分享卡。已有可复用件：qr_label_card.dart 母题角标、qr_label_page 的 `_renderPng` 捕获（已判空：`currentContext?.findRenderObject()` + `is! RenderRepaintBoundary` 返回 null）、thermal_printer_service 的 boundary 捕获（判空抛 StateError）、share_plus 已在依赖，物品模型有 `shortCode`（服务端 bind-code 管理、客户端只读）。
**[产品决策]** 卡面字段：照片+名称+位置+短码二维码（建议）；是否含价格/保质期（隐私，默认不含）。

### [修订落实] 判空、像素定版、相册能力
- 捕获照抄 qr_label_page 的判空口径，**禁止 `boundaryKey.currentContext!` 强解包**（预览未挂载/已切走时崩）；`toByteData` 结果判空；`ui.Image` 用完 dispose；分享中加 in-flight 标志防连点；捕获前 `await WidgetsBinding.instance.endOfFrame` 且照片已 precache/加载完成，否则截到占位或空白。
- **像素定版二选一已定**：卡面逻辑尺寸 360×450，`pixelRatio: 3`，输出恰 1080×1350。预览用 `FittedBox(fit: BoxFit.scaleDown)` 包 `SizedBox(width: 360, height: 450)` 缩放显示，RepaintBoundary 挂在 360×450 本体上；禁止卡面本身做 1080×1350 逻辑尺寸再叠 pixelRatio 3（实际 3240×4050，文件与内存都过大）。
- **保存到相册不是现成能力**：pubspec 无 gal / image_gallery_saver。首版只做系统分享面板（用户可在面板里存图）；要加「保存图片」按钮须先走新依赖评估（插件+相册权限+第 2 节被拒面），标 **[产品决策+新依赖]**，文档不再写「走相册权限」当现成。
- 无短码物品：不拿 UUID 深链降级冒充短码二维码（隐私与可读性都差），卡面隐藏二维码与短码行；是否引导先绑码再分享，**[产品决策]**。

### 代码骨架
```dart
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

Future<bool> shareItemCard(GlobalKey boundaryKey) async {
  await WidgetsBinding.instance.endOfFrame; // 等预览挂载与照片上帧
  final obj = boundaryKey.currentContext?.findRenderObject();
  if (obj is! RenderRepaintBoundary) return false; // 未挂载：不崩，报失败
  final image = await obj.toImage(pixelRatio: 3); // 360x450 -> 1080x1350
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) return false;
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/tidy-share-'
        '${DateTime.now().millisecondsSinceEpoch}.png');
    await file.writeAsBytes(data.buffer.asUint8List());
    await SharePlus.instance.share(ShareParams(
        files: [XFile(file.path)], text: '来自简物')); // 与 qr_label_page 同口径
    return true;
  } finally {
    image.dispose();
  }
}
```
卡面：暖米白底、照片 4:3、名称粗体（maxLines 2 截断）、位置灰字、右下短码+二维码（无短码隐藏）、左上罐体母题。预览页先看再分享。
验收：无图物品用占位不崩、长名称截断、输出图实测 1080×1350、分享到微信清晰、预览未挂载时点分享只提示不崩。回退：删入口与文件。

---

## 5. 临期日历（新建页，数据现成）

### 现状
无日历页。数据层现成：domain/expiry_filter.dart（`expiredItemsInScope`/`expiringItemsInScope`，统计口径排除 recycle/trash、含 pending、排除 warranty）、expiry_semantics.dart `ExpiryInfo.ofItem` 五级（本地日历日比较，threshold 必须由 `settingsProvider.expiringThresholdDays` 注入、禁止硬编码）。统计页已有过期子页可作跳转目标。
**[产品决策]** 入口放统计 segmented 新增「日历」，还是首页胶囊长按？建议统计内。

### [修订落实] shelfLife 口径定版
- 日历**只认 `expireDate`**，按本地日历日归组，与 ExpiryInfo.ofItem / expiry_filter 完全同口径——这样日历件数与过期子页、统计页对得上。归组前先过统计口径过滤（同家庭、排除 recycle/trash 空间、排除 warranty），阈值注入不硬编码，状态点颜色取 ExpiryInfo 的 level/colorToken，不自创判定。
- `productionDate + shelfLife` **不在读侧推导**。理由实测：写入侧已物化 expireDate——item_provider.addItem 无 expireDate 时按 `productionDate + shelfLife 天` 补、导入服务同理、restock 页按天/月(×30)/年(×365) 换算后写 expireDate；但存量 shelfLife 的单位不落库（restock 填「6 月」时 shelfLife 存 6、expireDate 存 +180 天），读侧按天推导会把 6 月算成 6 天。且 updateItem 不重算 expireDate，改生产日期/保质期后 expireDate 可能陈旧——这是写入侧的问题，不在日历页用推导掩盖。
- 无 expireDate 但有 productionDate/shelfLife 的物品不进日历格，页脚注明「N 件有生产日期/保质期但无到期日，未计入」并给列表入口引导补到期日。若 Kun 决定要推导口径，前置条件是先修写入侧（shelfLife 统一归一为天并回填存量 expireDate），然后 ExpiryInfo、expiry_filter、日历三处同批改，禁止只改日历一处造成件数对不上。

### 代码骨架
```dart
// pages/stats/expiry_calendar_page.dart（手写月历网格，不引入 table_calendar）
class ExpiryCalendarData {
  const ExpiryCalendarData(this.byDay, this.missingExpireDateCount);
  final Map<DateTime, List<Item>> byDay; // key 为本地日历日零点
  final int missingExpireDateCount;      // 有生产/保质信息但无到期日
}

ExpiryCalendarData groupByExpiryDay(
  List<Item> items, {
  required String houseId,
  required Set<String> excludedSpaceIds, // excludedStatsSpaceIds(spaces)
}) {
  final byDay = <DateTime, List<Item>>{};
  var missing = 0;
  for (final it in items) {
    if (it.houseId != houseId) continue;
    if (excludedSpaceIds.contains(it.spaceId)) continue;
    if (it.customAttributes == 'warranty') continue; // 与过期子页同口径
    final d = it.expireDate;
    if (d == null) {
      if (it.productionDate != null || it.shelfLife != null) missing++;
      continue;
    }
    final day = DateTime(d.year, d.month, d.day); // 本地日历日，不 toUtc
    (byDay[day] ??= []).add(it);
  }
  return ExpiryCalendarData(byDay, missing);
}
// 格内状态点：ExpiryInfo.ofItem(it, threshold: settings.expiringThresholdDays)
// 取 level，expired/today/soon 上色，later 不标；每格最多 3 点。
```
月历格：日期数字+最多 3 个状态点，选中日下方列表复用现有物品行组件，点击进详情；月份左右滑切换，年份跨界处理；页脚显示 missingExpireDateCount 提示（为 0 不显示）。
验收：与过期子页同口径对照件数一致、跨月滑动、深色点色可辨、无到期日件数提示正确。回退：删页与入口。

---

## 6. 桌面小组件与通知样式

### 通知现状
notification_service.dart 约 1196 行，四处 const AndroidNotificationDetails：过期排程、即时通知、借出排程三处共用渠道 `expire_reminder_channel`（借出误用过期渠道），每日汇总一处 `daily_summary_channel`（defaultImportance，其余 high）。单色图标 ic_stat_tidy 已落地，visibility private（锁屏只显通用提示，此决策保留）。无 BigText、无 groupKey、无 InboxStyle。过期排程是批量对账式（checkAndScheduleExpireReminders 全量计划 + scheduled id 集合对账取消旧的），借出是按单重排/列表批量刷新，每日汇总是 matchDateTimeComponents 每日重复、文案为调度时刻快照。

### [修订落实] 工厂与 summary 定版
- 四处 details 抽公共工厂，但工厂必须带 body 参数（BigTextStyleInformation(body) 使其不再是 const），并保留各类型差异：渠道、importance（过期/借出 high、每日汇总 default）、visibility private、icon/largeIcon、category。不要把四处压成同一份 const。
- 渠道拆分只拆借出：新增 `loan_reminder_channel`「借出提醒」，过期渠道 id 不变、每日汇总不变；待购目前无通知，不预建空渠道。注意 Android 渠道一经创建 importance 等属性被系统锁定、旧渠道在系统设置里残留不自动消失——借出改渠道后，用户此前在「过期提醒」渠道上做的关闭设置不再管借出，需在提醒设置页加一行迁移说明。**[产品决策]** 是否接受这次渠道迁移。
- Group summary 分通路做，不能一刀切：
  - **过期排程（批量对账）**：计划齐全时按通知日分组，groupKey `tidy_expire_yyyyMMdd`，每组另排一条 summary（独立 id 用现有 `notificationIdFor('expire-summary:$day', 0)` 派生、InboxStyle 列明细、`setAsGroupSummary: true`），summary id 必须加入对账的 scheduled 集合，否则改期/删物品后旧 summary 不会被取消。summary 文案是调度时刻快照，App 未打开期间物品变更不会更新——与现有排程同一局限，文案注明以 App 内为准。
  - **即时通知**：同日多件在发送时已知的，发送后补发/更新同 groupKey 的 summary（InboxStyle 累积当日明细）；明细累积状态要落 prefs 并按日清，登出随 LogoutCleanup 清。
  - **借出**：在 refreshLoanReminders 批量刷新时按到期日分组出 summary，单单重排（rescheduleLoanReminder）只更新子通知不单独发 summary，避免一笔借出也响汇总。
  - **每日汇总本身就是汇总**，只加 BigText 展开，不再套 group。
- 「同日多件只响一次」靠分组本身不保证：子通知与 summary 同刻触发时各 OEM 响铃行为不一。定版子通知 `onlyAlertOnce: true` 且关声音/震动、只让 summary 响，真机（至少一台国产 ROM）验证后再宣称只响一次；锁屏文案维持 private 通用提示，汇总条数只在解锁后可见。**[产品决策]** 分组后锁屏文案与汇总条数口径。

### 代码骨架
```dart
enum ReminderKind { expire, loan, dailySummary }

NotificationDetails reminderDetails(ReminderKind kind, String body,
    {String? groupKey, bool isSummary = false, List<String>? lines}) {
  final (channelId, channelName, importance) = switch (kind) {
    ReminderKind.expire => ('expire_reminder_channel', '过期提醒', Importance.high),
    ReminderKind.loan => ('loan_reminder_channel', '借出提醒', Importance.high),
    ReminderKind.dailySummary =>
      ('daily_summary_channel', '每日巡检汇总', Importance.defaultImportance),
  };
  return NotificationDetails(android: AndroidNotificationDetails(
    channelId, channelName,
    importance: importance,
    priority: importance == Importance.high
        ? Priority.high : Priority.defaultPriority,
    visibility: NotificationVisibility.private, // 锁屏口径不变
    icon: 'ic_stat_tidy',
    largeIcon: const DrawableResourceAndroidBitmap('@mipmap/launcher_icon'),
    category: AndroidNotificationCategory.reminder,
    groupKey: groupKey,
    setAsGroupSummary: isSummary,
    onlyAlertOnce: groupKey != null && !isSummary, // 子通知不响，summary 响
    playSound: isSummary || groupKey == null,
    enableVibration: isSummary || groupKey == null,
    styleInformation: isSummary && lines != null
        ? InboxStyleInformation(lines, summaryText: body)
        : BigTextStyleInformation(body),
  ));
}
// 过期批量排程：按日分组后，子通知与 summary 同刻 zonedSchedule，
// summary id = notificationIdFor('expire-summary:$dayKey', 0)，
// 并加入对账 scheduled 集合；单件组（组内只有 1 条）不发 summary。
```
验收：同日 3 件临期只响一次汇总（真机）、展开可见明细、借出渠道可在系统设置单独关、改期后旧 summary 被对账取消、锁屏仍只显通用提示。回退：工厂一处还原旧 details（借出渠道迁移不可逆，旧渠道残留属系统行为，说明文案保留）。

### 小组件 **[产品决策+新依赖]**
AndroidManifest 无 appwidget 声明，无 home_widget 依赖。做则：引入 home_widget（先评估）、Kotlin AppWidgetProvider+布局 XML、数据由 App 写 SharedPreferences（临期数/待购数/最近物品；注意走 NamespacedPrefs 作用域，登出/切服后小组件数据要清或标过期，避免桌面残留旧家数据）、点击深链进对应筛选。iOS WidgetKit 另算工时。建议 Android 先行、只做临期计数一格。
验收：桌面添加、数据随 App 打开刷新、点击直达、登出后不残留旧数据。回退：移除声明与依赖，老版本不受影响。

---

## 7. PDF 品牌化（改两个 service）

### 现状
asset_report_service.dart（252 行）：封面已有 24pt logo 页眉（`assets/logo_brand.png`，资源缺失降级不画），封面/分类/明细/空态四类 pw.Page，明细横向（landscape）每页固定 18 行手写分页。snapshot_report_service.dart 同构：首面已有 logo+「简物 Tidy」页眉，续页只有「只读快照（续…）」标题，横向 18 行/页。两处字体都只有 `assets/fonts/NotoSansSC-Regular.ttf` 一个资产，theme 处 `pw.ThemeData.withFont(base: baseFont, bold: baseFont)`，`_cell(bold: true)` 是假粗体。无内页页眉、无页码。

### [修订落实] 封面勿重做，只补内页
1. **封面/首面不动**：资产报告封面 logo 与快照首面 logo+标题已落地（v1.15.3 B2），品牌化只补：资产报告分类页与明细页、快照续页的内页页眉（小 logo 或「简物 Tidy」+ 报告名 + 生成日期）和全部页页脚（页码 N/M + 家庭名/范围）。抽 `services/pdf_brand.dart` 共用页眉页脚与 logo/字体加载，消除两 service 各一份 `_loadHeaderLogo/_loadFont`。
2. 分页二选一，定版先低风险：保留手写 18 行分页、页眉页脚直接拼进每页 build，页码由页序与总页数（封面+分类+ceil(明细/18)，空态单独算）预先算好——零布局风险。若改 pw.MultiPage 自动断表：明细表是横向页、封面/分类是纵向，混排时 header/footer 的可用宽度随方向变，必须单独验横向页眉页脚不溢出；表头重复靠 TableRow 的 repeat（pdf ^3.11.0 落地时核对 API）或 TableHelper.fromTextArray，二者选一并真机/真文件验。MultiPage 化单独一批，不与页眉页脚同批。
3. 字体：补 `NotoSansSC-Bold.ttf` 子集资产（与 Regular 同字符集子集流程），pubspec assets 注册，theme 改 `bold: boldFont ?? baseFont`（资产缺失仍降级假粗体不崩）；评估资产体积增量，OFL 声明同步进 THIRD_PARTY_NOTICES.md（已有 Noto Sans SC 条目，补 Bold 说明，并过 license_notice_test）。在 Bold 资产落地前，文档与验收不得宣称「中文真粗体」。

### 代码骨架
```dart
// services/pdf_brand.dart
pw.Widget pdfInnerHeader(pw.Font font, pw.ImageProvider? logo,
    {required String title, required String dateStr}) =>
  pw.Row(children: [
    if (logo != null) ...[pw.Image(logo, width: 16, height: 16),
      pw.SizedBox(width: 6)],
    pw.Text('简物 Tidy · $title',
        style: pw.TextStyle(fontSize: 10, font: font)),
    pw.Spacer(),
    pw.Text(dateStr, style: pw.TextStyle(fontSize: 10, font: font)),
  ]);

pw.Widget pdfFooter(pw.Font font,
    {required String scopeLabel, required int page, required int pages}) =>
  pw.Row(children: [
    pw.Text(scopeLabel, style: pw.TextStyle(fontSize: 9, font: font)),
    pw.Spacer(),
    pw.Text('$page / $pages', style: pw.TextStyle(fontSize: 9, font: font)),
  ]);
// 手写分页版：每页 Column[header, SizedBox, 内容, Spacer, footer]，
// 横向明细页同理（宽度随 landscape 页，页眉页脚 Row 自适应）。
// MultiPage 版（单独一批）：
// pw.MultiPage(pageFormat: PdfPageFormat.a4,
//   orientation: pw.PageOrientation.landscape,
//   header: (ctx) => pdfInnerHeader(...),
//   footer: (ctx) => pdfFooter(..., page: ctx.pageNumber, pages: ctx.pagesCount),
//   build: (ctx) => [pw.Table(children: [
//     pw.TableRow(repeat: true, children: [/* 表头 */]), /* 数据行 */])])
```
验收：500 件物品报告分页不错位、封面与改前一致（不重做）、内页页眉页脚齐、页码 N/M 正确、横向页页眉页脚不溢出、Bold 资产落地后中文表头真粗且缺资产时降级不崩。回退：两 service 分别 revert，pdf_brand.dart 可留。

---

## 批次与顺序
1. 权限被拒统一面（含 EmptyStateView 次动作、barcode resumed 修复）+ PDF 内页页眉页脚（无决策依赖，先做；PDF MultiPage 化与 Bold 字体各自单独一批）
2. 首次引导改造 + 临期日历（小决策：房间清单、日历入口；日历 shelfLife 口径已定版只认 expireDate）
3. 分享卡（字段决策；保存相册如要做先过新依赖评估）+ 通知工厂/BigText（渠道拆借出需迁移决策确认）→ 通知分组 summary（真机验响铃）
4. 离线队列（范围已收窄为绝对值白名单小写，仍需 Kun 确认范围后单独版本；清队列三处时机为硬验收）
5. 小组件（新依赖评估后，Android 先行）

每批：flutter analyze 零新增、相关单测、Golden 审 diff、真机一遍（权限/通知/分享必须真机）。文档代码段为骨架，签名以现有代码为准对齐后落地。
