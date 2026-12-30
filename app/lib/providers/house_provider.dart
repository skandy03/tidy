import 'package:flutter/foundation.dart';
import '../api/api_client.dart';
import '../api/family_api.dart';
import '../api/houses_api.dart';
import '../api/meta_api.dart';
import '../models/models.dart';
import '../utils/prefs_namespace.dart';

class HouseProvider extends ChangeNotifier {
  final ApiClient _api;
  late final HousesApi _housesApi;
  late final MetaApi _metaApi;
  House? _currentHouse;
  List<House> _houses = [];
  bool _isInitialized = false;
  bool _isLoading = true;

  /// 最近一次加载失败的原因（null 表示没有错误），供页面显示错误态与重试。
  String? _loadError;

  /// v1.9.2 B/L5：切换家庭成功后的联动钩子（main.dart 注入）——
  /// 显式触发 item/space provider 按新家庭重载，消除消费侧刷新口径不一
  /// 导致的旧家庭数据残留（首页列表/层级树/网格卡）。钩子内自带容错。
  void Function(House house)? onHouseSwitched;

  HouseProvider(this._api) {
    _housesApi = HousesApi(_api);
    _metaApi = MetaApi(_api);
  }

  bool get isLoading => _isLoading;
  String? get loadError => _loadError;

  /// v6 家庭共享：当前家庭的我的角色（viewer 只读 UI 依据，5.4 矩阵）
  String? get myRole => _currentHouse?.myRole;
  // v1.13.8 第 6 项：无家庭/无角色时权限默认 fail-closed
  bool get canEdit => _currentHouse?.canEdit ?? false;
  bool get isOwner => _currentHouse?.isOwner ?? false;

  /// v1.13.9 第 7 项：备份页「从备份恢复」入口门控——屋主，或当前没有任何家庭。
  /// 零家庭用户需能导入备份重建家庭；导出等写侧仍按 [isOwner] 隐藏。
  bool get canRestoreEntry => isOwner || _houses.isEmpty;

  Future<void> init() async {
    _isLoading = true;
    _loadError = null;
    notifyListeners();
    try {
      await _loadHouses();
    } catch (e) {
      // 之前没有 try/catch：异常会让 _isLoading 永远为真，所有以它为条件的
      // 页面就永久转圈。失败时保留已有 _houses，只记录错误。
      // v1.9.0 L3：错误态只给友好文案，原始异常只进日志（9 处 ErrorStateView.detail 消费）
      _loadError = '加载家庭数据失败，请检查网络后重试';
      debugPrint('HouseProvider.init failed: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  House? get currentHouse => _currentHouse;
  List<House> get houses => _houses;
  bool get isInitialized => _isInitialized;

  /// v1.9.3 H2：公开刷新——头像上传/移除成功后调用，重新拉取 /api/houses
  /// 的 member_avatar_files，家庭管理页成员堆叠即时更新（此前从不重拉，
  /// 显示的是旧缓存，上传头像后家庭页头像不变）。
  Future<void> refresh() async {
    try {
      await _loadHouses();
    } catch (_) {
      // 静默：刷新失败保留旧缓存，不影响头像上传主流程
    }
  }

  Future<void> _loadHouses() async {
    _houses = await _housesApi.list();
    // v1.8.4 A 组：应用本地拖动排序（设备级偏好，新家庭无记录 → 追加尾部）
    await _applyLocalHouseOrder();
    // v6 ★ 空列表不再静默自动建家：多账号下被移除成员/未加入成员打开 App
    // 会凭空冒出一个新家庭。空列表 → 保持空，由 UI 空态引导页接手（5.1）。
    if (_houses.isNotEmpty) {
      if (_currentHouse == null) {
        // 优先"上次使用的家庭"（is_default 仅作首次引导，4.3 口径）
        final prefs = await NamespacedPrefs.getInstance();
        final lastId = prefs.getString('lastHouseId');
        _currentHouse = _pickHouse(_houses, lastId);
      } else {
        // v1.9.4 I2：refresh 后按 id 从新列表同步最新 House 对象
        // （头像上传后 member_avatar_files 等字段更新，当前家庭卡吃旧引用会不刷新）
        final id = _currentHouse!.id;
        _currentHouse =
            _houses.firstWhere((h) => h.id == id, orElse: () => _currentHouse!);
      }
      if (_currentHouse != null) {
        await _saveLastHouseId(_currentHouse!.id);
        // v1.13.14 第 5 项：默认分类只在分类字典为空时补一次（此前每次加载无条件补，
        // 串行发 68 个请求，且用户删掉的默认分类/解绑的属性下次打开又长回来）
        await _seedDefaultCategoriesOnce(_currentHouse!.id);
      }
      _isInitialized = true;
      notifyListeners();
    } else {
      _currentHouse = null;
      _isInitialized = true;
      notifyListeners();
    }
  }

  /// v1.9.1：成员自助退出后切换家庭。
  /// 关键：先把 _currentHouse 置 null，_loadHouses 才会按 lastHouseId 重挑；
  /// 直接 refresh 会停留在已退出家庭。有剩余家庭 → 自动切默认/第一个（_pickHouse 回退）；
  /// 零家庭 → _currentHouse=null，由 UI 空态引导页接手（不自动建家）。
  Future<void> leaveHouseAndSwitch(String houseId) async {
    await FamilyApi(_api).leaveHouse(houseId);
    _currentHouse = null;
    await _loadHouses();
    notifyListeners();
  }

  static House _pickHouse(List<House> houses, String? lastId) {
    if (lastId != null && lastId.isNotEmpty) {
      for (final h in houses) {
        if (h.id == lastId) return h;
      }
    }
    return houses.firstWhere((h) => h.isDefault, orElse: () => houses.first);
  }

  Future<void> _saveLastHouseId(String id) async {
    try {
      final prefs = await NamespacedPrefs.getInstance();
      await prefs.setString('lastHouseId', id);
    } catch (_) {}
  }

  /// v1.8.4 A 组：家庭顺序本地持久化（设备级个人视图偏好，不进服务端）。
  /// 已知 id 按 houseOrder 键排序；未记录的家庭（新建/换设备）按服务端顺序追加尾部。
  Future<void> _applyLocalHouseOrder() async {
    try {
      final prefs = await NamespacedPrefs.getInstance();
      final order = prefs.getStringList(_houseOrderKey);
      if (order == null || order.isEmpty) return;
      final positions = <String, int>{
        for (var i = 0; i < order.length; i++) order[i]: i,
      };
      // Dart List.sort 不保证稳定，未知项与已知项分列后再拼接，保持服务端相对顺序。
      final known = _houses.where((h) => positions.containsKey(h.id)).toList()
        ..sort((a, b) => positions[a.id]!.compareTo(positions[b.id]!));
      final unknown = _houses.where((h) => !positions.containsKey(h.id)).toList();
      _houses = [...known, ...unknown];
    } catch (_) {}
  }

  /// v1.8.4 A 组：拖动调整家庭顺序（家庭管理页 ReorderableListView 回调）。
  Future<void> reorderHouses(int oldIndex, int newIndex) async {
    if (newIndex > oldIndex) newIndex -= 1;
    if (oldIndex < 0 || oldIndex >= _houses.length) return;
    if (newIndex < 0 || newIndex > _houses.length || newIndex == oldIndex) return;
    final moved = _houses.removeAt(oldIndex);
    _houses.insert(newIndex, moved);
    notifyListeners();
    try {
      final prefs = await NamespacedPrefs.getInstance();
      await prefs.setStringList(_houseOrderKey, _houses.map((h) => h.id).toList());
    } catch (_) {}
  }

  static const String _houseOrderKey = 'houseOrder';

  static const List<Map<String, String?>> _foodAttributes = [
    {'name': '品牌', 'type': 'text', 'hint': '产品品牌名称', 'options': null, 'required': 'false'},
    {'name': '厂商', 'type': 'text', 'hint': '生产厂商或供应商名称', 'options': null, 'required': 'false'},
    {'name': '规格', 'type': 'text', 'hint': '产品规格型号，如500ml、10片装等', 'options': null, 'required': 'false'},
    {'name': '颜色', 'type': 'text', 'hint': '产品颜色', 'options': null, 'required': 'false'},
    {'name': '储存方式', 'type': 'multi_select', 'hint': '选择适宜的储存条件', 'options': '常温;冷藏;冷冻;阴凉;通风;干燥;遮光;密封', 'required': 'false'},
    {'name': '生产日期', 'type': 'date', 'hint': '产品生产的日期', 'options': null, 'required': 'false'},
    {'name': '保质期', 'type': 'duration', 'hint': '产品保质期', 'options': '天;月;年', 'required': 'false'},
    {'name': '过期日期', 'type': 'date', 'hint': '产品过期的日期，可通过生产日期和保质期自动计算', 'options': null, 'required': 'false'},
    {'name': '开封日期', 'type': 'date', 'hint': '产品开封的日期', 'options': null, 'required': 'false'},
    {'name': '过期提醒', 'type': 'number', 'hint': '过期提前提醒天数', 'options': null, 'required': 'false'},
    {'name': '条形码', 'type': 'text', 'hint': '产品条形码或二维码', 'options': null, 'required': 'false'},
  ];

  static const Map<String, List<Map<String, String?>>> _categoryAttributeConfigs = {
    '食品': _foodAttributes,
    '药品': _foodAttributes,
    '美妆': _foodAttributes,
    '日用品': [
      {'name': '品牌', 'type': 'text', 'hint': '产品品牌名称', 'options': null, 'required': 'false'},
      {'name': '厂商', 'type': 'text', 'hint': '生产厂商或供应商名称', 'options': null, 'required': 'false'},
      {'name': '规格', 'type': 'text', 'hint': '产品规格型号，如10卷装、500ml等', 'options': null, 'required': 'false'},
      {'name': '颜色', 'type': 'text', 'hint': '产品颜色', 'options': null, 'required': 'false'},
      {'name': '条形码', 'type': 'text', 'hint': '产品条形码或二维码', 'options': null, 'required': 'false'},
    ],
    '数码': [
      {'name': '品牌', 'type': 'text', 'hint': '产品品牌名称', 'options': null, 'required': 'false'},
      {'name': '厂商', 'type': 'text', 'hint': '生产厂商或供应商名称', 'options': null, 'required': 'false'},
      {'name': '规格', 'type': 'text', 'hint': '产品规格型号，如64GB、iPhone 15等', 'options': null, 'required': 'false'},
      {'name': '颜色', 'type': 'text', 'hint': '产品颜色', 'options': null, 'required': 'false'},
      {'name': '条形码', 'type': 'text', 'hint': '产品条形码或二维码', 'options': null, 'required': 'false'},
    ],
    '书籍': [
      {'name': '作者', 'type': 'text', 'hint': '书籍作者', 'options': null, 'required': 'false'},
      {'name': '出版社', 'type': 'text', 'hint': '出版社名称', 'options': null, 'required': 'false'},
      {'name': '条形码', 'type': 'text', 'hint': 'ISBN 条码', 'options': null, 'required': 'false'},
    ],
    '衣物鞋包': [
      {'name': '季节', 'type': 'multi_select', 'hint': '适用季节', 'options': '春;夏;秋;冬', 'required': 'false'},
      {'name': '尺码', 'type': 'text', 'hint': '衣物尺码，如 M、26 码', 'options': null, 'required': 'false'},
      {'name': '品牌', 'type': 'text', 'hint': '产品品牌名称', 'options': null, 'required': 'false'},
    ],
    '玩具文具': [
      {'name': '适合年龄', 'type': 'text', 'hint': '适用年龄段，如 3 岁+', 'options': null, 'required': 'false'},
      {'name': '品牌', 'type': 'text', 'hint': '产品品牌名称', 'options': null, 'required': 'false'},
      {'name': '类型', 'type': 'text', 'hint': '玩具或文具类型', 'options': null, 'required': 'false'},
    ],
    '家居工具': [
      {'name': '品牌', 'type': 'text', 'hint': '产品品牌名称', 'options': null, 'required': 'false'},
      {'name': '规格', 'type': 'text', 'hint': '产品规格型号', 'options': null, 'required': 'false'},
      {'name': '颜色', 'type': 'text', 'hint': '产品颜色', 'options': null, 'required': 'false'},
    ],
    '户外出行': [
      {'name': '品牌', 'type': 'text', 'hint': '产品品牌名称', 'options': null, 'required': 'false'},
      {'name': '容量规格', 'type': 'text', 'hint': '容量或规格，如 40L', 'options': null, 'required': 'false'},
      {'name': '适用场景', 'type': 'multi_select', 'hint': '适用场景', 'options': '登山;露营;骑行;旅行;日常', 'required': 'false'},
    ],
    '证件票据': [
      {'name': '证件类型', 'type': 'text', 'hint': '证件或票据类型', 'options': null, 'required': 'false'},
      {'name': '有效期', 'type': 'date', 'hint': '证件有效截止日期', 'options': null, 'required': 'false'},
      {'name': '持有者', 'type': 'text', 'hint': '证件持有人', 'options': null, 'required': 'false'},
    ],
    '其他': [
      {'name': '品牌', 'type': 'text', 'hint': '产品品牌名称', 'options': null, 'required': 'false'},
      {'name': '厂商', 'type': 'text', 'hint': '生产厂商或供应商名称', 'options': null, 'required': 'false'},
      {'name': '规格', 'type': 'text', 'hint': '产品规格型号', 'options': null, 'required': 'false'},
      {'name': '颜色', 'type': 'text', 'hint': '产品颜色', 'options': null, 'required': 'false'},
      {'name': '条形码', 'type': 'text', 'hint': '产品条形码或二维码', 'options': null, 'required': 'false'},
    ],
  };

  /// 默认分类的「涵盖内容」说明文案
  static const Map<String, String> _defaultCategoryDescriptions = {
    '食品': '米面粮油、零食饮料、干货调料及保健品（重点管保质期）。',
    '药品': '常备药、儿童药、外伤消毒用品及小型医疗器械（重点管有效期）。',
    '美妆': '护肤品、彩妆、香水及未拆封囤货小样（重点管开封日期）。',
    '日用品': '纸巾、洗护清洁剂、垃圾袋等高频消耗品（重点管余量补货）。',
    '书籍': '各类读物、绘本、杂志及孩子教辅练习册（支持扫码录入）。',
    '数码': '电子设备、充电头、数据线、耳机及配件包装盒。',
    '衣物鞋包': '换季衣物、鞋靴、箱包配饰及孩子穿小待存的衣物。',
    '玩具文具': '积木桌游、毛绒玩具、绘画手工材料及学习文具。',
    '家居工具': '换季床品被褥、五金维修工具、备用电池及节日装饰。',
    '户外出行': '露营装备、儿童车/头盔、泳具及旅行收纳用品。',
    '证件票据': '户口本、护照、出生证明、房产证、合同发票及保修卡。',
    '其他': '纪念品、收藏品及暂未归类的特殊杂物。',
  };

  /// v1.13.14 第 5 项：默认分类一次性 seed 门控。
  ///
  /// 分类是**全局字典**（name 全局唯一，不按家庭隔离），因此「已初始化」的判据就是
  /// 字典非空：首次安装（字典为空）才补默认分类与属性绑定；此后用户删掉的默认分类、
  /// 解绑的属性一律作数，不再自动复活。零迁移，不需要额外标记列。
  Future<void> _seedDefaultCategoriesOnce(String houseId) async {
    try {
      final existing = await _metaApi.listCategories();
      if (existing.isNotEmpty) return;
      await _createDefaultCategories(houseId);
    } catch (e) {
      // 尽力而为：seed 失败不得中断家庭加载
      debugPrint('HouseProvider seed default categories failed: $e');
    }
  }

  /// v1.13.14 第 5 项：手动「恢复默认分类」入口——只补缺失的默认分类与属性绑定，
  /// 不删除用户自建分类，也不覆盖用户已编辑的「涵盖内容」说明。
  Future<void> restoreDefaultCategories() async {
    final id = _currentHouse?.id;
    if (id == null) return;
    await _createDefaultCategories(id);
  }

  Future<void> _createDefaultCategories(String houseId) async {
    final categoryNames = [
      '食品', '药品', '日用品', '数码', '美妆', '书籍',
      '衣物鞋包', '玩具文具', '家居工具', '户外出行', '证件票据', '其他',
    ];

    // 全局共享分类/属性，先查服务端已有记录
    final existingCats = await _metaApi.listCategories();
    final catMap = {for (var c in existingCats) c.name: c};
    final existingAttrs = await _metaApi.listAttributes();
    final attrNameToId = {for (var a in existingAttrs) a.name: a.id};

    for (int i = 0; i < categoryNames.length; i++) {
      final categoryName = categoryNames[i];
      final defaultDesc = _defaultCategoryDescriptions[categoryName];

      // 复用已有分类，避免 UNIQUE 冲突
      String categoryId;
      if (catMap.containsKey(categoryName)) {
        final existing = catMap[categoryName]!;
        categoryId = existing.id;
        // 旧分类补充默认「涵盖内容」说明（仅当为空时，不覆盖用户已编辑的内容）
        final desc = existing.description;
        if (defaultDesc != null && (desc == null || desc.isEmpty)) {
          await _metaApi.updateCategory(
            categoryId,
            name: existing.name,
            icon: existing.icon,
            description: defaultDesc,
            sortOrder: existing.sortOrder,
          );
        }
      } else {
        final created = await _metaApi.createCategory(
          name: categoryName,
          description: defaultDesc,
          sortOrder: i,
        );
        categoryId = created.id;
        catMap[categoryName] = created;
      }

      final attrConfigs = _categoryAttributeConfigs[categoryName];
      if (attrConfigs != null) {
        for (int j = 0; j < attrConfigs.length; j++) {
          final config = attrConfigs[j];
          final attrName = config['name']!;

          // 复用已有属性，避免 UNIQUE 冲突
          String attrId;
          if (attrNameToId.containsKey(attrName)) {
            attrId = attrNameToId[attrName]!;
          } else {
            final created = await _metaApi.createAttribute(
              name: attrName,
              type: config['type']!,
              hint: config['hint'],
              options: config['options'],
              required: config['required'] == 'true',
              sortOrder: attrNameToId.length,
            );
            attrId = created.id;
            attrNameToId[attrName] = attrId;
          }

          // 避免重复关联：查绑定后整体替换
          final bound = await _metaApi.listBoundAttributes(categoryId);
          if (!bound.any((b) => b.id == attrId)) {
            final ids = bound.map((b) => b.id).toList()..add(attrId);
            // v1.13.9 第 6 项：默认属性绑定尽力而为，服务端拒绝不得中断建家庭流程
            try {
              await _metaApi.bindAttributes(categoryId, ids);
            } on ApiException {
              // 跳过该绑定，继续播种其余默认属性
            }
          }
        }
      }
    }
  }

  /// v1.15.0 A3（G12）：切换服务器档案时清掉旧服务器的家庭缓存（内存态）。
  /// 新服务器的 houseId 与旧服务器无关，必须整体清空后重新 [init]。
  void resetForServerSwitch() {
    _currentHouse = null;
    _houses = [];
    _isInitialized = false;
    _isLoading = true;
    _loadError = null;
    notifyListeners();
  }

  Future<void> switchHouse(House house) async {
    _currentHouse = house;
    await _saveLastHouseId(house.id);
    notifyListeners();
    // v1.9.2 B/L5：切换成功后显式触发 item/space 重载（fire-and-forget，
    // 钩子内自带容错，失败不影响切换本身）
    onHouseSwitched?.call(house);
  }

  Future<void> updateHouse(String houseId, String newName) async {
    await _housesApi.update(houseId, name: newName);
    if (_currentHouse?.id == houseId) {
      _houses = await _housesApi.list();
      _currentHouse = _houses.firstWhere(
        (h) => h.id == houseId,
        orElse: () => _houses.first,
      );
    }
    await _loadHouses();
  }

  Future<void> createHouse(String name) async {
    // 服务端自动生成特殊空间
    await _housesApi.create(name: name);
    // 分类、属性、标签是全局共享的，新家庭不再创建默认分类
    await _loadHouses();
  }

  /// v6 已登录凭码加入已有家庭（空态引导页 / 成员页入口），成功后刷新列表。
  Future<House> joinHouseByInvite(String inviteCode) async {
    final house = await _housesApi.joinByInvite(inviteCode);
    await _loadHouses();
    return house;
  }

  Future<void> deleteHouse(String houseId) async {
    // 服务端级联删除 spaces/items 并清理图片
    await _housesApi.delete(houseId);
    // v1.13.15 G4：删的是当前房屋时必须先置空再刷新，否则 _loadHouses 的
    // orElse: () => _currentHouse! 会把已删房屋留在 currentHouse 上（脏引用）。
    final wasCurrent = _currentHouse?.id == houseId;
    if (wasCurrent) _currentHouse = null;
    await _loadHouses();
    if (wasCurrent) {
      final next = _currentHouse;
      if (next != null) onHouseSwitched?.call(next);
      notifyListeners();
    }
  }
}
