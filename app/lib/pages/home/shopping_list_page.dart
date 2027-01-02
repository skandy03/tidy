import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/models.dart';
import '../../providers/item_provider.dart';
import '../../providers/house_provider.dart';
import '../../providers/space_provider.dart';
import 'shopping_scope.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/brand_motif.dart';
import '../../widgets/error_state_view.dart';
import '../../theme/app_text.dart';
import '../../widgets/app_section_title.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_icon_size.dart';
import '../../utils/prefs_namespace.dart';

/// 购物清单聚合页（A 项 / v1.7.14）：
/// 把低库存物品汇成一张可勾选的出门清单，按分类分组。
/// - 勾买即入库（默认）：勾选时把「待购数」补进物品数量，物品自然离开清单
/// - 只记不入库（可切换）：勾选仅做标记并持久化，数量不变
/// - 手动添加条目：与物品无关的临时清单行，勾选即移除
class ShoppingListPage extends StatefulWidget {
  const ShoppingListPage({super.key});

  @override
  State<ShoppingListPage> createState() => _ShoppingListPageState();
}

class _ShoppingListPageState extends State<ShoppingListPage> {
  // v1.13.12 第 7 项（F5）：三个本机 key 加「账号 + 家庭」维度，切家庭不再串号。
  String _scopeUser = '';
  String _scopeHouse = '';
  bool _scopeLoaded = false;

  /// 旧版无维度键（v1.13.11 及以前），仅用于一次性迁移。
  static const String _legacyManual = 'shopping_list_manual_items';
  static const String _legacyRestock = 'shopping_list_restock_mode';
  static const String _legacyChecked = 'shopping_list_checked_only_ids';

  String _key(String name) => ShoppingScope.key(
        username: _scopeUser,
        houseId: _scopeHouse,
        name: name,
      );

  // Future 必须缓存：写 build 里会每次重建都重新发 N+1 请求
  Future<List<Item>>? _lowStockFuture;
  String? _lowStockHouseId;

  // 阈值缓存：加载低库存时顺带记录
  final Map<String, int> _thresholds = {};

  // 待购数（itemId -> count），默认 = 阈值 - 现有数量 + 1
  Map<String, int> _buyCounts = {};

  // 只记不入库模式下已勾选（本会话内保留条目 + 勾选时间戳，持久化）
  final Set<String> _checkedOnly = {};
  final Map<String, int> _checkedAt = {};

  /// v1.8.2 B6：本次会话内已点按待完成（乐观置位，失败回退）——
  /// 行还在列表时 Checkbox 不再恒 false
  final Set<String> _pendingChecked = {};

  bool _restockMode = true;
  List<Map<String, dynamic>> _manualItems = [];

  @override
  void initState() {
    super.initState();
  }

  /// 旧版无维度键一次性迁移：新键已存在则不动，旧键存在则搬到当前作用域并删除。
  Future<void> _migrateLegacy(SharedPreferences prefs, String newKey, String legacyKey) async {
    if (prefs.containsKey(newKey)) return;
    final old = prefs.get(legacyKey);
    if (old == null) return;
    if (old is String) {
      await prefs.setString(newKey, old);
    } else if (old is bool) {
      await prefs.setBool(newKey, old);
    } else if (old is List) {
      await prefs.setStringList(newKey, old.map((e) => e.toString()).toList());
    }
    await prefs.remove(legacyKey);
  }

  /// 按「账号 + 家庭」加载本机态；切家庭时整套重载（含勾选态与勾选时间）。
  Future<void> _loadScope(String houseId) async {
    final prefs = await NamespacedPrefs.getInstance();
    final user = prefs.getString('username') ?? '';
    final manualKey = ShoppingScope.key(
        username: user, houseId: houseId, name: ShoppingScope.kManual);
    final restockKey = ShoppingScope.key(
        username: user, houseId: houseId, name: ShoppingScope.kRestockMode);
    final checkedKey = ShoppingScope.key(
        username: user, houseId: houseId, name: ShoppingScope.kCheckedOnly);
    final checkedAtKey = ShoppingScope.key(
        username: user, houseId: houseId, name: ShoppingScope.kCheckedAt);
    await _migrateLegacy(prefs, manualKey, _legacyManual);
    await _migrateLegacy(prefs, restockKey, _legacyRestock);
    await _migrateLegacy(prefs, checkedKey, _legacyChecked);

    List<Map<String, dynamic>> manual = [];
    final manualRaw = prefs.getString(manualKey);
    if (manualRaw != null && manualRaw.isNotEmpty) {
      try {
        manual = (jsonDecode(manualRaw) as List)
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      } catch (_) {}
    }
    final checkedAt = <String, int>{};
    final checkedAtRaw = prefs.getString(checkedAtKey);
    if (checkedAtRaw != null && checkedAtRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(checkedAtRaw);
        if (decoded is Map) {
          decoded.forEach((k, v) {
            final ms = v is int ? v : int.tryParse(v.toString());
            if (ms != null) checkedAt[k.toString()] = ms;
          });
        }
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _scopeUser = user;
      _scopeHouse = houseId;
      _scopeLoaded = true;
      _restockMode = prefs.getBool(restockKey) ?? true;
      _manualItems = manual;
      _checkedOnly
        ..clear()
        ..addAll(prefs.getStringList(checkedKey) ?? const <String>[]);
      _checkedAt
        ..clear()
        ..addAll(checkedAt);
      _lowStockHouseId = houseId;
      _lowStockFuture = null;
      _buyCounts = {};
      _thresholds.clear();
    });
  }

  Future<void> _persistManual() async {
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setString(_key(ShoppingScope.kManual), jsonEncode(_manualItems));
  }

  Future<void> _persistCheckedOnly() async {
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setStringList(
        _key(ShoppingScope.kCheckedOnly), _checkedOnly.toList());
    await prefs.setString(
        _key(ShoppingScope.kCheckedAt), jsonEncode(_checkedAt));
  }

  Future<void> _toggleRestockMode(bool value) async {
    // v1.7.26 P2-8（D-4=B）：已有「只记」标记时切模式会清空，先二次确认
    if (_checkedOnly.isNotEmpty && !value) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('切换清单模式？'),
          content: Text(
            '切换后将清空 ${_checkedOnly.length} 条「只记不入库」标记，这些物品会重新出现在清单中。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认切换'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    final prefs = await NamespacedPrefs.getInstance();
    await prefs.setBool(_key(ShoppingScope.kRestockMode), value);
    // 切换模式 = 开启新一轮清单：清空「只记」标记，避免勾买模式下
    // 旧标记把物品永久过滤掉
    _checkedOnly.clear();
    _checkedAt.clear();
    await prefs.remove(_key(ShoppingScope.kCheckedOnly));
    await prefs.remove(_key(ShoppingScope.kCheckedAt));
    if (!mounted) return;
    setState(() {
      _restockMode = value;
      _lowStockFuture = null; // 重新按当前模式过滤加载
    });
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(value
            ? '已切换为「勾选入库」：勾选后按待购数增加库存'
            : '已切换为「仅标记」：勾选只做标记，不改库存'),
      ),
    );
  }

  int _defaultBuyCount(Item item, int threshold) {
    final need = threshold - item.quantity + 1;
    return need > 1 ? need : 1;
  }

  int _buyCountFor(Item item, int threshold) {
    return _buyCounts[item.id] ?? _defaultBuyCount(item, threshold);
  }

  /// 勾买即入库：把待购数补进数量，成功后刷新清单。
  Future<void> _checkItem(Item item, int threshold) async {
    final buyCount = _buyCountFor(item, threshold);
    final itemProvider = context.read<ItemProvider>();
    try {
      // v1.13.12 第 11 项：勾买入库在流水里记 import，与手动 ±1 区分来源
      await itemProvider.restockItem(item, buyCount, source: 'import');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已入库 ${item.name} ×$buyCount')),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _pendingChecked.remove(item.id)); // 失败回退勾选态
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('入库失败，请检查网络后重试')),
      );
      return; // 失败保持行不变
    }
    if (!mounted) return;
    setState(() => _pendingChecked.remove(item.id)); // 成功后行将移出清单
    _refreshList();
  }

  /// 只记不入库：本地标记并持久化（行隐藏）。v1.7.26 P2-8：给撤销出口。
  Future<void> _checkItemOnly(Item item) async {
    _checkedOnly.add(item.id);
    _checkedAt[item.id] = DateTime.now().millisecondsSinceEpoch;
    await _persistCheckedOnly();
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('已标记「${item.name}」，可从底部「查看已勾选」恢复'),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () => _uncheckOnly(item.id),
          ),
        ),
      );
  }

  /// v1.7.26 P2-8：撤销单条「只记」标记
  Future<void> _uncheckOnly(String itemId) async {
    _checkedOnly.remove(itemId);
    _checkedAt.remove(itemId);
    await _persistCheckedOnly();
    if (mounted) setState(() {});
  }

  /// v1.7.26 P2-8（D-4=B）：查看并恢复已勾选的「只记」条目
  void _showCheckedOnlySheet(BuildContext context) {
    final itemProvider = context.read<ItemProvider>();
    final nameById = {for (final it in itemProvider.allItems) it.id: it.name};
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('已勾选（${_checkedOnly.length}）',
                      style: AppText.titleMedium(sheetContext)),
                  TextButton(
                    onPressed: () {
                      _checkedOnly.clear();
                      _persistCheckedOnly();
                      Navigator.pop(sheetContext);
                      if (mounted) setState(() {});
                    },
                    child: const Text('全部恢复'),
                  ),
                ],
              ),
            ),
            ..._checkedOnly.map((id) => ListTile(
                  leading: const Icon(Icons.restore_outlined),
                  title: Text(nameById[id] ?? '物品（已移出清单）'),
                  trailing: Text('恢复', style: AppText.labelSmall(context)),
                  onTap: () {
                    _uncheckOnly(id);
                    Navigator.pop(sheetContext);
                  },
                )),
            const SizedBox(height: AppSpacing.sm),
          ],
        ),
      ),
    );
  }

  void _refreshList() {
    setState(() {
      _lowStockFuture = null;
      _buyCounts = {};
    });
  }

  Future<void> _showAddManualDialog() async {
    final nameController = TextEditingController();
    final qtyController = TextEditingController(text: '1');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('手动添加清单项'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameController,
              autofocus: true,
              decoration: const InputDecoration(hintText: '名称'),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: qtyController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(hintText: '数量'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('添加'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final name = nameController.text.trim();
    final qty = int.tryParse(qtyController.text) ?? 1;
    if (name.isEmpty) return;
    setState(() {
      _manualItems.add({'name': name, 'qty': qty > 0 ? qty : 1});
    });
    await _persistManual();
  }

  @override
  Widget build(BuildContext context) {
    final currentHouse = context.read<HouseProvider>().currentHouse;
    return Scaffold(
      appBar: AppBar(
        title: const Text('购物清单'),
        actions: [
          // v1.15.1 UI-8：带文字的模式切换 + 说明点击后去向，消除纯图标语义不明
          Tooltip(
            message: _restockMode
                ? '当前：勾买即入库；点击切换为「只记不入库」'
                : '当前：只记不入库；点击切换为「勾买即入库」',
            child: TextButton.icon(
              icon: Icon(
                _restockMode
                    ? Icons.checklist_outlined
                    : Icons.inventory_2_outlined,
                size: AppIconSize.sm,
              ),
              label: Text(_restockMode ? '勾选入库' : '仅标记'),
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.onSurface,
                visualDensity: VisualDensity.compact,
                // v1.16 V1-1c：compact 扣 8px，写 44 实际落 36。
                minimumSize: const Size(0, 44),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
              ),
              onPressed: () => _toggleRestockMode(!_restockMode),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.add_outlined),
            tooltip: '手动添加',
            onPressed: _showAddManualDialog,
          ),
        ],
      ),
      body: Column(
        children: [
          // v6 5.4：购物清单是个人本机数据（勾选状态存本地），不与其他成员
          // 共享、不纳入权限与留痕——顶部标注说明，避免家人误以为共享。
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(
              children: [
                Icon(Icons.phone_android_outlined,
                    size: AppIconSize.badge, color: Theme.of(context).colorScheme.outline),
                const SizedBox(width: 6),
                Text(
                  '清单数据仅存本机，不与家庭成员共享',
                  style: AppText.bodySmall(context).copyWith(
                        color: Theme.of(context).colorScheme.outline,
                      ),
                ),
              ],
            ),
          ),
          Expanded(
            child: currentHouse == null
                ? const EmptyStateView(
                    icon: Icons.home_outlined,
                    title: '未选择家庭',
                    message: '请先在「我的」中选择家庭',
                  )
                : _buildBody(context, currentHouse.id),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context, String houseId) {
    final itemProvider = context.read<ItemProvider>();
    // v1.13.12 第 7 项：家庭变化 → 整套本机态（手动条目/勾选/模式）重载。
    if (_scopeHouse != houseId) {
      _scopeHouse = houseId;
      _scopeLoaded = false;
      _loadScope(houseId);
    }
    if (!_scopeLoaded) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_lowStockHouseId != houseId) {
      _lowStockHouseId = houseId;
      _lowStockFuture = null;
    }
    _lowStockFuture ??= _loadLowStock(itemProvider, houseId);

    return FutureBuilder<List<Item>>(
      future: _lowStockFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return ErrorStateView(
            message: '未能加载低库存物品',
            detail: snapshot.error.toString(),
            onRetry: () => setState(() {
              _lowStockFuture = null;
            }),
          );
        }
        // v1.13.12 第 7 项：勾选后不再永久过滤——条目保留并显示勾选时间戳，
        // 避免「勾了就在清单里再也找不到」（只记模式）或误勾无法回退。
        final items = snapshot.data ?? const <Item>[];
        if (items.isEmpty && _manualItems.isEmpty) {
          return const EmptyStateView(
            icon: Icons.shopping_cart_outlined,
            motif: BrandMotifVariant.jarCheck,
            title: '清单是空的',
            message: '没有低库存物品待购；点右上角 + 可手动添加',
          );
        }

        // 按分类分组（Item.category 直存，无需查表）
        final groups = <String, List<Item>>{};
        for (final item in items) {
          groups.putIfAbsent(item.category ?? '未分类', () => []).add(item);
        }
        final sortedKeys = groups.keys.toList()..sort();

        return ListView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          children: [
            for (final key in sortedKeys) ...[
              // v1.9.4 I7：统一小节标题（first:true 保持 bottom-only，组间距仍由下方 SizedBox 提供）
              AppSectionTitle(key, first: true),
              Card(
                child: Column(
                  children: [
                    for (final item in groups[key]!) _buildItemRow(item),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            if (_manualItems.isNotEmpty) ...[
              AppSectionTitle('手动添加', first: true),
              Card(
                child: Column(
                  children: [
                    for (final entry in _manualItems)
                      _buildManualRow(entry),
                  ],
                ),
              ),
            ],
            if (items.isNotEmpty || _manualItems.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                _restockMode ? '勾选后按「待购数」直接入库' : '只记不入库：勾选仅做标记',
                textAlign: TextAlign.center,
                style: AppText.bodySmall(context).copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            // v1.7.26 P2-8（D-4=B）：已勾选条目的恢复入口，避免永久隐藏找不回
            if (_checkedOnly.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              OutlinedButton.icon(
                icon: const Icon(Icons.restore_outlined, size: AppIconSize.sm),
                label: Text('查看/恢复已勾选（${_checkedOnly.length}）'),
                onPressed: () => _showCheckedOnlySheet(context),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _buildItemRow(Item item) {
    final threshold = _thresholds[item.id] ?? 0;
    final buyCount = _buyCountFor(item, threshold);
    return ListTile(
      // v1.11.8 R3：Checkbox 无 semanticsLabel 参数——改外层 Semantics(label) 包裹，
      // 读屏读得出「入库/只记」后果（原来只有勾选态，读屏不知道勾了会发生什么）。
      leading: Semantics(
        label: _restockMode
            ? '${item.name}：勾选后入库'
            : '${item.name}：勾选后只记（不入库）',
        child: Checkbox(
          // v1.8.2 B6：接真实勾选态（只记标记 + 本次会话乐观置位）
          value: _pendingChecked.contains(item.id) ||
              _checkedOnly.contains(item.id),
          onChanged: (value) {
            if (_pendingChecked.contains(item.id)) return; // 进行中防重复提交
            if (value != true) {
              // v1.13.12 第 7 项：勾选态可原地取消（恢复待购），不必再进恢复面板
              if (_checkedOnly.contains(item.id)) _uncheckOnly(item.id);
              return;
            }
            if (_restockMode) {
              setState(() => _pendingChecked.add(item.id));
              _checkItem(item, threshold);
            } else {
              _checkItemOnly(item);
            }
          },
        ),
      ),
      title: Text(
        item.name,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        _checkedOnly.contains(item.id)
            ? '现有 ${item.quantity}${item.unit} · 阈值 $threshold · 已勾选 ${_fmtClock(_checkedAt[item.id])}'
            : '现有 ${item.quantity}${item.unit} · 阈值 $threshold',
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: '减少数量',
            icon: const Icon(Icons.remove_circle_outline, size: AppIconSize.md),
            onPressed: () {
              setState(() {
                final cur = _buyCountFor(item, threshold);
                _buyCounts[item.id] = cur > 1 ? cur - 1 : 1;
              });
            },
          ),
          SizedBox(
            width: 28,
            child: Center(child: Text('$buyCount', style: AppText.titleMedium(context))),
          ),
          IconButton(
            tooltip: '增加数量',
            icon: const Icon(Icons.add_circle_outline, size: AppIconSize.md),
            onPressed: () {
              setState(() {
                _buyCounts[item.id] = buyCount + 1;
              });
            },
          ),
        ],
      ),
    );
  }

  Widget _buildManualRow(Map<String, dynamic> entry) {
    final name = (entry['name'] ?? '').toString();
    final qty = entry['qty'] ?? 1;
    final checked = entry['checked'] == true;
    final ts = entry['checkedAt'];
    return ListTile(
      leading: Icon(
        checked ? Icons.check_circle_outline : Icons.label_outline,
        size: AppIconSize.md,
      ),
      title: Text(name),
      // v1.13.12 第 7 项：勾选不再直接删除条目，保留勾选时间戳与恢复入口
      subtitle: Text(checked
          ? '待购 ×$qty · 已勾选 ${_fmtClock(ts is int ? ts : int.tryParse('$ts'))}'
          : '待购 ×$qty'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: Icon(checked ? Icons.undo_outlined : Icons.check_outlined),
            tooltip: checked ? '恢复待购' : '买到了（保留条目）',
            onPressed: () async {
              setState(() {
                entry['checked'] = !checked;
                entry['checkedAt'] =
                    checked ? null : DateTime.now().millisecondsSinceEpoch;
              });
              await _persistManual();
            },
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: '删除条目',
            onPressed: () async {
              setState(() => _manualItems.remove(entry));
              await _persistManual();
            },
          ),
        ],
      ),
    );
  }

  /// 特殊空间 id（待整理/垃圾桶/回收站）：其中的物品不入清单。
  Set<String> _specialSpaceIds(BuildContext context) {
    try {
      return context
          .read<SpaceProvider>()
          .spaces
          .where((s) => ShoppingScope.specialSpaceTypes.contains(s.type))
          .map((s) => s.id)
          .toSet();
    } catch (_) {
      return const <String>{};
    }
  }

  String _fmtClock(int? ms) {
    if (ms == null) return '--:--';
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  /// v1.13.12 第 7 项（F5）：低库存来源改为全量集合 `allItems` 并排除特殊空间。
  /// 旧实现取的是首页过滤后的 `items`（缺项、含垃圾桶/待整理物品）。
  Future<List<Item>> _loadLowStock(
      ItemProvider itemProvider, String houseId) async {
    final specialIds = _specialSpaceIds(context);
    // 候选口径与首页待购角标 / 低库存页同源（ItemProvider.getLowStockItems）：
    // 全量集合 + 排除特殊空间 + 阈值判定。
    final candidates = await itemProvider.getLowStockItems(
      houseId,
      excludedSpaceIds: specialIds,
    );
    final thresholds = <String, int>{};
    for (final item in candidates) {
      final attrs = await itemProvider.getItemAttributes(item.id);
      final thresholdStr = attrs['_low_stock_threshold'];
      if (thresholdStr != null && thresholdStr.isNotEmpty) {
        final threshold = int.tryParse(thresholdStr);
        if (threshold != null) thresholds[item.id] = threshold;
      }
    }
    _thresholds
      ..clear()
      ..addAll(thresholds);
    // 勾选态不再过滤条目：保留行 + 勾选时间戳（角标另按未勾选计数）。
    return candidates;
  }
}
