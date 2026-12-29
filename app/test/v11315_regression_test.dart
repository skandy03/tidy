// v1.13.15 批次 2/3 回归守卫：纯静态/纯函数断言（不依赖 Flutter binding 的部分）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/services/settings_backup_service.dart';

String _read(String rel) => File(rel).readAsStringSync();

void main() {
  group('M12 未估价不显示 ¥0.00', () {
    test('展示层 3 处不再拼 ?? "0.00"，改走 formatCurrency / 未估价', () {
      for (final rel in const [
        'lib/widgets/item_card.dart',
        'lib/pages/stats/total_value_items_page.dart',
      ]) {
        final src = _read(rel);
        expect(src, isNot(contains('?? "0.00"')), reason: rel);
        expect(src, contains('未估价'), reason: rel);
        expect(src, contains('formatCurrency('), reason: rel);
      }
      // item_card 列表 + 网格两处，total_value 一处
      expect('未估价'.allMatches(_read('lib/widgets/item_card.dart')).length,
          greaterThanOrEqualTo(2));
    });
  });

  group('M11 识图「识别」按钮可见性', () {
    test('按钮由显式状态驱动，不再依赖「识别失败」文案前缀', () {
      final src = _read('lib/pages/add/ai_vision_scan_page.dart');
      expect(src, contains('final bool showRecognize = _selectedImage != null && !_isProcessing;'));
      expect(src, contains('if (showRecognize) {'));
      expect(src, isNot(contains("_statusText.startsWith('识别失败')")));
    });
  });

  group('M10 备份清单含 documents/', () {
    test('快速清单列出 tidy.db + .secret_key + images/ + documents/', () {
      final src = _read('lib/pages/profile/backup_guide_page.dart');
      expect(src, contains('tidy.db + .secret_key + images/ + documents/'));
      expect(src, isNot(contains('三样必备')));
    });
  });

  group('M9 查重弹窗取消语义', () {
    test('null 明确等于 cancel，绝不落到 proceed', () {
      final src = _read('lib/widgets/duplicate_check.dart');
      expect(src, contains('cancel,'));
      expect(src, contains('return decision ?? DuplicateDecision.cancel;'));
      // 只允许「无命中直接放行」这一处 proceed；末尾不得再有 proceed 兜底
      expect('return DuplicateDecision.proceed;'.allMatches(src).length, 1);
      expect(src, contains('if (hits.isEmpty) return DuplicateDecision.proceed;'));
    });
    test('三处调用方只在明确 proceed 时放行保存', () {
      for (final rel in const [
        'lib/pages/add/ai_chat_page.dart',
        'lib/pages/add/form_sections/submit_flow.dart',
        'lib/pages/home/restock_page.dart',
      ]) {
        final src = _read(rel);
        expect(src, contains('dupDecision != DuplicateDecision.proceed'), reason: rel);
      }
    });
  });

  group('G9 邀请码输入长度', () {
    final src = _read('lib/widgets/no_house_guide_view.dart');
    test('提示 6 位与 maxLength 6 一致（不再截断 6 位码）', () {
      expect(src, contains('屋主分享的 6 位邀请码'));
      expect(src, contains('maxLength: 6,'));
      expect(src, isNot(contains('maxLength: 4,')));
    });
  });

  group('G7 设置备份键白名单', () {
    test('恶意 extras 键无法覆写 token/serverUrl 等 dev 键', () {
      expect(
        () => SettingsBackupService.validatePayload({
          'extras': {
            'reminders': {'token': 'x'},
          },
        }),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => SettingsBackupService.validatePayload({
          'extras': {
            'evilGroup': {'a': 1},
          },
        }),
        throwsA(isA<FormatException>()),
      );
    });

    test('shoppingList 键必须以 shopping: 开头', () {
      expect(
        () => SettingsBackupService.validatePayload({
          'shoppingList': {'token': 'x'},
        }),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => SettingsBackupService.validatePayload({
          'shoppingList': {'serverUrl': 'https://evil'},
        }),
        throwsA(isA<FormatException>()),
      );
    });

    test('合法 extras / shoppingList 照常通过', () {
      SettingsBackupService.validatePayload({
        'extras': {
          'display': {'list_view_mode': 'grid'},
          'reminders': {'expiring_threshold_days': 5},
        },
        'shoppingList': {'shopping:alice:h1:manual_items': '[]'},
      });
    });

    test('写入循环有二次白名单（缺校验也不落盘）', () {
      final src = _read('lib/services/settings_backup_service.dart');
      final writeBlock = src.substring(src.indexOf("data.containsKey('extras')", src.indexOf('prefsWrite')));
      expect(writeBlock, contains('if (!allowedKeys.contains(key))'));
      expect(writeBlock, contains('if (!key.startsWith(shoppingKeyPrefix))'));
    });
  });

  group('G5 面包屑环守卫（静态）', () {
    final src = _read('lib/providers/space_provider.dart');
    test('_updateBreadcrumb 不再用 orElse: () => space! 原地打转', () {
      expect(src, isNot(contains('orElse: () => space!')));
      expect(src, contains('final visited = <String>{};'));
      expect(src, contains('if (!visited.add(space.id)) break;'));
    });
  });

  group('G3 属性选项更新不回退首项', () {
    final src = _read('lib/providers/attribute_provider.dart');
    test('不再用 orElse: () => _attributes.first 兜底', () {
      expect(src, isNot(contains('orElse: () => _attributes.first')));
    });
    test('未命中按 indexWhere==-1 直接返回', () {
      expect(src, contains('final idx = _attributes.indexWhere((a) => a.id == attributeId);'));
      expect(src, contains('if (idx == -1) return;'));
      expect(src, contains('final attr = _attributes[idx];'));
    });
  });

  group('M2 新家庭空态一键建房（静态）', () {
    final src = _read('lib/pages/space/space_sections/breadcrumb_browser.dart');
    test('空态按「无普通空间」判断，不再被特殊卡挡住', () {
      expect(src, isNot(contains('if (topItems.isEmpty && !hasItems)')));
      expect(src, contains('if (currentSpace == null || !hasItems) return _buildSpaceEmptyState(context);'));
    });
    test('建房带 parentId 且防连点', () {
      expect(src, contains('if (_quickCreatingRooms) return;'));
      expect(src, contains('final parentId = spaceProvider.currentSpace?.id;'));
      expect(src, contains('houseId: houseId, name: name, parentId: parentId'));
      expect(src, contains('_quickCreatingRooms = true;'));
      expect(src, contains('_quickCreatingRooms = false;'));
    });
  });

  group('M8 协作卡徽章口径（静态）', () {
    final src = _read('lib/pages/profile/server_connection_page.dart');
    test('协作卡不再是「家庭共用」徽章', () {
      expect(src, isNot(contains("_scopeBadge('家庭共用')")));
      expect('_scopeBadge(\'仅本设备\')'.allMatches(src).length, 2);
    });
    test('副标题仍写明仅隐藏本机入口', () {
      expect(src, contains('仅隐藏本机入口，服务端不拦截'));
    });
  });

  group('G17 每日汇总重排含时刻指纹（静态）', () {
    final src = _read('lib/services/notification_service.dart');
    test('shouldRescheduleDailySummary 比较 hour/minute 并持久化', () {
      expect(src, contains('static const String _keyLastSummaryHour'));
      expect(src, contains('(hour != null && storedHour != hour)'));
      expect(src, contains('(minute != null && storedMinute != minute)'));
      expect(src, contains('storedHour: prefs.getInt(_keyLastSummaryHour),'));
      expect(src, contains('await prefs.setInt(_keyLastSummaryHour, hour);'));
      expect(src, contains('await prefs.remove(_keyLastSummaryMinute);'));
    });
  });

  group('G14 属性管理页不在 build 里触发加载（静态）', () {
    final src = _read('lib/pages/profile/attribute_manager_page.dart');
    test('改为 StatefulWidget 一次性触发 + _loading 防重入', () {
      expect(src, contains('class AttributeManagerPage extends StatefulWidget'));
      expect(src, contains('class _AttributeManagerPageState extends State<AttributeManagerPage>'));
      expect(src, contains('bool _loading = false;'));
      expect(src, contains('void initState()'));
      expect(src, contains('if (_requestedHouseId == houseId || _loading) return;'));
      expect(src, isNot(contains('attributeProvider.loadAttributes();')));
    });
  });

  group('G13 家庭管理页 await/失活 context（静态）', () {
    final src = _read('lib/pages/profile/house_manager_page.dart');
    test('更名 / 删除补 await + try/catch，失败不再谎报成功', () {
      expect(src, contains('await houseProvider.updateHouse(house.id, newName);'));
      expect(src, contains('await houseProvider.deleteHouse(house.id);'));
      expect(src, contains("更名失败，请稍后重试"));
      expect(src, contains("删除失败，请稍后重试"));
      expect(RegExp(r'^\s*houseProvider\.updateHouse\(', multiLine: true).hasMatch(src), isFalse);
      expect(RegExp(r'^\s*houseProvider\.deleteHouse\(', multiLine: true).hasMatch(src), isFalse);
    });
    test('弹窗均用 dialogContext，pop 后不再复用失活 context', () {
      expect(src, contains('builder: (dialogContext) => SimpleDialog('));
      expect(src, contains('Navigator.pop(dialogContext);'));
      expect(src, contains('await _switchHouse(context, house);'));
      expect(src, contains('final errorColor = Theme.of(context).colorScheme.error;'));
      expect(src, isNot(contains('backgroundColor: Theme.of(context).colorScheme.error,')));
    });
  });

  group('G12 二级分类回车提交落库（静态）', () {
    test('onSubmitted 与按钮都走 submit()，不再直接 pop(value)', () {
      final src = _read('lib/pages/item/detail_sections/category_fields.dart');
      expect(src, contains('Future<void> submit() async {'));
      expect(src, contains('onSubmitted: (_) => submit(),'));
      expect(src, contains('onPressed: () => submit(),'));
      expect(src, contains('await categoryProvider.addSubcategory('));
      expect(src, isNot(contains('Navigator.pop(context, value.trim())')));
    });
  });

  group('G11 批量移动读返回值（静态）', () {
    test('两处 moveItems 都解构 (ok, failed)，按结果分别提示', () {
      final src = _read('lib/pages/space/space_sections/batch_actions.dart');
      expect('itemProvider.moveItems(selectedItems,'.allMatches(src).length, 2);
      expect('final (ok, failed) ='.allMatches(src).length, greaterThanOrEqualTo(2));
      expect(src, isNot(contains("Text('已移动 \${selectedItems.length} 个物品')")));
      expect(src, contains("恢复失败（\$failed 件），请检查网络后重试"));
      expect(src, contains("移动失败（\$failed 件），请检查网络后重试"));
      expect(src, contains('另有 \$failed 件失败'));
    });
  });

  group('G10 首次盘点说明不被裁切（静态）', () {
    test('不再是固定高度 SizedBox 包 Text', () {
      final src = _read('lib/pages/inventory/inventory_session_page.dart');
      expect(RegExp(r"height:\s*AppSpacing\.xs,\s*child:\s*Text\('首次盘点").hasMatch(src), isFalse);
      expect(src, contains("Text('首次盘点（无上次快照可比）')"));
    });
  });

  group('M14 统计页不显示假 0（静态）', () {
    final src = _read('lib/pages/stats/stats_tab.dart');
    test('去掉 initialData: 0，加载中显示占位', () {
      expect(src, isNot(contains('initialData: 0')));
      expect(
          src,
          contains(
              r"lowStockItems == null ? '…' : '${lowStockItems}件'"));
    });
    test('低库存计数按统一 helper 排除特殊空间', () {
      expect(src, contains('excludedSpaceIds: excludedSpaceIds'));
    });
  });
}
