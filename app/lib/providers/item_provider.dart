import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:intl/intl.dart';
import '../api/api_client.dart';
import '../api/items_api.dart';
import '../api/meta_api.dart';
import '../api/spaces_api.dart';
import '../models/models.dart';
import '../domain/expiry_filter.dart';
import '../utils/prefs_namespace.dart';

class ItemProvider extends ChangeNotifier {
  final ApiClient _api;
  late final ItemsApi _itemsApi;
  late final SpacesApi _spacesApi;
  late final MetaApi _metaApi;
  List<Item> _items = [];
  List<Item> _filteredItems = [];
  String _searchQuery = '';
  String? _selectedCategory;
  String? _selectedTag;
  String _sortBy = 'createdAt';
  bool _sortAscending = false;
  String? _currentSpaceId; // 当前显示的空间ID
  List<String>? _specialSpaceIds; // 特殊空间ID列表（回收站、垃圾桶等）
  Map<String, Map<String, String>> _itemAttributes = {}; // 物品扩展属性缓存
  String? _attributesHouseId; // _itemAttributes 归属家庭（v1.9.11 P1-a3）
  Map<String, String> _spaceNames = {}; // 空间名称缓存
  // v1.13.7 第 8 项：家庭切换代次保护——每次 loadItems 递增，await 后仅最新代次可写状态
  int _generation = 0;
  String? _loadedHouseId;
  // v1.13.14 第 4 项：写后增量同步游标——本地缓存里最大的 updated_at（UTC）。
  // 同家庭再次 loadItems 时只拉「游标之后」的变更 + 删除墓碑，不再全量重载。
  DateTime? _syncCursor;
  String? _syncHouseId;
  int get loadGeneration => _generation;
  String? get loadedHouseId => _loadedHouseId;

  /// v1.13.12 第 11 项：`itemsApi` 可注入（单测用假实现断言改量 source 传参），
  /// 生产路径不传时行为不变。
  ItemProvider(this._api, {ItemsApi? itemsApi}) {
    _itemsApi = itemsApi ?? ItemsApi(_api);
    _spacesApi = SpacesApi(_api);
    _metaApi = MetaApi(_api);
  }

  List<Item> get items => _filteredItems;
  List<Item> get allItems => _items;
  /// v1.13.14 第 1 项：统计/低库存/待购/断舍离/今日价格卡一律按全量物品统计，
  /// 不再受首页搜索词/筛选影响；首页列表多选/全选仍读 [items]（筛选后）。
  List<Item> get allItemsSnapshot => List<Item>.unmodifiable(_items);
  String get searchQuery => _searchQuery;
  String? get selectedCategory => _selectedCategory;
  String? get selectedTag => _selectedTag;
  List<String>? get specialSpaceIds => _specialSpaceIds;

  Future<void> loadItems(String houseId) async {
    // v1.13.7 第 8 项：代次保护——A→B→C 快速切家且 A 的响应最后返回时，A 不得覆盖 C 的数据
    final gen = ++_generation;
    // v1.13.14 第 4 项：同家庭且已有游标 → 增量（只拉游标之后的变更 + 删除墓碑）；
    // 首次加载 / 切家 / 增量失败一律回落全量，行为与旧版一致。
    final canIncremental = _loadedHouseId == houseId &&
        _syncHouseId == houseId &&
        _syncCursor != null &&
        _items.isNotEmpty;
    _loadedHouseId = houseId;
    if (canIncremental && await _loadIncremental(houseId, gen)) {
      if (_stale(gen, houseId)) return;
      _applyFilters();
      return;
    }
    _syncCursor = null;
    _syncHouseId = null;
    final items = await _itemsApi.list(houseId: houseId);
    if (gen != _generation || houseId != _loadedHouseId) return;
    _items = items;
    _rememberCursor(houseId, items);

    // 自动修复旧数据：categoryId 为 null 但 category 有值时，补全 categoryId
    await _fixMissingCategoryIds(houseId, gen);
    if (gen != _generation || houseId != _loadedHouseId) return;

    // 加载所有物品的扩展属性
    await _loadItemAttributes(houseId, gen);
    if (gen != _generation || houseId != _loadedHouseId) return;

    _applyFilters();
  }

  /// v1.13.14 第 4 项：记住同步游标——取本次结果里最大的 updated_at（UTC）。
  void _rememberCursor(String houseId, List<Item> items) {
    DateTime? maxTs;
    for (final it in items) {
      if (maxTs == null || it.updatedAt.isAfter(maxTs)) maxTs = it.updatedAt;
    }
    _syncHouseId = houseId;
    _syncCursor = maxTs;
  }

  /// v1.13.14 第 4 项：增量拉取——只取游标之后的变更行 + 物理删除墓碑，本地合并。
  /// 回看 2 秒重叠窗口，避免同秒写入（naive UTC 秒级）被游标漏掉；重复返回的行按 id 覆盖。
  /// 返回 false 表示增量不可用/失败，由调用方回落全量。
  Future<bool> _loadIncremental(String houseId, int gen) async {
    final cursor = _syncCursor;
    if (cursor == null) return false;
    try {
      final since =
          cursor.subtract(const Duration(seconds: 2)).toUtc().toIso8601String();
      final changed =
          await _itemsApi.list(houseId: houseId, updatedSince: since);
      final removed =
          (await _itemsApi.changes(houseId: houseId, since: since)).toSet();
      if (_stale(gen, houseId)) return true; // 已切家：丢弃本次结果
      final byId = {for (final it in changed) it.id: it};
      final merged = <Item>[];
      for (final it in _items) {
        if (removed.contains(it.id)) continue;
        merged.add(byId.remove(it.id) ?? it);
      }
      merged.addAll(byId.values);
      _items = merged;
      _rememberCursor(houseId, merged);
      // 属性仍整包拉一次（远小于物品列表），保持详情页属性缓存新鲜
      await _loadItemAttributes(houseId, gen);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// v1.13.10 第 4 项（H-8 残留）：内部写入点也要过代次+家庭双复核。
  /// 这两个方法由 loadItems 调用，但自身也含 await——旧家庭响应回来时
  /// 新家庭的 _items / _itemAttributes 已经被写入，必须丢弃旧结果。
  bool _stale(int gen, String houseId) =>
      gen != _generation || houseId != _loadedHouseId;

  /// 修复旧数据中 categoryId 为 null 的情况。
  /// 历史迁移逻辑：成功跑过一次（无论是否需要修复）后按家庭持久化标记，
  /// 之后 loadItems 直接跳过，避免每次刷新都全库扫描。
  Future<void> _fixMissingCategoryIds(String houseId, int gen) async {
    final prefs = await NamespacedPrefs.getInstance();
    if (_stale(gen, houseId)) return;
    const flagPrefix = 'category_fix_done_';
    if (prefs.getBool('$flagPrefix$houseId') ?? false) return;

    final itemsNeedFix = _items.where((item) =>
        (item.categoryId == null || item.categoryId!.isEmpty) &&
        item.category != null &&
        item.category!.isNotEmpty,
    ).toList();

    if (itemsNeedFix.isEmpty) {
      // 没有需要修复的数据也算验证通过，同样落标记
      await prefs.setBool('$flagPrefix$houseId', true);
      return;
    }

    // 获取当前家庭的所有分类（服务端全局共享）
    final categories = await _metaApi.listCategories();
    if (_stale(gen, houseId)) return;

    final categoryNameToId = <String, String>{};
    for (final cat in categories) {
      categoryNameToId[cat.name] = cat.id;
    }

    // v1.13.10 第 12 项：一次批量提交替代逐条 PUT（200 件待修 → 1 次 HTTP，单事务）
    final fixes = <Map<String, String>>[];
    for (final item in itemsNeedFix) {
      final matchedId = categoryNameToId[item.category!];
      if (matchedId != null) {
        fixes.add({'item_id': item.id, 'category_id': matchedId});
      }
    }
    if (fixes.isEmpty) {
      // 没有可匹配的分类也算验证通过，同样落标记（与原逐条逻辑一致）
      await prefs.setBool('$flagPrefix$houseId', true);
      return;
    }
    try {
      await _itemsApi.fixMissingCategories(fixes);
    } catch (_) {
      // 批量失败不落标记，下次刷新继续重试
      return;
    }
    if (_stale(gen, houseId)) return;
    final fixedById = {
      for (final f in fixes) f['item_id']!: f['category_id']!,
    };
    for (var i = 0; i < _items.length; i++) {
      final cid = fixedById[_items[i].id];
      if (cid != null) {
        _items[i] = _items[i].copyWith(categoryId: cid);
      }
    }
    await prefs.setBool('$flagPrefix$houseId', true);
  }

  // 加载物品扩展属性：一次批量请求带回整个家庭的属性（替代旧的逐物品 N+1 请求）
  Future<void> _loadItemAttributes(String houseId, int gen) async {
    try {
      final attrs = await _itemsApi.listAllAttributes(houseId: houseId);
      if (_stale(gen, houseId)) return; // 旧家庭的属性响应整份丢弃
      final map = <String, Map<String, String>>{};
      for (final attr in attrs) {
        if (attr.itemId.isEmpty) continue;
        final value = attr.value ?? '';
        // 与旧行为一致：只记录有值且整体非空的物品
        (map[attr.itemId] ??= {})[attr.attributeId] = value;
      }
      map.removeWhere((_, v) => v.isEmpty);
      _itemAttributes = map;
      _attributesHouseId = houseId;
    } catch (_) {
      // 旧家庭的失败也不能清掉新家庭已写入的缓存
      if (_stale(gen, houseId)) return;
      // 批量加载失败不阻塞列表展示；详情页仍会按需拉取
      _itemAttributes = {};
      _attributesHouseId = null;
    }
  }

  // 设置空间名称缓存（由外部调用）
  void setSpaceNames(Map<String, String> names) {
    _spaceNames = names;
    _applyFilters();
  }

  void _applyFilters() {
    _filteredItems = _items.where((item) {
      final matchesSearch = _matchesSearchQuery(item);
      final matchesCategory =
          _selectedCategory == null || item.category == _selectedCategory;
      final matchesTag = _selectedTag == null || _hasTag(item.tags, _selectedTag!);

      // 空间筛选逻辑
      bool matchesSpace = true;
      if (_currentSpaceId == null) {
        // 首页：排除回收站和垃圾桶的物品
        final isSpecialSpace = _specialSpaceIds != null && _specialSpaceIds!.contains(item.spaceId);
        matchesSpace = !isSpecialSpace;
      } else {
        // 特定空间：只显示该空间的物品
        matchesSpace = item.spaceId == _currentSpaceId;
      }

      return matchesSearch && matchesCategory && matchesTag && matchesSpace;
    }).toList();

    _filteredItems.sort((a, b) {
      int result;
      switch (_sortBy) {
        case 'name':
          result = a.name.compareTo(b.name);
          break;
        case 'expireDate':
          final aHasExpireDate = a.expireDate != null;
          final bHasExpireDate = b.expireDate != null;

          if (!aHasExpireDate && !bHasExpireDate) {
            result = 0;
          } else if (!aHasExpireDate) {
            result = 1;
          } else if (!bHasExpireDate) {
            result = -1;
          } else {
            result = a.expireDate!.compareTo(b.expireDate!);
          }
          break;
        case 'updatedAt':
          result = a.updatedAt.compareTo(b.updatedAt);
          break;
        case 'price':
          final aPrice = (a.price ?? 0) * a.quantity;
          final bPrice = (b.price ?? 0) * b.quantity;
          result = aPrice.compareTo(bPrice);
          break;
        case 'createdAt':
        default:
          result = a.createdAt.compareTo(b.createdAt);
          break;
      }
      return _sortAscending ? result : -result;
    });

    notifyListeners();
  }

  bool _hasTag(String? tags, String tagName) {
    if (tags == null || tags.isEmpty) return false;
    // v1.15.0 S4：改按逗号拆分精确匹配（v1.14.0 F5 的 .contains 是子串匹配，
    // 「菜」会把「菜单」误判为携带「菜」；服务端 delete_tag 已按同口径精确清洗）。
    return tags
        .split(',')
        .map((t) => t.trim())
        .any((t) => t == tagName);
  }

  /// 多字段搜索匹配
  bool _matchesSearchQuery(Item item) {
    if (_searchQuery.isEmpty) return true;

    final query = _searchQuery.toLowerCase();

    // 1. 搜索名称
    if (item.name.toLowerCase().contains(query)) return true;

    // 2. 搜索分类
    if (item.category != null && item.category!.toLowerCase().contains(query)) return true;

    // 3. 搜索标签
    if (item.tags != null && item.tags!.toLowerCase().contains(query)) return true;

    // 4. 搜索备注
    if (item.note != null && item.note!.toLowerCase().contains(query)) return true;

    // 5. 搜索位置（空间名称）
    final spaceName = _spaceNames[item.spaceId];
    if (spaceName != null && spaceName.toLowerCase().contains(query)) return true;

    // 6. 搜索日期（生产日期、过期日期）
    final dateFormat = DateFormat('yyyy-MM-dd');
    if (item.productionDate != null) {
      final dateStr = dateFormat.format(item.productionDate!);
      if (dateStr.contains(query)) return true;
    }
    if (item.expireDate != null) {
      final dateStr = dateFormat.format(item.expireDate!);
      if (dateStr.contains(query)) return true;
    }

    // 7. 搜索扩展属性（品牌、厂商、规格、颜色、条形码等）
    final attrs = _itemAttributes[item.id];
    if (attrs != null) {
      for (final value in attrs.values) {
        if (value.toLowerCase().contains(query)) return true;
      }
    }

    return false;
  }

  void setSearchQuery(String query) {
    _searchQuery = query;
    _applyFilters();
  }

  void setSelectedCategory(String? category) {
    _selectedCategory = category;
    _applyFilters();
  }

  void setSelectedTag(String? tag) {
    _selectedTag = tag;
    _applyFilters();
  }

  void setSortBy(String sortBy, {bool? ascending}) {
    _sortBy = sortBy;
    if (ascending != null) {
      _sortAscending = ascending;
    }
    _applyFilters();
  }

  // 设置当前空间ID
  void setCurrentSpaceId(String? spaceId) {
    _currentSpaceId = spaceId;
    _applyFilters();
  }

  // 设置特殊空间ID列表
  void setSpecialSpaceIds(List<String> spaceIds) {
    _specialSpaceIds = spaceIds;
    _applyFilters();
  }

  /// v1.15.0 A3（G12）：切换服务器档案时清掉旧服务器的物品缓存（含增量游标）。
  /// 游标跨服务器无意义，必须一并归零，否则下次加载会走增量拿到错位数据。
  void resetForServerSwitch() {
    _generation++;
    _loadedHouseId = null;
    _syncCursor = null;
    _syncHouseId = null;
    _items = [];
    _filteredItems = [];
    _itemAttributes = {};
    _attributesHouseId = null;
    _spaceNames = {};
    _searchQuery = '';
    _selectedCategory = null;
    _selectedTag = null;
    _currentSpaceId = null;
    _specialSpaceIds = null;
    notifyListeners();
  }

  Future<String> addItem({
    required String houseId,
    required String spaceId,
    required String name,
    int quantity = 1,
    String? unit,
    DateTime? productionDate,
    int? shelfLife,
    DateTime? expireDate,
    double? price,
    String? category,
    String? categoryId,
    String? subcategoryId,
    List<String>? tags,
    String? imagePath,
    String? note,
    Map<String, String>? customAttributes,
    String? expireDateSource,
    String? trackingMode,
  }) async {
    final now = DateTime.now();
    final id = const Uuid().v4();

    debugPrint('[addItem] subcategoryId: $subcategoryId, categoryId: $categoryId');

    DateTime? finalExpireDate = expireDate;

    if (finalExpireDate == null && productionDate != null && shelfLife != null) {
      finalExpireDate = productionDate.add(Duration(days: shelfLife));
    }

    final newItem = Item(
      id: id,
      houseId: houseId,
      spaceId: spaceId,
      name: name,
      quantity: quantity,
      unit: unit ?? '件',
      price: price,
      productionDate: productionDate,
      shelfLife: shelfLife,
      expireDate: finalExpireDate,
      category: category,
      categoryId: categoryId,
      subcategoryId: subcategoryId,
      tags: tags?.join(','),
      imagePath: imagePath,
      note: note,
      trackingMode: trackingMode ?? 'qty',
      customAttributes: expireDateSource,
      creatorId: 'user',
      modifierId: 'user',
      createdAt: now,
      updatedAt: now,
    );
    await _itemsApi.create(newItem);

    if (customAttributes != null && customAttributes.isNotEmpty) {
      final attrs = customAttributes.entries
          .where((e) => e.value.isNotEmpty)
          .map((e) => ItemAttribute(
                itemId: id,
                attributeId: e.key,
                value: e.value,
              ))
          .toList();
      if (attrs.isNotEmpty) {
        await _itemsApi.replaceAttributes(id, attrs);
      }
    }

    await loadItems(houseId);
    return id;
  }

  Future<void> updateItem(Item item, {Map<String, String>? customAttributes, DateTime? expireDate, String? subcategoryId, String? expireDateSource, String? trackingMode}) async {
    DateTime? finalExpireDate = expireDate ?? item.expireDate;

    debugPrint('[updateItem] subcategoryId param: $subcategoryId, item.subcategoryId: ${item.subcategoryId}');
    debugPrint('[updateItem] item.categoryId: ${item.categoryId}');

    final updated = item.copyWith(
      subcategoryId: subcategoryId ?? item.subcategoryId,
      expireDate: finalExpireDate,
      customAttributes: expireDateSource ?? item.customAttributes,
      trackingMode: trackingMode ?? item.trackingMode,
      modifierId: 'user',
      updatedAt: DateTime.now(),
    );
    // v1.13.8 第 1 项：CAS 基准与请求体 updatedAt 解耦——优先取 provider 缓存中现存的
    // updatedAt，避免调用方误传 DateTime.now() 造成普通编辑必 409。
    String? expectedUpdatedAt;
    for (final existing in _items) {
      if (existing.id == item.id) {
        expectedUpdatedAt = existing.updatedAt.toIso8601String();
        break;
      }
    }
    if (expectedUpdatedAt == null) {
      debugPrint('[updateItem] 缓存未命中 ${item.id}，回退入参 updatedAt 作为 CAS 基准');
      expectedUpdatedAt = item.updatedAt.toIso8601String();
    }
    // v1.13.7 第 7 项：普通编辑统一 CAS（expected_updated_at=物品原 updatedAt），409 抛类型化冲突异常
    // 闭包内无法沿用空安全提升，先落成非空局部变量
    final String casBase = expectedUpdatedAt;
    final saved = await _casGuard(
      () => _itemsApi.updateCas(item.id, updated, casBase),
    );

    if (customAttributes != null) {
      // v1.13.0 C 批 P1-1：服务端改 merge-upsert，空值=删键，故不在此过滤空串
      // （旧「整表替换」时代的过滤已失效，过滤会导致服务端保留而非删除，§四.1）。
      final attrs = customAttributes.entries
          .map((e) => ItemAttribute(
                itemId: item.id,
                attributeId: e.key,
                value: e.value,
              ))
          .toList();
      // v1.13.13 第 1 项：属性写带 CAS，基准取刚才保存返回的新 updatedAt（缓存尚未刷新）
      await _casGuard(
        () => _itemsApi.replaceAttributes(
          item.id,
          attrs,
          expectedUpdatedAt: saved.updatedAt.toIso8601String(),
        ),
      );
    }

    await loadItems(item.houseId);
  }

  /// v1.13.8 第 7 项：同步读 loadItems 时批量带回的 _itemAttributes 缓存，
  /// 供列表卡片 build 阶段零网络读取；未命中返回空 map。
  Map<String, String> attributesOf(String itemId) =>
      _itemAttributes[itemId] ?? const <String, String>{};

  Future<Map<String, String>> getItemAttributes(String itemId) async {
    try {
      final attrs = await _itemsApi.listAttributes(itemId);
      return {for (var row in attrs) row.attributeId: row.value ?? ''};
    } on ApiException {
      rethrow;
    } catch (_) {
      return {};
    }
  }

  /// 数量变更流水（新→旧，最多 [limit] 条）；失败返回空列表，不阻塞详情页。
  Future<List<QuantityLog>> getQuantityLogs(String itemId,
      {int limit = 20}) async {
    try {
      return await _itemsApi.quantityLogs(itemId, limit: limit);
    } catch (_) {
      return [];
    }
  }

  /// v1.12.0 D2：整表替换动态属性（调用方须先读完整 map 再改），并同步缓存。
  ///
  /// v1.13.0 C 批 P1-1：服务端由「整表替换」改为 merge-upsert，`value == ""` = 删键，
  /// 因此这里必须传全量（含空值），不再过滤空串——过滤会让删键请求根本发不出去，
  /// 而服务端「不发键」语义已改为保留（§四.1）。
  Future<void> replaceItemAttributes(String itemId, Map<String, String> attrs) async {
    final rows = attrs.entries
        .map((e) => ItemAttribute(itemId: itemId, attributeId: e.key, value: e.value))
        .toList();
    await _casGuard(
      () => _itemsApi.replaceAttributes(
        itemId,
        rows,
        expectedUpdatedAt: _cachedUpdatedAt(itemId),
      ),
    );
    _itemAttributes[itemId] = Map<String, String>.from(attrs);
    await _refreshItemVersion(itemId);
    notifyListeners();
  }

  Future<void> setItemAttributeValue(String itemId, String attributeId, String value) async {
    final existing = await _itemsApi.listAttributes(itemId);
    final newAttrs = existing
        .where((a) => a.attributeId != attributeId)
        .toList();
    newAttrs.add(ItemAttribute(
      itemId: itemId,
      attributeId: attributeId,
      value: value,
    ));
    await _casGuard(
      () => _itemsApi.replaceAttributes(
        itemId,
        newAttrs,
        expectedUpdatedAt: _cachedUpdatedAt(itemId),
      ),
    );
    // 更新缓存
    _itemAttributes.putIfAbsent(itemId, () => {});
    _itemAttributes[itemId]![attributeId] = value;
    await _refreshItemVersion(itemId);
    notifyListeners();
  }

  /// v1.13.12 第 7 项（F5）：低库存候选（全量集合 + 排除特殊空间）。
  ///
  /// 旧实现取的是首页过滤后的 `items`（含特殊空间、且依赖首页筛选），
  /// 购物清单与低库存页角标因此对不上；这里统一走 `_items` 全量集合，
  /// 由调用方传入 `excludedSpaceIds`（待整理/垃圾桶/回收站）。
  ///
  /// v1.9.11 P1-a3：优先读 loadItems 时一次批量带回的 `_itemAttributes` 缓存，
  /// 避免逐件发 listAttributes 请求（N+1）；缓存不可用时才逐件回退。
  Future<List<Item>> getLowStockItems(
    String houseId, {
    Set<String> excludedSpaceIds = const <String>{},
  }) async {
    final useCache = _itemAttributes.isNotEmpty && _attributesHouseId == houseId;
    final source = _items.where((i) => i.houseId == houseId).toList();
    final out = <Item>[];
    for (final item in source) {
      if (excludedSpaceIds.contains(item.spaceId)) continue;
      final Map<String, String> attrs = useCache
          ? (_itemAttributes[item.id] ?? const <String, String>{})
          : await getItemAttributes(item.id);
      final thresholdStr = attrs['_low_stock_threshold'];
      if (thresholdStr == null || thresholdStr.isEmpty) continue;
      final threshold = int.tryParse(thresholdStr);
      if (threshold != null && item.quantity <= threshold) {
        out.add(item);
      }
    }
    return out;
  }

  Future<int> getLowStockItemsCount(
    String houseId, {
    Set<String> excludedSpaceIds = const <String>{},
  }) async {
    final items = await getLowStockItems(
      houseId,
      excludedSpaceIds: excludedSpaceIds,
    );
    return items.length;
  }

  /// 数量变更后增量替换单个物品（v1.9.11 P1-a1）。
  ///
  /// 服务端 [ItemsApi.changeQuantity] 已返回更新后的 Item（含减至 0 移入
  /// trash 后的新 spaceId），直接替换命中项再重跑过滤即可，省掉一次全量
  /// list + 属性批量请求。命中项不存在（物品已离开当前家庭列表）时回退
  /// 全量刷新兜底。_applyFilters 内部已 notifyListeners，此处不再重复通知。
  Future<void> _patchItem(Item updated) async {
    final index = _items.indexWhere((i) => i.id == updated.id);
    if (index < 0) {
      await loadItems(updated.houseId);
      return;
    }
    _items[index] = updated;
    _applyFilters();
  }

  /// v1.13.13 第 1 项：CAS 基准统一取 provider 缓存（与 updateItem 同口径），
  /// 缓存未命中才由调用方回退入参 updatedAt。
  String? _cachedUpdatedAt(String id) {
    for (final existing in _items) {
      if (existing.id == id) return existing.updatedAt.toIso8601String();
    }
    return null;
  }

  /// v1.13.13 第 1 项：写端点 409 统一映射为 ItemConflictException（仅 CAS 冲突文案；
  /// 数据库繁忙等 409 保持普通 ApiException），调用方据此提示并保留草稿。
  Future<T> _casGuard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on ApiException catch (e) {
      if (e.statusCode == 409 &&
          (e.message.contains('已被他人修改') ||
              e.message.contains('已被其他成员修改'))) {
        throw ItemConflictException(e.message);
      }
      rethrow;
    }
  }

  /// v1.13.13 第 1 项：属性写会 bump 服务端 updated_at；本地缓存同步一次，
  /// 否则下一次改量/编辑会拿旧基准误报 409。失败不阻断主流程（下次 loadItems 自愈）。
  Future<void> _refreshItemVersion(String itemId) async {
    try {
      final fresh = await _itemsApi.get(itemId);
      await _patchItem(fresh);
    } catch (_) {
      // 忽略：仅影响后续 CAS 基准，下一次全量加载会刷新
    }
  }

  /// v1.13.12 第 11 项：`source` 透传改量流水来源（默认 manual）。
  Future<void> incrementQuantity(Item item, {String? source}) async {
    final updated = await _casGuard(
      () => _itemsApi.changeQuantity(
        item.id,
        1,
        source: source ?? 'manual',
        expectedUpdatedAt:
            _cachedUpdatedAt(item.id) ?? item.updatedAt.toIso8601String(),
      ),
    );
    await _patchItem(updated);
  }

  /// A 项（v1.7.14）：按任意增量补货（购物清单勾买即入库用）。
  /// 增量必须为正；成功后仅增量替换该物品（v1.9.11 P1-a1）。
  /// v1.13.12 第 11 项：补货默认记 `import`（购物清单勾买入库），调用方可覆盖。
  Future<void> restockItem(Item item, int delta, {String? source}) async {
    if (delta <= 0) return;
    final updated = await _casGuard(
      () => _itemsApi.changeQuantity(
        item.id,
        delta,
        source: source ?? 'import',
        expectedUpdatedAt:
            _cachedUpdatedAt(item.id) ?? item.updatedAt.toIso8601String(),
      ),
    );
    await _patchItem(updated);
  }

  /// v1.13.12 第 11 项：`source` 透传改量流水来源（默认 manual）。
  Future<void> decrementQuantity(Item item, {String? source}) async {
    // 服务端原子增减：减至 0 自动移入垃圾桶并重置为 1，
    // 返回的 Item 已带新 spaceId，_patchItem 后由 _applyFilters 过滤出当前视图。
    final updated = await _casGuard(
      () => _itemsApi.changeQuantity(
        item.id,
        -1,
        source: source ?? 'manual',
        expectedUpdatedAt:
            _cachedUpdatedAt(item.id) ?? item.updatedAt.toIso8601String(),
      ),
    );
    await _patchItem(updated);
  }

  Future<void> moveToTrash(Item item) async {
    final spaces = await _spacesApi.list(houseId: item.houseId);
    Space? trashSpace;
    for (final s in spaces) {
      if (s.type == 'trash') {
        trashSpace = s;
        break;
      }
    }

    if (trashSpace != null) {
      final moved = await _itemsApi.move(item.id, trashSpace.id);
      if (item.quantity > 1) {
        // v1.13.13 第 1 项：move 已 bump updated_at，改量基准取 move 返回的新值
        await _casGuard(
          () => _itemsApi.changeQuantity(
            item.id,
            -(item.quantity - 1),
            source: 'manual',
            expectedUpdatedAt: moved.updatedAt.toIso8601String(),
          ),
        );
      }
      await loadItems(item.houseId);
    }
  }

  Future<void> permanentDeleteItem(Item item) async {
    await _casGuard(
      () => _itemsApi.delete(
        item.id,
        permanent: true,
        expectedUpdatedAt:
            _cachedUpdatedAt(item.id) ?? item.updatedAt.toIso8601String(),
      ),
    );
    await loadItems(item.houseId);
  }

  Future<void> deleteItem(Item item) async {
    // 服务端 DELETE 默认软删（移入回收站）
    await _casGuard(
      () => _itemsApi.delete(
        item.id,
        expectedUpdatedAt:
            _cachedUpdatedAt(item.id) ?? item.updatedAt.toIso8601String(),
      ),
    );
    await loadItems(item.houseId);
  }

  /// 批量删除（软删或彻底删除）。
  /// 性能关键：循环内只发删除请求，最后统一 loadItems 一次。
  /// 单个 deleteItem 每次都会 loadItems，而一次 loadItems = 全量列表 +
  /// 逐个拉取家庭内每个物品的扩展属性（约 M+2 个请求）；批量删 N 个物品
  /// 若逐个刷新就是 N×(M+2) 个串行请求，N 大时明显卡顿。
  /// [onProgress] 每完成一个调用一次 (已完成数, 总数)，用于 UI 进度反馈。
  /// [shouldContinue] 每个物品处理前检查一次，返回 false 时提前终止
  /// （已完成的不回滚），用于批量进度条的「取消」。
  /// 返回 (成功数, 失败数)。
  Future<(int, int)> deleteItems(
    List<Item> items, {
    bool permanent = false,
    void Function(int done, int total)? onProgress,
    bool Function()? shouldContinue,
  }) async {
    var ok = 0;
    var failed = 0;
    for (final item in items) {
      if (shouldContinue?.call() == false) break;
      try {
        await _itemsApi.delete(item.id, permanent: permanent);
        ok++;
      } catch (_) {
        failed++;
      }
      onProgress?.call(ok + failed, items.length);
    }
    if (items.isNotEmpty) {
      await loadItems(items.first.houseId);
    }
    return (ok, failed);
  }

  /// 批量移动到指定空间（如移至回收站）。同 [deleteItems]：最后只刷新一次。
  /// [onProgress] 每完成一个调用一次 (已完成数, 总数)。
  /// [shouldContinue] 每个物品处理前检查一次，返回 false 时提前终止。
  /// 返回 (成功数, 失败数)。
  Future<(int, int)> moveItems(
    List<Item> items,
    String targetSpaceId, {
    void Function(int done, int total)? onProgress,
    bool Function()? shouldContinue,
  }) async {
    var ok = 0;
    var failed = 0;
    for (final item in items) {
      if (shouldContinue?.call() == false) break;
      try {
        await _itemsApi.move(item.id, targetSpaceId);
        ok++;
      } catch (_) {
        failed++;
      }
      onProgress?.call(ok + failed, items.length);
    }
    if (items.isNotEmpty) {
      await loadItems(items.first.houseId);
    }
    return (ok, failed);
  }

  Future<void> restoreItem(Item item, String targetSpaceId) async {
    await _itemsApi.move(item.id, targetSpaceId);
    await loadItems(item.houseId);
  }

  Future<void> moveItem(Item item, String targetSpaceId, {String? targetHouseId}) async {
    // 服务端 move 会同步更新 house_id
    await _itemsApi.move(item.id, targetSpaceId);
    // v1.8.1 U3：只刷新物品"离开前"的家庭列表。旧实现跨家庭时会再加载目标家庭
    // 列表（替换式），而调用方视图仍停在原家庭 → 原家庭列表被目标家庭的物品
    // 覆盖（表现为"列表清空"）。需要切换视图的调用方（move_actions）自带
    // switchHouse + 显式重载，这里不再代劳。
    await loadItems(item.houseId);
  }

  /// 获取单个物品的最新信息
  Future<Item?> getItemById(String itemId) async {
    try {
      return await _itemsApi.get(itemId);
    } catch (_) {
      return null;
    }
  }

  List<Item> getExpiredItems(String houseId) {
    // U6：与文案 ExpiryInfo 同口径（本地日历日），不再用 24h 时间戳。
    // v1.15.0 A1：判定逻辑收拢到 domain/expiry_filter（单一来源）。
    return expiredItemsInScope(_items, houseId: houseId);
  }

  List<Item> getExpiringItems(String houseId, int days) {
    // U6：日历日口径，diff ∈ [0, days]；「今天过期」也算即将过期。
    // v1.15.0 A1：判定逻辑收拢到 domain/expiry_filter（单一来源）。
    return expiringItemsInScope(_items, houseId: houseId, days: days);
  }
}
