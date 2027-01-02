# 页面实施 · 设置 / 登录连接 / 家庭动态 / 提醒

> 基线：HEAD `e10c503`，v1.15.4+127（2026-12-31 只读核对）。行号以此基线为准；开工前 `git log -1 --oneline` 确认未漂移，漂移则按函数名定位。
> 概念图对应：`images/pages/settings.webp`、`login.webp`、`family.webp`、`reminders.webp`。
> 范围冻结：四块分四批独立提交、独立回退，不混批。不动服务端 API、不动五 Tab、不引入 success 绿、不改通知/动态数据口径。
>
> **本轮修订（2026-12-31 第二轮点检）**：文末点检修订的问题已逐条落实进正文代码，不再留「示意/核对若…/二选一」：①`house` 变量在 `_settingsEntries` 内显式 watch 并处理 null，搜索条目全量 16 条逐条给代码（§1.2）；②简洁开关独立于 entries 渲染、永不裁剪，删「更多设置」行，`simple_mode` 登记 deviceKeys（§1.3）；③`switchTo`/login/register/join/logout/refreshFromClient 全部清零验证态，provider 级 in-flight + 代际守卫，失败态同样过期（§2.2）；④提醒禁用态弃 Opacity，且阈值卡**不**禁用（§4.2）；⑤`_groupHeader` 完整代码 + 扁平 rows 保持 `ListView.builder` 懒加载，markAll 本地更新保滚动（§4.1）；⑥取名抽纯函数 `resolveActorName` 并给测试用例，删名字前缀/「我」方案（§3.2）。另修正三处原稿错误：阈值卡禁用会误伤列表档位、选择模式取名同链未覆盖、`memberDisplayName` 空串不回落。

## 0. 现状总判（先说清哪些已经做了）

核对结论与早期报告有出入，以下三件**已落地，不要重做**：

1. **设置搜索已存在**（v1.15.0 V6）：`profile_tab.dart` L62-65 状态、L778-817 搜索栏、L661-776 条目表、L819-866 过滤与空结果，纯函数 `utils/settings_search.dart` 全文 12 行。缺口是**只覆盖「通用设置」6 项**（系统/AI/商品扫码/图书扫码/提醒/备份），家庭管理、家庭协作、物品管理、关于四张卡不在搜索范围，搜「成员」「分类」「版本」无结果且其余卡照常显示，搜索语义不完整。
2. **登录品牌已回位**（v1.15.3 F1）：`server_settings_page.dart` L381-401 罐体图 108dp 深浅双版 +「简物 Tidy」+ 副标题；`main.dart` L836-876 加载页同源。残留：`profile_tab.dart` L667/673 系统设置入口仍 `Icons.dns_outlined`，`server_connection_page.dart` L160 已保存地址列表 leading 仍 dns（注释自承「档案列表 leading 不动」）。
3. **连接状态已是真实三态**（v1.14.0 F2-V1）：`server_settings_provider.dart` L327-356 `lastVerifiedAt/lastVerifyFailed` 仅内存态，`testConnection()` 实打 `GET /api/auth/me`；`server_connection_page.dart` L785-838 徽章四态（未连接/验证失败/未验证/已验证·HH:mm）。「地址+token 非空即已连接」的假徽章已不存在。缺口是**进页不自动复检、验证结果无过期降级、切档案不清零**：验证成功后服务器关机或切到另一台档案，徽章仍显示旧「已验证」。
4. **家庭动态操作者名已显示**（v1.14.0 F5）：`family_activity_page.dart` L585-598「操作者：$name」副行。缺口是兜底与颜色：取名链 L537-551 最后落到 `target_name`（那是物品名，会把物品名当人名显示），且副行/时间/选择模式副行/概览副行四处用 `scheme.outline` 作正文（L596/621/722/959，outline 是描边色、不可作正文，连接页 L767-768 注释已立此约）。
5. **简洁模式不存在**：全库无 simpleMode。需新建，见 §1.3。
6. **提醒中心无分组**：`notification_page.dart` 全文 337 行平铺 `ListView.builder` L61-67，AppBar 只有「全部清除」L28-43，无「全部已读」、无按类型分组；未读靠底色+粗体+圆点+语义标签（L97-102/174-222，已达标，保留）。`markAllAsRead` provider L39-42 已实现但 UI 无入口，且实现是「调 API 后全量重载」，会丢滚动位置（§4.1 一并修）。
7. **提醒设置层级倒置仍在**：`reminder_settings_page.dart` 顺序为阈值卡（L220）→ 提前提醒卡（L271）→ 总开关+权限卡（L337，第三张）→ 每日巡检卡（L379）→ 备份提醒（L530）。总开关和权限在第三张，用户先看到参数后看到开关。注意阈值卡副标题自承「仅影响列表档位与文案，不改变提醒时间」（L227-230），且 `expiringThresholdDays` 被 item_card/stats/home 等多处消费——**总开关关时阈值卡必须保持可编辑**，只有提前提醒卡（偏移+时间）随总开关禁用。原稿「两卡一起禁用」是错的，本轮已改。

## 1. 设置：搜索全覆盖 + 简洁模式

文件：`app/lib/pages/profile/profile_tab.dart`（1132 行）、`app/lib/providers/settings_provider.dart`（507 行）、`app/lib/utils/prefs_namespace.dart`（310 行，只加一个 deviceKey）、`app/lib/utils/settings_search.dart`（12 行，不改）。

### 1.1 现状证据

- `build` L188-215：用户卡 → 搜索栏 → 家庭管理 → 家庭协作 → 物品管理 → 通用设置（`_buildDataManagementSection`，唯一消费 `_settingsQuery`）→ 关于。
- `_settingsEntries` L663-776：6 条 `_SettingsEntry{icon,title,subtitle,keywords,builder}`（类定义 L1114-1132），函数内只 `context.watch<HouseProvider>().isOwner`（L664），**没有 `house` 变量**——扩表时必须先显式 watch 出 `currentHouse/canEdit` 与 `SettingsProvider.enableLoans/enableInventory`。
- 其余卡条目是硬编码 ListTile，含动态副标题与门控，扩表时逐项对齐：
  - 家庭管理 L482-540：当前家庭（恒显，副标题 `house?.name ?? '未选择'`）/ 成员管理 / 家庭动态（后两条 `house != null` 才显；成员副标题 `${house.memberCount} 位成员 · ${house.roleLabel}`，动态 trailing 有未读红点 `_houseActivityUnread`）。
  - 家庭协作 L554-605：借出归还（`enableLoans`，副标题 Consumer<LoanProvider>「进行中 N 笔」）/ 分工盘点（`enableInventory`，副标题 Consumer<InventoryProvider>「N 项待办」）；viewer 可见；两开关都关整卡 `SizedBox.shrink`。
  - 物品管理 L607-659：分类（副标题 Consumer<CategoryProvider>「N 个分类」）/ 属性 / 标签；`!canEdit`（viewer 或无家庭，`HouseProvider.canEdit` L37 为 `_currentHouse?.canEdit ?? false`）时卡体 shrink、只剩卡头（现状如此，本批不顺手改卡头）。
  - 关于 L976-995：关于应用（副标题 `版本 ${AppInfo.version}`，恒显）。

### 1.2 改法：条目表扩为全量，搜索态平铺、常规态分组

原则：不重写各卡 builder，只给每个入口补一条 `_SettingsEntry` 元数据。搜索非空时：隐藏用户卡外全部卡，改为一张「搜索结果」卡平铺命中条目；无命中显示空态+清除。常规态完全不变（通用设置卡改为按 `section` 过滤同一张表渲染，条目顺序与现状一致）。
可见性口径冻结：**条目生成条件与常规态逐项一致**——无家庭不生成成员/动态，viewer 不生成分类/属性/标签，模块开关关不生成借出/盘点；搜索不放大权限、不暴露常规态看不到的入口。

代码段 A：`_SettingsEntry` 加 `section/inSimpleMode/searchOnly` 三字段（L1114-1132 整段替换）：

```dart
class _SettingsEntry {
  const _SettingsEntry({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.keywords,
    required this.section,
    required this.builder,
    this.inSimpleMode = false,
    this.searchOnly = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String keywords;

  /// 所属分组名：常规态按此过滤渲染，搜索态参与匹配（如搜「家庭」）。
  final String section;

  /// 简洁模式常规态是否保留（仅提醒设置/备份与恢复为 true）。
  final bool inSimpleMode;

  /// 只进搜索结果、不进常规卡（简洁模式开关行在卡内独立渲染，见 §1.3）。
  final bool searchOnly;
  final Widget Function(BuildContext) builder;

  bool matches(String query) =>
      settingsEntryMatches(query, <String>[title, subtitle, keywords, section]);
}
```

代码段 B：`_settingsEntries`（L663-776 整段替换）全量 16 条逐条如下。现有 6 条 builder 原样保留、只补 `section`（系统设置图标顺带按 §2.1 换 `storage_outlined`，L667/673 两处）；新增 10 条 builder 与对应卡内 ListTile 同构（含动态副标题 Consumer 与红点）。`house!` 的非空由生成条件保证，条目表每次 build 重建、家庭切换后旧条目即失效：

```dart
List<_SettingsEntry> _settingsEntries(BuildContext context) {
  final houseProvider = context.watch<HouseProvider>();
  final settings = context.watch<SettingsProvider>();
  final house = houseProvider.currentHouse;
  final isOwner = houseProvider.isOwner;
  final canEdit = houseProvider.canEdit;
  return <_SettingsEntry>[
    // ---- 家庭管理（与 _buildHouseManagement L482-540 对齐）----
    _SettingsEntry(
      icon: Icons.home_outlined,
      title: '当前家庭',
      subtitle: house?.name ?? '未选择',
      keywords: '家庭 当前 切换 房屋',
      section: '家庭管理',
      builder: (ctx) => ListTile(
        leading: _tintedIcon(
            Icons.home_outlined, Theme.of(ctx).colorScheme.primary),
        title: const Text('当前家庭'),
        subtitle: Text(house?.name ?? '未选择'),
        trailing: const Icon(Icons.chevron_right_outlined),
        onTap: () => _showHouseManager(ctx),
      ),
    ),
    if (house != null) ...[
      _SettingsEntry(
        icon: Icons.group_outlined,
        title: '成员管理',
        subtitle: house.memberCount > 0
            ? '${house.memberCount} 位成员 · ${house.roleLabel}'
            : '成员与角色',
        keywords: '成员 角色 邀请 家庭 权限',
        section: '家庭管理',
        builder: (ctx) => ListTile(
          leading: _tintedIcon(
              Icons.group_outlined, Theme.of(ctx).colorScheme.primary),
          title: const Text('成员管理'),
          subtitle: Text(
            house!.memberCount > 0
                ? '${house!.memberCount} 位成员 · ${house!.roleLabel}'
                : '成员与角色',
          ),
          trailing: const Icon(Icons.chevron_right_outlined),
          onTap: () => _showHouseMembers(ctx, house!, 0),
        ),
      ),
      _SettingsEntry(
        icon: Icons.history_outlined,
        title: '家庭动态',
        subtitle: '谁动了什么 · 支持一键撤销',
        keywords: '动态 历史 记录 撤销 家庭',
        section: '家庭管理',
        builder: (ctx) => ListTile(
          leading: _tintedIcon(
              Icons.history_outlined, Theme.of(ctx).colorScheme.primary),
          title: const Text('家庭动态'),
          subtitle: const Text('谁动了什么 · 支持一键撤销'),
          trailing: _houseActivityUnread
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: Theme.of(ctx).colorScheme.error,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Icon(Icons.chevron_right_outlined),
                  ],
                )
              : const Icon(Icons.chevron_right_outlined),
          onTap: () => Navigator.push(
            ctx,
            MaterialPageRoute(
              builder: (_) => FamilyActivityPage(
                houseId: house!.id,
                houseName: house!.name,
              ),
            ),
          ).then((_) => _checkActivityUnread(house!.id)),
        ),
      ),
    ],
    // ---- 家庭协作（与 _buildFamilyCollaboration L571-599 对齐，viewer 可见）----
    if (settings.enableLoans)
      _SettingsEntry(
        icon: Icons.swap_horiz_outlined,
        title: '借出归还',
        subtitle: '借出记录与归还',
        keywords: '借出 归还 借用 逾期 协作',
        section: '家庭协作',
        builder: (ctx) => Consumer<LoanProvider>(
          builder: (ctx, loanProvider, _) => ListTile(
            leading: _tintedIcon(Icons.swap_horiz_outlined,
                AppDataPalette.sectionIconGreen),
            title: const Text('借出归还'),
            subtitle: Text('进行中 ${loanProvider.activeCount} 笔'),
            trailing: const Icon(Icons.chevron_right_outlined),
            onTap: () => Navigator.of(ctx).pushNamed('/loans'),
          ),
        ),
      ),
    if (settings.enableInventory)
      _SettingsEntry(
        icon: Icons.fact_check_outlined,
        title: '分工盘点',
        subtitle: '盘点任务与分工',
        keywords: '盘点 分工 任务 清点 协作',
        section: '家庭协作',
        builder: (ctx) => Consumer<InventoryProvider>(
          builder: (ctx, invProvider, _) {
            final todo =
                invProvider.myAssignments.where((a) => a.status != 'done').length;
            return ListTile(
              leading: _tintedIcon(Icons.fact_check_outlined,
                  AppDataPalette.sectionIconGreen),
              title: const Text('分工盘点'),
              subtitle: Text('$todo 项待办'),
              trailing: const Icon(Icons.chevron_right_outlined),
              onTap: () => Navigator.of(ctx).pushNamed('/inventory'),
            );
          },
        ),
      ),
    // ---- 物品管理（与 _buildItemManagement L628-651 对齐，canEdit 才生成）----
    if (canEdit) ...[
      _SettingsEntry(
        icon: Icons.category_outlined,
        title: '分类管理',
        subtitle: '物品分类',
        keywords: '分类 类别 物品',
        section: '物品管理',
        builder: (ctx) => Consumer<CategoryProvider>(
          builder: (ctx, categoryProvider, _) => ListTile(
            leading: _tintedIcon(
                Icons.category_outlined, AppDataPalette.sectionIconGreen),
            title: const Text('分类管理'),
            subtitle: Text('${categoryProvider.categories.length} 个分类'),
            trailing: const Icon(Icons.chevron_right_outlined),
            onTap: () => _showCategoryManager(ctx),
          ),
        ),
      ),
      _SettingsEntry(
        icon: Icons.tune_outlined,
        title: '属性管理',
        subtitle: '管理动态扩展属性',
        keywords: '属性 字段 扩展 物品',
        section: '物品管理',
        builder: (ctx) => ListTile(
          leading: _tintedIcon(
              Icons.tune_outlined, AppDataPalette.sectionIconGreen),
          title: const Text('属性管理'),
          subtitle: const Text('管理动态扩展属性'),
          trailing: const Icon(Icons.chevron_right_outlined),
          onTap: () => _showAttributeManager(ctx),
        ),
      ),
      _SettingsEntry(
        icon: Icons.label_outlined,
        title: '标签管理',
        subtitle: '管理物品标签',
        keywords: '标签 tag 物品',
        section: '物品管理',
        builder: (ctx) => ListTile(
          leading: _tintedIcon(
              Icons.label_outlined, AppDataPalette.sectionIconGreen),
          title: const Text('标签管理'),
          subtitle: const Text('管理物品标签'),
          trailing: const Icon(Icons.chevron_right_outlined),
          onTap: () => _showTagManager(ctx),
        ),
      ),
    ],
    // ---- 通用设置（现有 6 条逐条如下，builder 与 L666-774 原样，仅补 section；
    //      系统设置图标按 §2.1 由 dns 换 storage）----
    _SettingsEntry(
      icon: Icons.storage_outlined,
      title: '系统设置',
      subtitle: isOwner ? '服务器连接 · 省流量 · 图片清理' : '服务器连接 · 省流量',
      keywords: '服务器 连接 省流量 图片清理 存储 网络',
      section: '通用设置',
      builder: (ctx) => ListTile(
        leading: _tintedIcon(Icons.storage_outlined,
            Theme.of(ctx).colorScheme.onSurfaceVariant),
        title: const Text('系统设置'),
        subtitle: Text(isOwner ? '服务器连接 · 省流量 · 图片清理' : '服务器连接 · 省流量'),
        trailing: const Icon(Icons.chevron_right_outlined),
        onTap: () => _showServerConnection(ctx),
      ),
    ),
    _SettingsEntry(
      icon: Icons.smart_toy_outlined,
      title: 'AI 设置',
      subtitle: '大模型 API 配置',
      keywords: 'AI 大模型 API 视觉 聊天 配置',
      section: '通用设置',
      builder: (ctx) => Consumer2<SettingsProvider, AiProviderProvider>(
        builder: (ctx, settingsProvider, aiProvider, _) {
          return _buildSettingTile(
            ctx,
            icon: Icons.smart_toy_outlined,
            title: 'AI 设置',
            subtitle: '大模型 API 配置',
            configured: aiProvider.effectiveChatConfigured ||
                aiProvider.effectiveVisionConfigured ||
                aiProvider.chatCandidates.isNotEmpty ||
                aiProvider.visionCandidates.isNotEmpty,
            statusText: aiProvider.effectiveChatConfigured
                ? aiProvider.chatSourceBadge
                : aiProvider.visionSourceBadge,
            onTap: () => _showAiSettings(ctx),
          );
        },
      ),
    ),
    _SettingsEntry(
      icon: Icons.qr_code_outlined,
      title: '商品扫码设置',
      subtitle: '主源 · 备源 · 国际源',
      keywords: '扫码 条码 商品 主源 备源 国际源',
      section: '通用设置',
      builder: (ctx) => Consumer<SettingsProvider>(
        builder: (ctx, settingsProvider, _) {
          return _buildSettingTile(
            ctx,
            icon: Icons.qr_code_outlined,
            title: '商品扫码设置',
            subtitle: '主源 · 备源 · 国际源',
            configured: settingsProvider.isBarcodeConfigured,
            statusText: settingsProvider.isBarcodeConfigured
                ? settingsProvider.barcodeApiProvider
                : null,
            onTap: () => _showBarcodeSettings(ctx),
          );
        },
      ),
    ),
    _SettingsEntry(
      icon: Icons.menu_book_outlined,
      title: '图书扫码设置',
      subtitle: 'ISBN 查书数据源',
      keywords: '图书 扫码 ISBN 查书 数据源',
      section: '通用设置',
      builder: (ctx) => ListTile(
        leading: _tintedIcon(Icons.menu_book_outlined,
            Theme.of(ctx).colorScheme.onSurfaceVariant),
        title: const Text('图书扫码设置'),
        subtitle: const Text('ISBN 查书数据源'),
        trailing: const Icon(Icons.chevron_right_outlined),
        onTap: () => _showBookBarcodeSettings(ctx),
      ),
    ),
    _SettingsEntry(
      icon: Icons.notifications_outlined,
      title: '提醒设置',
      subtitle: '过期提醒 · 巡检汇总 · 备份提醒',
      keywords: '提醒 过期 巡检 汇总 备份 通知',
      section: '通用设置',
      inSimpleMode: true,
      builder: (ctx) => ListTile(
        leading: _tintedIcon(Icons.notifications_outlined,
            Theme.of(ctx).colorScheme.onSurfaceVariant),
        title: const Text('提醒设置'),
        subtitle: const Text('过期提醒 · 巡检汇总 · 备份提醒'),
        trailing: const Icon(Icons.chevron_right_outlined),
        onTap: () => _showSettingsManager(ctx),
      ),
    ),
    _SettingsEntry(
      icon: Icons.import_export_outlined,
      title: '备份与恢复',
      subtitle: '数据备份 · AI 与扫码配置备份',
      keywords: '备份 恢复 导出 导入 迁移 配置',
      section: '通用设置',
      inSimpleMode: true,
      builder: (ctx) => ListTile(
        leading: _tintedIcon(Icons.import_export_outlined,
            Theme.of(ctx).colorScheme.onSurfaceVariant),
        title: const Text('备份与恢复'),
        subtitle: const Text('数据备份 · AI 与扫码配置备份'),
        trailing: const Icon(Icons.chevron_right_outlined),
        onTap: () => _showBackupTransfer(ctx),
      ),
    ),
    // 简洁模式开关：常规态在通用设置卡内独立渲染（§1.3），此处只供搜索命中。
    _SettingsEntry(
      icon: Icons.view_agenda_outlined,
      title: '简洁模式',
      subtitle: '只显示常用设置，搜索不受影响',
      keywords: '简洁 简单 精简 常用 显示',
      section: '通用设置',
      searchOnly: true,
      builder: (ctx) => _buildSimpleModeTile(ctx),
    ),
    // ---- 关于（与 _buildAboutSection L984-991 对齐）----
    _SettingsEntry(
      icon: Icons.info_outline,
      title: '关于应用',
      subtitle: '版本 ${AppInfo.version}',
      keywords: '关于 版本 开源 许可 更新',
      section: '关于',
      builder: (ctx) => ListTile(
        leading: _tintedIcon(
            Icons.info_outline, Theme.of(ctx).colorScheme.onSurfaceVariant),
        title: const Text('关于应用'),
        subtitle: Text('版本 ${AppInfo.version}'),
        trailing: const Icon(Icons.chevron_right_outlined),
        onTap: () => _showAboutAppPage(ctx),
      ),
    ),
  ];
}
```

条目计数账：家庭管理 ≤3 + 家庭协作 ≤2 + 物品管理 ≤3 + 通用设置 7（含简洁开关 searchOnly）+ 关于 1 = **最多 16 条**；无家庭时 14 条（少成员/动态），viewer 再少 3 条，模块开关关各少 1 条。
watch 说明：`_settingsEntries` 只允许在 build 路径调用（现有 `_buildDataManagementSection` 与新增 `_buildSettingsSearchResults` 都是），禁止在 onTap/回调里调用（`context.watch` 会抛）。扩 watch 后角色/家庭/模块开关变化条目表即时重建，是预期行为；条目 builder 内的 Consumer 保留不动。

代码段 C：`build` 搜索态分支 + 简洁裁剪（替换 L188-215；简洁定义见 §1.3）：

```dart
@override
Widget build(BuildContext context) {
  final simple = context.watch<SettingsProvider>().simpleMode;
  final searching = _settingsQuery.trim().isNotEmpty;
  return Scaffold(
    appBar: AppBar(title: const Text('我的')),
    body: ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: [
        _buildUserCard(context),
        const SizedBox(height: AppSpacing.lg),
        _buildSettingsSearchBar(context),
        const SizedBox(height: AppSpacing.lg),
        if (searching)
          _buildSettingsSearchResults(context)
        else ...[
          _buildHouseManagement(context),
          if (!simple) ...[
            const SizedBox(height: AppSpacing.lg),
            _buildFamilyCollaboration(context),
            const SizedBox(height: AppSpacing.lg),
            _buildItemManagement(context),
          ],
          const SizedBox(height: AppSpacing.lg),
          _buildDataManagementSection(context),
          const SizedBox(height: AppSpacing.lg),
          _buildAboutSection(context),
        ],
      ],
    ),
  );
}
```

代码段 D：新增 `_buildSettingsSearchResults`（放 `_clearSettingsSearch` L861-865 之后）；`_buildDataManagementSection` L820-859 改为常规态直出（删 q/filtered/空结果分支，空结果只在搜索结果卡出现）：

```dart
Widget _buildSettingsSearchResults(BuildContext context) {
  final q = _settingsQuery.trim();
  final filtered =
      _settingsEntries(context).where((e) => e.matches(q)).toList();
  final cs = Theme.of(context).colorScheme;
  return Card(
    margin: EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
            Icons.search_outlined, '搜索结果', '共 ${filtered.length} 项'),
        if (filtered.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.lg),
            child: Row(
              children: [
                Expanded(
                  child: Text('没有匹配「$q」的设置项',
                      style: AppText.bodySmall(context)
                          .copyWith(color: cs.onSurfaceVariant)),
                ),
                TextButton(
                    onPressed: _clearSettingsSearch,
                    child: const Text('清除搜索')),
              ],
            ),
          )
        else
          for (final e in filtered) e.builder(context),
      ],
    ),
  );
}

Widget _buildDataManagementSection(BuildContext context) {
  final simple = context.watch<SettingsProvider>().simpleMode;
  final entries = _settingsEntries(context)
      .where((e) => e.section == '通用设置' && !e.searchOnly)
      .where((e) => !simple || e.inSimpleMode)
      .toList();
  return Card(
    margin: EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(Icons.settings_outlined, '通用设置',
            '系统 · AI · 扫码 · 提醒 · 备份'),
        // 简洁开关独立于 entries 渲染：永不被简洁裁剪、永不与搜索条目重复。
        _buildSimpleModeTile(context),
        for (final e in entries) e.builder(context),
      ],
    ),
  );
}
```

搜索栏 L778-817 本批不动（描边口径与首页批次统一处理，不在此引入裸 alpha 填充）。

### 1.3 简洁模式（新建）

定义冻结，避免做成第二套 UI：**简洁模式 = 「我的」页常规态只显示用户卡 + 家庭管理 + 通用设置（简洁开关行 + 提醒设置 + 备份与恢复）+ 关于；家庭协作、物品管理整卡隐藏，通用设置其余四项（系统/AI/两扫码）隐藏。** 出口就是开关行本身（关掉即恢复完整模式），**不设「更多设置」行**（与开关语义重复，原稿方案删除）。不影响其他 Tab、不隐藏功能入口的深链；**搜索不受简洁限制**（搜得到全部 16 条，防「找不到设置」），搜索态不裁剪（代码段 C）。

代码段 E：`settings_provider.dart` 按现有开关同构添加（key 区 L56 后、字段区 L94 后、getter/setter 仿 `setEnableLoans` L153-159、init 仿 L293-294）：

```dart
static const String _keySimpleMode = 'simple_mode';
// 字段：bool _simpleMode = false;（默认关，老用户升级不变）
bool get simpleMode => _simpleMode;
Future<void> setSimpleMode(bool value) async {
  _simpleMode = value;
  final prefs = await NamespacedPrefs.getInstance();
  await prefs.setBool(_keySimpleMode, value);
  notifyListeners();
}
// init() 内（L294 后）：_simpleMode = prefs.getBool(_keySimpleMode) ?? false;
```

**作用域定版（原稿遗漏）**：`NamespacedPrefs` 按 `prefs_namespace.dart` 的 `deviceKeys`（L46-81）分作用域——不在表内的键落账号作用域，登出 `clearAccount()`（L296-303）会清、换账号不继承。简洁模式是「这台机器怎么显示」，与 `enable_loans/enable_inventory/list_view_mode` 同类，必须登记为设备级：

```dart
// prefs_namespace.dart deviceKeys 内（'enable_inventory' 之后）加一行：
'simple_mode',
```

不加这一行后果：登出后简洁模式被清、换账号后设置页突然变完整——验收须覆盖（§1.4）。

代码段 F：开关行本体（放 `_buildDataManagementSection` 之前；常规卡内与搜索条目共用同一 builder）：

```dart
Widget _buildSimpleModeTile(BuildContext context) {
  return Consumer<SettingsProvider>(
    builder: (ctx, settings, _) => SwitchListTile(
      secondary: _tintedIcon(Icons.view_agenda_outlined,
          Theme.of(ctx).colorScheme.onSurfaceVariant),
      title: const Text('简洁模式'),
      subtitle: const Text('只显示常用设置，搜索不受影响'),
      value: settings.simpleMode,
      onChanged: (v) => settings.setSimpleMode(v),
    ),
  );
}
```

风险：viewer 本就隐藏物品管理卡体（L623-625），与简洁裁剪叠加无冲突；无家庭时家庭管理卡只剩「当前家庭」一行，简洁态照常显示（建家入口不能藏）。条目表 watch 三个 provider 后重建频率上升，「我的」页体量小，可接受。

### 1.4 测试与验收

```bash
cd app && flutter analyze --no-pub
flutter test --no-pub --exclude-tags ui_golden test/settings_search_test.dart
```

- `settings_search_test.dart` 现测纯函数 + 源码守卫，不受影响（守卫断言的 `_settingsEntries(`、空结果文案、`_clearSettingsSearch` 均保留）；新增 widget 测（新文件 `test/profile_settings_search_test.dart`，provider 注入方式仿 `activity_red_dot_test.dart`）：搜「成员」命中成员管理、搜「分类」命中分类管理、搜「版本」命中关于应用、搜无结果空态+清除恢复；**可见性对齐**：viewer 搜「分类」无命中、无家庭搜「成员」无命中、关 enableLoans 搜「借出」无命中；简洁模式下协作/物品卡不存在、通用卡只剩开关+提醒+备份，但搜「AI」仍命中、搜「简洁」命中开关行且可关。
- Golden：profile 相关场景更新后逐张审 diff。
- 真机：搜「备份/成员/版本/扫码」各一次；开简洁模式确认只剩家庭/通用/关于三卡、关开关恢复；登出再登录确认简洁模式保留（deviceKey 生效）；viewer 账号确认无回归。
- 回退：整批 revert；`simple_mode` 键残留无害（默认关，deviceKeys 登记残留亦无害）。


## 2. 登录连接：品牌收尾 + 真实状态自动复检

文件：`server_settings_page.dart`（711 行，不动）、`server_connection_page.dart`（933 行）、`providers/server_settings_provider.dart`（461 行）、`profile_tab.dart` L667/673（已并入 §1.2 代码段 B，批二若先行则单独改这两处图标）。

### 2.1 品牌收尾（小改）

- `profile_tab.dart` L667、L673 `Icons.dns_outlined` → `Icons.storage_outlined`，与连接页卡头 L415-420 已收口口径一致（§1.2 代码段 B 已含此改动，两批只做一次）。
- `server_connection_page.dart` L157-163 已保存地址 leading dns → `Icons.lan_outlined`（当前档案 check_circle 不变），删 L415-416 注释中「档案列表 leading 不动」半句。
- 登录页 L381-401 已达标，不动。扫码连接入口：登录页仅 join 模式有扫码按钮（L481-490）；概念图 `login.webp` 的扫码入口指邀请码扫码，现状已满足，不新增服务器地址扫码（无协议约定，不发明）。

### 2.2 真实状态：进页自动复检 + 过期降级 + 切档清零 + 并发守卫

现状缺口（已逐一核对）：徽章只在手动点「测试连接」后更新；`lastVerifiedAt` 无过期概念；`switchTo`（L147-183）、`login/register/joinByInvite` 成功路径（L286/317/405）、`logout`（L430-453）、`refreshFromClient`（L456-460，无调用方）**均不清零**验证态，切档案后旧「已验证」会挂到新服务器；`testConnection` 无并发守卫，进页自动复检与手动点击会并发两次请求，且复检途中切档会把旧服务器结果写到新档案上。四件事一并修，全部收敛在 provider，页面只接线。

代码段 G：`server_settings_provider.dart` 验证态整段替换（L327-356），含尝试时刻、过期判定、清零、in-flight + 代际守卫：

```dart
/// v1.14.0 F2-V1：最近一次显式连接验证的时间与结果（未验证 / 已验证 / 失败）。
/// 仅内存态：重启后回到「未验证」，不把猜测的「已连接」当成已验证。
DateTime? lastVerifiedAt;
bool? lastVerifyFailed;

/// 最近一次验证尝试时刻（成功/失败都写）：过期判定以此为准，
/// 失败徽章同样会过期，不把旧失败当现状（原稿只判成功态，失败永不过期）。
DateTime? lastVerifyAt;

/// 验证结果有效期：超过 10 分钟视为「未验证」，不把旧结论当现状。
static const Duration verifyFreshness = Duration(minutes: 10);

static bool isVerifyStale(DateTime? attemptAt, DateTime now) =>
    attemptAt != null && now.difference(attemptAt) > verifyFreshness;

bool get verifyStale => isVerifyStale(lastVerifyAt, DateTime.now());

Future<bool>? _verifyInFlight;
int _verifyGeneration = 0;

/// 身份变更（切档/登录/注册/邀请加入/登出/地址刷新）时清零验证态：
/// 旧服务器/旧账号的结论不得挂到新身份上；代际 +1 使在途请求结果作废。
void _clearVerifyState() {
  _verifyGeneration++;
  _verifyInFlight = null;
  lastVerifiedAt = null;
  lastVerifyFailed = null;
  lastVerifyAt = null;
}

/// 测试连接 + 校验 token：GET /api/auth/me。
/// 并发调用共享同一个在途请求（进页自动复检与手动点击不重复打）；
/// 请求途中身份变更则结果丢弃、返回 false，不写新身份的验证态。
Future<bool> testConnection() {
  final inFlight = _verifyInFlight;
  if (inFlight != null) return inFlight;
  final generation = _verifyGeneration;
  late final Future<bool> future;
  future = _testConnectionOnce(generation).whenComplete(() {
    if (identical(_verifyInFlight, future)) _verifyInFlight = null;
  });
  _verifyInFlight = future;
  return future;
}

Future<bool> _testConnectionOnce(int generation) async {
  bool stale() => generation != _verifyGeneration;
  try {
    final data = await _api.get('/api/auth/me');
    if (stale()) return false;
    if (data is Map && data['username'] != null) {
      _username = data['username'].toString();
      _nickname = data['nickname']?.toString() ?? '';
      await _prefs.setUsername(_username);
      if (stale()) return false;
      lastVerifiedAt = DateTime.now();
      lastVerifyAt = lastVerifiedAt;
      lastVerifyFailed = false;
      notifyListeners();
      return true;
    }
    lastVerifiedAt = null;
    lastVerifyAt = DateTime.now();
    lastVerifyFailed = true;
    notifyListeners();
    return false;
  } catch (_) {
    if (stale()) return false;
    lastVerifiedAt = null;
    lastVerifyAt = DateTime.now();
    lastVerifyFailed = true;
    notifyListeners();
    return false;
  }
}
```

清零点位（逐个落实，不再是「核对若未清零」）：

| 方法 | 插入位置 | 说明 |
|---|---|---|
| `switchTo` L147 | `_api.switchServer(...)`（L158）之前 | 切档即清零，随后 L172 既有 notify 一并刷新徽章为「未验证」 |
| `login` L266 | 成功路径 `_upsertProfile` 后、`notifyListeners()`（L286）之前 | 只在成功时清；失败走 `_rollback` 回旧身份，验证态保留旧结论（正确） |
| `register` L297 | 同上，L317 之前 | 同 login |
| `joinByInvite` L377 | 同上，L405 之前 | 同 login |
| `logout` L430 | 方法首行 | 登出后徽章「未连接」，不残留旧验证 |
| `refreshFromClient` L456 | 方法首行 | 无调用方的死代码，一并清零防将来误用 |

代码段 H：`server_connection_page.dart` 自动复检接线。现有 `_testConnection` L64-76 加 `silent` 参数并加 `_isTesting` 守卫；新增 `initState`（现有只有 `didChangeDependencies` L43-47 探 GC，不动）；切档成功与重新登录返回后各复检一次：

```dart
@override
void initState() {
  super.initState();
  // 进页自动复检一次（已配置才测；失败只更新徽章，不弹 SnackBar 打扰）
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _testConnection(silent: true);
  });
}

Future<void> _testConnection({bool silent = false}) async {
  if (_isTesting) return; // 与手动点击互斥；provider 层另有 in-flight 守卫
  final server = context.read<ServerSettingsProvider>();
  if (!server.isConfigured) return;
  setState(() => _isTesting = true);
  try {
    final ok = await server.testConnection();
    if (!mounted || silent) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(ok ? '连接成功' : '连接失败，请检查服务器地址与网络')),
    );
  } finally {
    if (mounted) setState(() => _isTesting = false);
  }
}
```

接线两处：①档案列表 onTap L167-178，`await server.switchTo(p)` 后、SnackBar 之后加 `if (mounted) _testConnection(silent: true);`（新档案未配置时内部直接返回）；②`_relogin` L99-110，`await Navigator.push(...)` 返回后加同句（登录成功清零后立即复检，徽章从「未验证」变真实结果；取消登录且仍未配置则不测）。

代码段 I：`_connectionBadge` L785-808 分支与颜色整段替换（过期覆盖成功与失败两态）：

```dart
final verifiedAt = server.lastVerifiedAt;
final stale = server.verifyStale;
final color = !server.isConfigured
    ? cs.outline
    : (server.lastVerifyFailed == true && !stale
        ? cs.error
        : (verifiedAt != null && !stale ? cs.primary : cs.outline));
final String label;
final String tooltip;
if (!server.isConfigured) {
  label = '未连接';
  tooltip = '尚未配置服务器地址';
} else if (stale) {
  label = '未验证';
  tooltip = server.lastVerifyFailed == true
      ? '上次验证失败已超过 10 分钟，请点击「测试连接」重新确认'
      : '上次验证已超过 10 分钟，请点击「测试连接」重新确认';
} else if (server.lastVerifyFailed == true) {
  label = '验证失败';
  tooltip = '最近一次连接验证失败，请点击「测试连接」重试';
} else if (verifiedAt == null) {
  label = '未验证';
  tooltip = '已配置地址但尚未验证连通性，请点击「测试连接」';
} else {
  final local = verifiedAt.toLocal().toString();
  final t = local.length >= 16 ? local.substring(11, 16) : local;
  label = '已验证 · $t';
  tooltip = '最近一次验证成功：$local';
}
```

手动测试成功文案可带耗时：`testConnection` 现返回 bool，如需耗时另加字段，不在本批扩接口——概念图「连接检测中」由现有 `_isTesting` 转圈（L452-458）承担，自动复检期间按钮同样禁用+转圈，已满足。

风险：进页自动请求一次 `/api/auth/me`，离线时徽章变「验证失败」是真实状态而非回归；与启动预检（main.dart L440-446）不重复冲突。切档途中在途复检结果被代际守卫丢弃，随后代码段 H 的切档后复检会给出新档案真实结果。

### 2.3 测试与验收

```bash
cd app && flutter analyze --no-pub
flutter test --no-pub --exclude-tags ui_golden test/contract_regression_test.dart
```

- 新增单测（新文件 `test/server_verify_state_test.dart`）：`isVerifyStale` 边界（null→false、9 分钟→false、11 分钟→true，纯函数直接测，不注入时钟）；并发两次 `testConnection()` 只打一次请求（可计数 fake ApiClient）；切档/登出后 `lastVerifiedAt/lastVerifyFailed/lastVerifyAt` 全 null。
- 真机：关服务器进系统设置页，徽章自动变「验证失败」；开服务器重进变「已验证 · 时间」；等 10 分钟（或临时改常量）成功/失败两态都降级「未验证」；切到另一档案徽章先「未验证」再自动出新结果、不串旧时间；自动复检转圈时点「测试连接」无二次请求（按钮禁用）。
- 回退：三处独立 hunk（品牌图标 / provider 验证态 / 页面接线+徽章），可只退自动复检保留品牌收尾；provider 整段替换回退时注意清零点位六处一并撤。

## 3. 家庭动态：操作者名兜底修正与颜色回正

文件：`family_activity_page.dart`（1115 行）、`widgets/member_avatar.dart`（`memberDisplayName` L92-96，本批不改其实现，空串问题在纯函数层兜住，见下）。

### 3.1 现状证据

- 取名链 L537-551：`_memberNames[uid]`（在册成员，L99-108 建索引）> `memberDisplayName(log)`（日志内嵌）> `target_name` > `'?'`。**`target_name` 是动态目标名（物品/空间），不是人名**，落到这一档会显示「操作者：鲜牛奶」类假信息，必须删。选择模式 L703-704 是另一条简化链 `_memberNames[uid] ?? memberDisplayName(log)`，同样会落到 `'?'`/空串，本批统一走同一纯函数（原稿遗漏）。
- `memberDisplayName` L92-96 空串不回落：`nickname` 为 `''` 时 `??` 不触发，返回 `''` 而非继续落 username/`'?'`。纯函数须把空串/空白/`'?'` 一律视为缺失。
- 呈现 L585-598：主文案 `_summaryView(activitySummaryText(log))`（「」内目标名加粗，L488-505）+ 次行「操作者：$name」。**服务端 summary 已含操作者名**（`server/app/services/activity.py` 的 `summary_item_add` 等 20 余个摘要函数统一 `f"{who} 添加了…"`，仅屋主转移一条例外），因此**不做名字前缀、不做「我」改写**（原稿代码段 J 删除：会与 summary 重复，改「我」需改写 summary 首词、易误伤同名）。副行保留的理由：summary 里的名字是写入时冻结的，副行给的是当前显示名（改名后可对照），退出成员时副行标「已退出成员」而 summary 保留历史名。
- 颜色违例四处：操作者副行 L596、trailing 时间 L621、选择模式副行 L722、概览副行 L959 均 `scheme.outline` 作正文，全部回正 `scheme.onSurfaceVariant`（原稿只列两处）。
- 头像 L566 `memberAvatar(name, size: 32, ...)`，name 为 '?' 时首字母占位；改后 name 永不为 '?'。

### 3.2 改法：抽纯函数 + 两处调用 + 四处颜色

代码段 J：纯函数放文件顶部 `activitySummaryText`（L31-34）之后，顶层函数便于单测直接 import：

```dart
/// 操作者显示名（纯函数）：在册成员索引 > 日志内嵌字段 > 「已退出成员」。
/// 不兜底 target_name——那是物品/空间名，冒充人名是假信息；
/// 空串/空白/'?' 一律视为缺失（memberDisplayName 空 nickname 不回落）。
String resolveActorName({String? joined, String? embedded}) {
  final j = joined?.trim() ?? '';
  if (j.isNotEmpty && j != '?') return j;
  final e = embedded?.trim() ?? '';
  if (e.isNotEmpty && e != '?') return e;
  return '已退出成员';
}
```

代码段 K：普通 tile 取名替换 L536-551，副行替换 L589-598（name 永不为空/'?'，删条件判断）：

```dart
final uid = log['user_id']?.toString() ?? '';
final name = resolveActorName(
  joined: _memberNames[uid],
  embedded: memberDisplayName(log),
);
// …created/timeText/canUndo/avatarFile 不变…
title: Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    _summaryView(activitySummaryText(log)),
    Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(
        '操作者：$name',
        style: AppText.bodySmall(context)
            .copyWith(color: scheme.onSurfaceVariant),
      ),
    ),
  ],
),
```

头像传参不变（`memberAvatar(name, ...)`，退出成员首字母「已」可接受，筛选行不含退出成员的现状 L60-61 不变）。trailing 时间 L620-621 颜色同改 `scheme.onSurfaceVariant`。

代码段 L：选择模式取名替换 L702-704，副行颜色 L719-723 同改：

```dart
final uid = log['user_id']?.toString() ?? '';
final name = resolveActorName(
  joined: _memberNames[uid],
  embedded: memberDisplayName(log),
);
// subtitle: Text('$name · $timeText', style: …copyWith(color: scheme.onSurfaceVariant))
```

概览副行 L956-959「按当前筛选」颜色同改 `scheme.onSurfaceVariant`。`scheme.outlineVariant` 分隔线（L327/748/963/1036）是描边用途，不动。

成员页（house_members_page.dart）与概念图 `family.webp` 的成员角色列表现状已具备（头像+名+角色），不在本批改。

### 3.3 测试与验收

```bash
cd app && flutter analyze --no-pub
flutter test --no-pub --exclude-tags ui_golden test/activity_red_dot_test.dart
```

- 新增单测（追加进 `activity_red_dot_test.dart`，已 import 本页）：`resolveActorName` 五例——在册优先于内嵌、内嵌兜底、双缺失→「已退出成员」、空串/空白内嵌→「已退出成员」、`'?'` 内嵌→「已退出成员」；target_name 不冒充由函数签名保证（无此参数），另加源码守卫断言本页不再出现 `log['target_name']` 于取名处（聚合 `_canMerge` L511 的 target_name 比较是合法用途，守卫须限定取名段或断言 `resolveActorName(` 出现两次）。
- 真机：退出成员的历史动态副行显示「操作者：已退出成员」、头像首字母「已」；改名成员副行显示新名；选择模式副行同口径；深色下副行/时间可读。
- 回退：单文件 revert。

## 4. 提醒：中心分组未读 + 设置层级修正

文件：`notification_page.dart`（337 行）、`reminder_settings_page.dart`（602 行）、`providers/notification_provider.dart`（63 行）、`api/notifications_api.dart`（41 行，接口已够：list/markRead/markAllRead/delete，不改）、`models/models.dart`（`AppNotification.copyWith` L1005 起已存在，不改）。

### 4.1 提醒中心：分组 + 全部已读 + 本地更新保滚动

现状：平铺 `ListView.builder` L61-67；AppBar 仅「全部清除」L28-43；`markAllAsRead/markAsRead`（provider L34-42）调 API 后 `loadNotifications()` 全量重载——列表重建、滚动位置丢失（原稿只提验收、本轮直接修）；条目 `Slidable` 无 key，分组/重排后滑动状态易串。类型图标/色 L266-307 已完备（expire/low_stock/loan_due/warranty_due/maintenance_due/update）。

分组口径冻结：**按类型分五组**——过期与临期（expire）、借出逾期（loan_due）、库存提醒（low_stock）、保修与维护（warranty_due+maintenance_due）、其他（update/未知）；组内保持服务端倒序；空组不渲染；组头带未读计数。未读项组内置顶？不做——保持时间序，未读靠现有底色+圆点，避免顺序跳动。
性能口径：**保持 `ListView.builder` 懒加载**，先把分组拍平成 rows（组头行/条目行）再 builder 渲染，不退回一次性构造全部条目的 `ListView(children:)`（原稿方案删除）；`SlidableAutoCloseBehavior` 包裹关系不变。

代码段 M：`notification_page.dart` 分组纯函数 + 拍平（文件顶部，class 之前；顶层函数便于单测）：

```dart
/// 提醒分组口径（纯函数便于单测）：type -> 组名，未知类型落「其他」。
String notificationGroupOf(String type) => switch (type) {
      'expire' => '过期与临期',
      'loan_due' => '借出逾期',
      'low_stock' => '库存提醒',
      'warranty_due' || 'maintenance_due' => '保修与维护',
      _ => '其他',
    };

const List<String> kNotificationGroupOrder = [
  '过期与临期', '借出逾期', '库存提醒', '保修与维护', '其他',
];

/// 拍平后的列表行：group 非空为组头行，item 非空为通知行。
typedef NotificationRow = ({
  String? group,
  int unread,
  AppNotification? item,
});

List<NotificationRow> groupedNotificationRows(
    List<AppNotification> notifications) {
  final groups = <String, List<AppNotification>>{};
  for (final n in notifications) {
    groups.putIfAbsent(notificationGroupOf(n.type), () => []).add(n);
  }
  return [
    for (final g in kNotificationGroupOrder)
      if (groups[g]?.isNotEmpty ?? false) ...[
        (group: g, unread: groups[g]!.where((n) => !n.isRead).length, item: null),
        for (final n in groups[g]!) (group: null, unread: 0, item: n),
      ],
  ];
}
```

代码段 N：body 列表改分组 builder（替换 L58-69），`_groupHeader` 完整代码（放 `_buildNotificationItem` 之前），条目加 key（L79 `Slidable(` 加一行）：

```dart
final rows = groupedNotificationRows(provider.notifications);
return SlidableAutoCloseBehavior(
  child: RefreshIndicator(
    onRefresh: () => provider.loadNotifications(),
    child: ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final row = rows[index];
        if (row.group != null) {
          return _groupHeader(context, row.group!, row.unread);
        }
        return _buildNotificationItem(context, provider, row.item!);
      },
    ),
  ),
);
```

```dart
Widget _groupHeader(BuildContext context, String group, int unread) {
  final cs = Theme.of(context).colorScheme;
  return Semantics(
    header: true,
    label: unread > 0 ? '$group，$unread 条未读' : group,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.xs),
      child: Row(
        children: [
          Expanded(
            child: Text(
              group,
              style: AppText.titleSmall(context)
                  .copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          if (unread > 0)
            Text(
              '$unread 未读',
              style: AppText.bodySmall(context).copyWith(
                  color: cs.primary, fontWeight: FontWeight.w600),
            ),
        ],
      ),
    ),
  );
}
```

```dart
// _buildNotificationItem 内 L79：Slidable 加 key，分组/markAll 后状态不串、滚动不跳
return Slidable(
  key: ValueKey('notif-${notification.id}'),
  groupTag: 'tidy_notifications',
  // …其余不变…
```

代码段 O：provider 本地更新（`notification_provider.dart` L34-42 整段替换；API 成功后只改本地 `isRead`，不再全量重载，滚动位置与分组顺序天然保持；失败抛错、本地不动）：

```dart
Future<void> markAsRead(String notificationId) async {
  await _notificationsApi.markRead(notificationId);
  _notifications = [
    for (final n in _notifications)
      n.id == notificationId ? n.copyWith(isRead: true) : n,
  ];
  notifyListeners();
}

Future<void> markAllAsRead() async {
  await _notificationsApi.markAllRead();
  _notifications = [
    for (final n in _notifications) n.copyWith(isRead: true),
  ];
  notifyListeners();
}
```

代码段 P：AppBar 加「全部已读」（替换 L28-43 的 Consumer builder；无未读隐藏，失败给 SnackBar 不静默）：

```dart
Consumer<NotificationProvider>(
  builder: (context, provider, _) {
    if (provider.notifications.isEmpty) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (provider.unreadCount > 0)
          TextButton(
            onPressed: () async {
              try {
                await provider.markAllAsRead();
              } catch (_) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('全部已读失败，请重试')),
                  );
                }
              }
            },
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            child: Text(
              '全部已读',
              style: AppText.bodyMedium(context).copyWith(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w500),
            ),
          ),
        TextButton(
          onPressed: () => _showClearAllDialog(context, provider),
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          child: Text(
            '全部清除',
            style: AppText.bodyMedium(context).copyWith(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w500),
          ),
        ),
      ],
    );
  },
),
```

条目本体 `_buildNotificationItem` 除加 key 外不动（左滑删除、点击直达、语义标签保留）；点击未读条目 `markAsRead` 改本地更新后，返回列表滚动位置同样保持。

### 4.2 提醒设置：层级修正

现状顺序（build L214-535）：阈值卡 → 提前提醒卡 → 开关+权限卡（第三）→ 巡检卡 → 备份卡。改后顺序：**开关+权限卡置顶 → 阈值卡 → 提前提醒卡 → 巡检卡 → 备份卡**（纯移动 Card 块顺序，L337-375 开关卡整段剪切到 L220 之前，块间 `SizedBox(height: AppSpacing.lg)` 随行，不改内部逻辑，唯通知权限副标题按下方改动态文案）。

禁用口径定版（修正原稿两处）：①**阈值卡不禁用**——它影响列表档位/统计/首页汇总（§0.7），与过期提醒总开关无关，关提醒后仍可调；②**不用 Opacity**——全库纪律明确不用半透明造新表面（`space_hierarchy_page.dart` 拖拽态注释、`order_batch_preview_page.dart` 跳过行注释），禁用态用 `IgnorePointer` + `Semantics(enabled: false)` + 可见说明行，参数保留不丢、选中态照常可读。

代码段 Q：提前提醒卡（移动后位于阈值卡之后）外层包裹与说明行。卡内原内容 L273-333 原样，仅标题/副标题在禁用时降为 `onSurfaceVariant`（给 Text 加 style，与现写法一致）：

```dart
// enableExpireNotification 为总开关真值（settingsProvider 已在 build 作用域）
Semantics(
  enabled: settingsProvider.enableExpireNotification,
  label: settingsProvider.enableExpireNotification
      ? null
      : '过期提前提醒已关闭，开启上方「启用过期提醒」后可调整',
  child: IgnorePointer(
    ignoring: !settingsProvider.enableExpireNotification,
    child: Card(
      margin: EdgeInsets.zero,
      child: Column(
        children: [
          ListTile(
            leading: _tintedIcon(Icons.notifications_active_outlined,
                AppDataPalette.functionIcon['import']!),
            title: Text(
              '过期提前提醒',
              style: settingsProvider.enableExpireNotification
                  ? null
                  : AppText.bodyLarge(context).copyWith(
                      color:
                          Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            subtitle: Text(
              settingsProvider.enableExpireNotification
                  ? '选择提醒时间点（可多选）'
                  : '已关闭，开启上方「启用过期提醒」后可调整',
            ),
          ),
          // …chips 网格（L281-305）与过期提醒时间行（L306-331）原样…
        ],
      ),
    ),
  ),
),
```

开关卡内通知权限行副标题动态化（替换 L354-355，权限未授予且总开关开时明示后果，点击仍走既有 `_requestNotificationPermission`/系统设置逻辑 L357-363 不变）：

```dart
title: const Text('通知权限'),
subtitle: Text(
  _notificationPermissionGranted
      ? '允许APP发送通知'
      : (settingsProvider.enableExpireNotification
          ? '未开启，过期提醒不会送达'
          : '允许APP发送通知'),
  style: (!_notificationPermissionGranted &&
          settingsProvider.enableExpireNotification)
      ? AppText.bodySmall(context)
          .copyWith(color: AppColors.of(context).warning)
      : null,
),
```

（需确认本页已 import `app_colors.dart`——现状 import 区 L1-15 无此行，实施时补 `import '../../theme/app_colors.dart';`。）
权限实查已达标（L67-76 + resumed 复检 L51-54），不动；`_exactAlarmPermissionKey` 缓存写入 L172/178 与实查并存，属遗留，不在本批清。巡检卡层级已正确（总开关在卡首 L386-398、子开关条件展开 L399 起），不动；备份提醒卡不动。

### 4.3 测试与验收

```bash
cd app && flutter analyze --no-pub
flutter test --no-pub --exclude-tags ui_golden test/notification_stale_item_test.dart
```

- 新增单测（追加进 `notification_stale_item_test.dart`，已 import 本页）：`notificationGroupOf` 五组+未知落其他；`groupedNotificationRows` 组序固定、组内顺序不变、空组不渲染、组头未读计数正确；markAll 后本地全已读且不触发 list 重载（fake API 计数）。
- 真机：造五类通知各一条确认分组与未读计数；列表滚到中部点「全部已读」，圆点消失、按钮隐藏、**滚动位置不跳**；左滑删除在分组后仍可用且不串行；关总开关确认提前提醒卡不可点且有说明、阈值卡仍可调，开回恢复；权限未授予且总开关开时副标题 warning 文案出现。
- 回退：中心（页+provider）与设置两文件独立 revert；分组纯函数删除无残留。

## 5. 批次顺序与总验收

1. **批一（设置）**：搜索全覆盖（§1.2）→ 简洁模式（§1.3，含 deviceKeys 登记）。风险：条目表 watch 扩围、可见性对齐。
2. **批二（登录连接）**：品牌图标收尾（与批一图标改动去重）→ 自动复检+过期+清零+并发守卫（§2.2 整段）。风险：进页多一次请求。
3. **批三（家庭动态）**：纯函数取名+两处调用+四处颜色（§3.2），不做名字前缀/「我」。
4. **批四（提醒）**：中心分组+全部已读+本地更新（§4.1）→ 设置层级移动+禁用态（§4.2，阈值卡不禁用、不用 Opacity）。

每批：`flutter analyze --no-pub` issue 数不新增；相关单测绿；Golden diff 逐张审；真机过对应验收行。全部静态核对口径，代码段未经编译验证，实施时以编译器与测试为准修正细节。

## 点检修订落实账（2026-12-31 第二轮，对照 HEAD e10c503）

上一轮文末点检的五条问题已全部落实进正文，本节只留映射账，不再留待办：

| 上轮问题 | 落实位置 |
|---|---|
| `house` 变量作用域不存在、可见性对齐 | §1.2 代码段 B 显式 watch `currentHouse/canEdit/enableLoans/enableInventory`，生成条件与常规卡逐项对齐，全量 16 条逐条代码+计数账，§1.4 补 viewer/无家庭/关模块 widget 测 |
| 简洁开关被裁剪、「更多设置」与开关重复、NamespacedPrefs 作用域 | §1.3 开关行独立渲染永不裁剪（searchOnly 条目只供搜索命中），删「更多设置」行，`simple_mode` 登记 `deviceKeys` 并给登出验收 |
| `switchTo` 不清零、自动复检并发、失败态永不过期 | §2.2 代码段 G 清零六点位表 + in-flight/代际守卫 + `lastVerifyAt` 使失败同样过期，代码段 H/I 接线与徽章整段 |
| Opacity 与全库纪律冲突 | §4.2 代码段 Q 改 IgnorePointer+Semantics+说明行；另修正阈值卡误禁用（影响列表档位，必须可调） |
| `_groupHeader` 无代码、非 builder 性能、markAll 滚动丢失 | §4.1 代码段 M/N 拍平 rows 保持 builder 懒加载+组头完整代码+Slidable key，代码段 O 本地更新保滚动 |
| 取名纯函数与测试（正文原为「抽纯函数便于测」一句话） | §3.2 代码段 J/K/L 纯函数+普通/选择两处调用，§3.3 五例单测；删名字前缀/「我」方案并说明 summary 已含名 |
