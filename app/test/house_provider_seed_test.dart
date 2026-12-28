// v1.13.14 第 5 项（P1，§3-E.2）：默认分类一次性 seed。
//
// 旧实现每次 _loadHouses 都无条件调 _createDefaultCategories（串行 68 个请求），
// 且用户删掉的默认分类、解绑的属性下次打开又长回来。
// 新实现：分类是全局字典（name 全局唯一、不按家庭隔离），故以「字典非空」为已初始化
// 判据——只有首次安装（字典为空）才补默认分类与属性绑定；之后用户删改一律作数，
// 需要补回时由分类管理页「恢复默认分类」入口主动触发。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  String readRel(String rel) {
    final f = File(rel);
    if (!f.existsSync()) {
      fail('文件不存在：$rel');
    }
    return f.readAsStringSync();
  }

  test('_loadHouses 不再无条件补默认分类', () {
    final src = readRel('lib/providers/house_provider.dart');
    expect(src, isNot(contains('await _createDefaultCategories(_currentHouse!.id);')));
    expect(src, contains('await _seedDefaultCategoriesOnce(_currentHouse!.id);'));
  });

  test('门控：分类字典非空即跳过（尊重用户删改）', () {
    final src = readRel('lib/providers/house_provider.dart');
    expect(src, contains('Future<void> _seedDefaultCategoriesOnce(String houseId)'));
    expect(src, contains('final existing = await _metaApi.listCategories();'));
    expect(src, contains('if (existing.isNotEmpty) return;'));
    // seed 失败不得中断家庭加载
    expect(src, contains("debugPrint('HouseProvider seed default categories failed:"));
  });

  test('保留手动恢复默认分类入口（provider + 分类管理页）', () {
    final src = readRel('lib/providers/house_provider.dart');
    expect(src, contains('Future<void> restoreDefaultCategories()'));

    final page = readRel('lib/pages/profile/category_manager_page.dart');
    expect(page, contains('restoreDefaultCategories()'));
    expect(page, contains("tooltip: '恢复默认分类'"));
    expect(page, contains('_confirmRestoreDefaults'));
  });

  test('默认分类清单仍为 12 个（与计划口径一致）', () {
    final src = readRel('lib/providers/house_provider.dart');
    for (final name in const [
      "'食品'", "'药品'", "'日用品'", "'数码'", "'美妆'", "'书籍'",
      "'衣物鞋包'", "'玩具文具'", "'家居工具'", "'户外出行'", "'证件票据'", "'其他'",
    ]) {
      expect(src, contains(name), reason: '默认分类缺少 $name');
    }
  });
}
