import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../models/models.dart';
import '../../utils/prefs_namespace.dart';

/// 物品模板：快速录入的字段预设（v1.11.9 改动 1）。
///
/// 与 [EntryDefaultsStore] 的区别：
/// - [EntryDefaultsStore] 是**会话级内存单例**，重启即失效，且只存位置/分类；
/// - 本存储是 **SharedPreferences 持久化**，跨重启保留，存完整字段预设。
///
/// 模板字段复用 [Item.toJson] 的核心子集，但**排除** id/houseId/spaceId/
/// creatorId/modifierId/时间戳/图片路径——模板是"字段预设"，不是物品副本。
///
/// 低库存阈值不在单列字段中：业务全走动态属性 `_low_stock_threshold`
/// （存于 [Item.customAttributes]），模板通过 customAttributes 覆盖即可。
/// v1.12.0 D2：周期维护键 `_maintenance_*` 同样不进模板（动态属性本就不持久化到模板）。
class ItemTemplateStore {
  static const String _prefsKey = 'item_templates_v1';
  static const int _version = 1;

  static const List<String> _fields = [
    'name',
    'brand',
    'category',
    'category_id',
    'subcategory_id',
    'unit',
    'price',
    'shelf_life',
    'warranty_months',
    'storage_method',
    'tracking_mode',
    'tags',
    'note',
    'custom_attributes',
  ];

  /// 从 [Item] 提取模板字段（排除 id/空间/归属/时间戳/图片等非预设项）。
  Map<String, dynamic> toTemplateMap(Item item) {
    final full = item.toJson();
    return {
      for (final k in _fields)
        if (full.containsKey(k)) k: full[k],
    };
  }

  /// 列出全部模板。
  Future<List<Map<String, dynamic>>> listTemplates() async {
    final prefs = await NamespacedPrefs.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      if (data['version'] != _version) return [];
      final list = data['templates'] as List<dynamic>? ?? [];
      return list
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// 保存一个模板（按 name 去重覆盖）。
  Future<void> saveTemplate(Map<String, dynamic> template) async {
    final prefs = await NamespacedPrefs.getInstance();
    final list = await listTemplates();
    final name = template['name'] as String? ?? '';
    list.removeWhere((t) => (t['name'] as String? ?? '') == name);
    list.insert(0, template);
    await _write(prefs, list);
  }

  /// 删除一个模板。
  Future<void> deleteTemplate(String name) async {
    final prefs = await NamespacedPrefs.getInstance();
    final list = await listTemplates();
    list.removeWhere((t) => (t['name'] as String? ?? '') == name);
    await _write(prefs, list);
  }

  /// 重命名模板：仅更新 name，保持列表顺序与其余字段不变。
  /// 返回 false 表示新名为空、与已有模板重名或原模板不存在。
  Future<bool> renameTemplate(String oldName, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty || trimmed == oldName) return false;
    final prefs = await NamespacedPrefs.getInstance();
    final list = await listTemplates();
    final idx = list.indexWhere((t) => (t['name'] as String? ?? '') == oldName);
    if (idx < 0) return false;
    if (list.any((t) => (t['name'] as String? ?? '') == trimmed)) return false;
    list[idx] = {...list[idx], 'name': trimmed};
    await _write(prefs, list);
    return true;
  }

  /// 备份导出段（供 [SettingsBackupService] 使用）。
  Future<List<Map<String, dynamic>>> exportBackup() => listTemplates();

  /// 备份导入段：替换式（旧备份无此段时保持现状）。
  Future<void> importBackup(List<dynamic> templates) async {
    final prefs = await NamespacedPrefs.getInstance();
    final list = templates
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    await _write(prefs, list);
  }

  Future<void> _write(SharedPreferences prefs, List<Map<String, dynamic>> list) async {
    final data = {
      'version': _version,
      'templates': list,
    };
    await prefs.setString(_prefsKey, jsonEncode(data));
  }
}
