/// 连续录入的会话级默认值（内存单例，应用重启即失效）。
///
/// 两个位置字段语义必须严格区分：
/// - [spaceId]：上一件**实际保存**的位置，每件保存后更新；
/// - [contextSpaceId]：空间页上下文快照，表单初始化时钉入，**整批固定、保存不覆盖**。
class EntryDefaultsStore {
  EntryDefaultsStore._();

  static final EntryDefaultsStore instance = EntryDefaultsStore._();

  String? houseId;

  /// 上一件实际保存的位置。
  String? spaceId;

  String? category;
  String? categoryId;
  String? subcategoryId;

  /// 空间页选中空间的快照（整批固定）。
  String? contextSpaceId;

  /// 最近一次成功保存的提示文案（如「已添加"XX"× 2」）。
  /// 静默保存（扫码/识图连续录入）后由目标页消费并清空，避免提示浮在取景上。
  String? lastSavedHint;

  bool get hasBatch => houseId != null && spaceId != null;

  /// 开启新一批录入：清空上一批残留，避免「下钻空间后未保存就退出」串批。
  void beginBatch() => clear();

  void save({
    String? houseId,
    String? spaceId,
    String? category,
    String? categoryId,
    String? subcategoryId,
  }) {
    this.houseId = houseId;
    this.spaceId = spaceId;
    this.category = category;
    this.categoryId = categoryId;
    this.subcategoryId = subcategoryId;
  }

  void clear() {
    houseId = null;
    spaceId = null;
    category = null;
    categoryId = null;
    subcategoryId = null;
    contextSpaceId = null;
    lastSavedHint = null;
  }
}
