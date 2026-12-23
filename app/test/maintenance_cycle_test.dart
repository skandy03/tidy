import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/models/models.dart';
import 'package:tidy/utils/maintenance_cycle.dart';

Item _item({
  String id = 'it1',
  DateTime? purchaseDate,
  DateTime? createdAt,
}) =>
    Item(
      id: id,
      houseId: 'h1',
      spaceId: 's1',
      name: '物品',
      quantity: 1,
      unit: '件',
      purchaseDate: purchaseDate,
      creatorId: 'u1',
      modifierId: 'u1',
      createdAt: createdAt ?? DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );

void main() {
  test('四档周期：有 last_done 时按上次完成日推算', () {
    final item = _item(purchaseDate: DateTime(2025, 1, 1));
    final last = {'_maintenance_interval': 'month', '_maintenance_last_done': '2026-03-10'};
    expect(nextMaintenanceDate(item, {'_maintenance_interval': 'week', '_maintenance_last_done': '2026-03-10'}),
        DateTime(2026, 3, 17));
    expect(nextMaintenanceDate(item, last), DateTime(2026, 4, 10));
    expect(nextMaintenanceDate(item, {'_maintenance_interval': 'quarter', '_maintenance_last_done': '2026-03-10'}),
        DateTime(2026, 6, 10));
    expect(nextMaintenanceDate(item, {'_maintenance_interval': 'year', '_maintenance_last_done': '2026-03-10'}),
        DateTime(2027, 3, 10));
  });

  test('无 last_done 时回落 purchaseDate，再回落 createdAt', () {
    final bought = _item(purchaseDate: DateTime(2026, 2, 5), createdAt: DateTime(2026, 1, 1));
    expect(nextMaintenanceDate(bought, {'_maintenance_interval': 'month'}), DateTime(2026, 3, 5));
    final noPurchase = _item(createdAt: DateTime(2026, 2, 5));
    expect(nextMaintenanceDate(noPurchase, {'_maintenance_interval': 'week'}), DateTime(2026, 2, 12));
  });

  test('月末截断：1/31 + 1 月 → 2/28，无周期键 → null', () {
    final item = _item(purchaseDate: DateTime(2026, 1, 31));
    expect(nextMaintenanceDate(item, {'_maintenance_interval': 'month'}), DateTime(2026, 2, 28));
    expect(nextMaintenanceDate(item, {'_maintenance_interval': 'quarter'}), DateTime(2026, 4, 28));
    expect(nextMaintenanceDate(item, {}), isNull);
    expect(nextMaintenanceDate(item, {'_maintenance_interval': 'unknown'}), isNull);
  });

  test('到期窗口：逾期与超阈值都不算，仅 [今天, 今天+阈值] 算', () {
    final now = DateTime(2026, 5, 10);
    final item = _item();
    bool due(String lastDone) => isMaintenanceDue(
          item,
          {'_maintenance_interval': 'week', '_maintenance_last_done': lastDone},
          now: now,
          thresholdDays: 7,
        );
    expect(due('2026-05-03'), isTrue); // 下次 5/10 = 今天
    expect(due('2026-05-05'), isTrue); // 下次 5/12 = 窗口内
    expect(due('2026-05-10'), isTrue); // 下次 5/17 = 上边界
    expect(due('2026-05-02'), isFalse); // 下次 5/9 = 逾期，不算
    expect(due('2026-05-11'), isFalse); // 下次 5/18 = 超阈值
    expect(isMaintenanceDue(item, {}, now: now), isFalse);
  });

  test('mergeMaintenanceKeys：详情保存保全维护键，不覆盖新值', () {
    final existing = {
      '_low_stock_threshold': '3',
      '_maintenance_interval': 'month',
      '_maintenance_last_done': '2026-05-01',
      '_maintenance_label': '换滤芯',
    };
    final next = {
      '_low_stock_threshold': '5',
      '自定义属性': '值',
    };
    final merged = mergeMaintenanceKeys(existing, next);
    expect(merged['_low_stock_threshold'], '5');
    expect(merged['自定义属性'], '值');
    expect(merged['_maintenance_interval'], 'month');
    expect(merged['_maintenance_last_done'], '2026-05-01');
    expect(merged['_maintenance_label'], '换滤芯');

    final overridden = mergeMaintenanceKeys(existing, {'_maintenance_interval': 'quarter'});
    expect(overridden['_maintenance_interval'], 'quarter');
  });

  test('countMaintenanceDue：同物品同日保修+维护去重（保修优先）', () {
    final now = DateTime(2026, 5, 10);
    final a = _item(id: 'a');
    final b = _item(id: 'b');
    final attrs = {
      'a': {'_maintenance_interval': 'week', '_maintenance_last_done': '2026-05-05'},
      'b': {'_maintenance_interval': 'week', '_maintenance_last_done': '2026-05-05'},
    };
    final items = [a, b];
    expect(countMaintenanceDue(items: items, attrsByItem: attrs, now: now), 2);
    // a 已在保修段计入 → 排除
    expect(
      countMaintenanceDue(
        items: items,
        attrsByItem: attrs,
        now: now,
        excludeItemIds: {'a'},
      ),
      1,
    );
    expect(todayYmd(now), '2026-05-10');
  });
}
