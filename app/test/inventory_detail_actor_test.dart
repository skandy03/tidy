import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/models/models.dart';

/// v1.13.13 第 8 项（F3 / 3-D.5 / G3 T441 剩余）：盘点详情/差异行展示核验人。
/// - 服务端 `checked_by_name` 进模型（未检查为 null）；
/// - 两个页面各自渲染「核验：」行（未检查不显示）；
/// - 源码守卫：防回退到只显示 checked_by 的 user_id。
void main() {
  group('模型解析：checked_by_name', () {
    test('InventorySnapshotItem 读取 checked_by_name', () {
      final item = InventorySnapshotItem.fromJson(const {
        'item_id': 'i1',
        'name': '被子',
        'quantity': 2,
        'unit': '床',
        'result': 'present',
        'on_loan': false,
        'deleted': false,
        'checked_note': '在柜顶',
        'checked_by': 'u1',
        'checked_by_name': '编辑甲',
      });
      expect(item.checkedByName, '编辑甲');
      expect(item.checkedNote, '在柜顶');
      expect(item.isPresent, isTrue);
    });

    test('InventorySnapshotItem 未检查时 checked_by_name 为 null', () {
      final item = InventorySnapshotItem.fromJson(const {
        'item_id': 'i1',
        'name': '被子',
        'quantity': 2,
        'unit': '床',
        'on_loan': false,
        'deleted': false,
      });
      expect(item.checkedByName, isNull);
      expect(item.result, isNull);
    });

    test('InventoryDiffRow 读取 checked_by_name', () {
      final row = InventoryDiffRow.fromJson(const {
        'item_id': 'i1',
        'name': '被子',
        'deleted': false,
        'result': 'missing',
        'on_loan': false,
        'checked_by': 'u1',
        'checked_by_name': '编辑甲',
        'last_seen': null,
      });
      expect(row.checkedByName, '编辑甲');
      expect(row.result, 'missing');
    });

    test('InventoryDiffRow 未检查时 checked_by_name 为 null', () {
      final row = InventoryDiffRow.fromJson(const {
        'item_id': 'i2',
        'name': '衣架',
        'deleted': false,
        'on_loan': false,
      });
      expect(row.checkedByName, isNull);
    });
  });

  group('页面源码守卫：核验人展示', () {
    final checkSrc =
        File('lib/pages/inventory/inventory_check_page.dart').readAsStringSync();
    final sessionSrc =
        File('lib/pages/inventory/inventory_session_page.dart').readAsStringSync();

    test('勾选页按 checkedByName 渲染「核验：」且未检查不显示', () {
      expect(checkSrc.contains("item.checkedByName != null"), isTrue);
      expect(checkSrc.contains("'核验：\${item.checkedByName}'"), isTrue);
    });

    test('差异行按 checkedByName 渲染「核验：」且未检查不显示', () {
      expect(sessionSrc.contains("row.checkedByName != null"), isTrue);
      expect(sessionSrc.contains("'核验：\${row.checkedByName}'"), isTrue);
    });

    test('模型源码解析 checked_by_name（防回退）', () {
      final src = File('lib/models/models.dart').readAsStringSync();
      expect(src.contains("json['checked_by_name']"), isTrue);
      expect(src.contains('checkedByName'), isTrue);
    });
  });
}
