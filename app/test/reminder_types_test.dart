// v1.13.14 第 9 项（P2，§3-F F3 / E-9 最小切片）：保修 / 维护新提醒类型与排程补齐。
//
// 旧实现：只排「过期」和「借出到期」；保修（购买日 + 保修月数）与周期维护只在
// 每日汇总里计数，从不排提醒；没给通知权限时也照写「今天发过了」标记，
// 补授权后当天不再补发；垃圾桶 / 回收站里的物品照常响提醒。
import 'dart:io';

// 全库统一 import flutter/material（SDK 3.47 起提示改用 material_ui，属全局既有 401 基线），
// 新文件不新增基线外 info。
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tidy/models/models.dart';
import 'package:tidy/services/notification_service.dart';

Item _item({
  String id = 'item-1',
  String spaceId = 'space-room',
  String? purchaseDate,
  int? warrantyMonths,
  String? expireDate,
  String? customAttributes,
}) {
  return Item(
    id: id,
    houseId: 'house-1',
    spaceId: spaceId,
    name: '净水器',
    quantity: 1,
    unit: '台',
    purchaseDate: purchaseDate == null ? null : DateTime.parse(purchaseDate),
    warrantyMonths: warrantyMonths,
    expireDate: expireDate == null ? null : DateTime.parse(expireDate),
    customAttributes: customAttributes,
    creatorId: 'u1',
    modifierId: 'u1',
    createdAt: DateTime(2025, 1, 1),
    updatedAt: DateTime(2025, 1, 1),
  );
}

void main() {
  const time = TimeOfDay(hour: 9, minute: 0);

  group('保修到期提醒计划', () {
    test('购买日 + 保修月数 → 到期日；偏移各出一条', () {
      final item = _item(purchaseDate: '2025-03-10', warrantyMonths: 12);
      final plans = NotificationService.warrantyReminderPlan(
        item,
        offsets: const [7, 0],
        time: time,
      );
      expect(plans.length, 2);
      expect(plans[0].when, DateTime(2026, 3, 3, 9, 0)); // 到期前 7 天
      expect(plans[1].when, DateTime(2026, 3, 10, 9, 0)); // 到期当天
      expect(plans[0].id,
          NotificationService.notificationIdFor('warranty:item-1', 7));
      expect(plans[1].id,
          NotificationService.notificationIdFor('warranty:item-1', 0));
      expect(plans[1].body, contains('今天'));
      expect(plans[0].body, contains('7 天后'));
      expect(plans[0].title, '净水器');
    });

    test('已用 expireDate 承载保修 / 没填保修月数 → 不排（避免双算）', () {
      expect(
        NotificationService.warrantyReminderPlan(
          _item(
            purchaseDate: '2025-03-10',
            warrantyMonths: 12,
            expireDate: '2026-03-10',
            customAttributes: 'warranty',
          ),
          offsets: const [7, 0],
          time: time,
        ),
        isEmpty,
      );
      expect(
        NotificationService.warrantyReminderPlan(
          _item(purchaseDate: '2025-03-10'),
          offsets: const [7, 0],
          time: time,
        ),
        isEmpty,
      );
    });
  });

  group('周期维护提醒计划', () {
    test('按上次完成日 + 周期算下次维护日（月末截到 28）', () {
      final item = _item();
      final plans = NotificationService.maintenanceReminderPlan(
        item,
        const {
          '_maintenance_interval': 'month',
          '_maintenance_last_done': '2026-01-31',
        },
        offsets: const [3, 0],
        time: time,
      );
      expect(plans.length, 2);
      expect(plans[1].when, DateTime(2026, 2, 28, 9, 0));
      expect(plans[0].when, DateTime(2026, 2, 25, 9, 0));
      expect(plans[1].body, contains('维护（每月）'));
      expect(plans[1].id,
          NotificationService.notificationIdFor('maintenance:item-1', 0));
    });

    test('没配维护周期 → 不排', () {
      expect(
        NotificationService.maintenanceReminderPlan(
          _item(),
          const {'_maintenance_last_done': '2026-01-01'},
          offsets: const [3, 0],
          time: time,
        ),
        isEmpty,
      );
    });
  });

  group('ID 命名空间不撞车', () {
    test('warranty: / maintenance: / item: 同一物品互不相等', () {
      final ids = {
        NotificationService.notificationIdFor('item:item-1', 0),
        NotificationService.notificationIdFor('warranty:item-1', 0),
        NotificationService.notificationIdFor('maintenance:item-1', 0),
      };
      expect(ids.length, 3);
    });
  });

  group('垃圾桶 / 回收站不排提醒', () {
    test('trash 与 recycle 空间里的物品都算已丢弃', () {
      final spaces = [
        Space(
          id: 's-trash',
          houseId: 'h1',
          name: '垃圾桶',
          type: 'trash',
          createdAt: DateTime(2025, 1, 1),
          updatedAt: DateTime(2025, 1, 1),
        ),
        Space(
          id: 's-recycle',
          houseId: 'h1',
          name: '回收站',
          type: 'recycle',
          createdAt: DateTime(2025, 1, 1),
          updatedAt: DateTime(2025, 1, 1),
        ),
        Space(
          id: 's-room',
          houseId: 'h1',
          name: '客厅',
          type: 'room',
          createdAt: DateTime(2025, 1, 1),
          updatedAt: DateTime(2025, 1, 1),
        ),
      ];
      final ids = NotificationService.trashSpaceIdsOf(spaces);
      expect(ids, {'s-trash', 's-recycle'});
      expect(
        NotificationService.isTrashedItem(_item(spaceId: 's-trash'), ids),
        isTrue,
      );
      expect(
        NotificationService.isTrashedItem(_item(spaceId: 's-recycle'), ids),
        isTrue,
      );
      expect(
        NotificationService.isTrashedItem(_item(spaceId: 's-room'), ids),
        isFalse,
      );
    });
  });

  group('接入点', () {
    late String src;
    setUp(() {
      src = File('lib/services/notification_service.dart').readAsStringSync();
    });

    test('排程 / 即时提醒 / 每日汇总三处都过滤垃圾桶', () {
      expect('trashSpaceIdsOf('.allMatches(src).length, 4);
      expect('isTrashedItem('.allMatches(src).length, greaterThanOrEqualTo(4));
    });

    test('保修 / 维护计划真的被排出去', () {
      expect(src, contains('warrantyReminderPlan('));
      expect(src, contains('maintenanceReminderPlan('));
      expect(src, contains('scheduled.add(plan.id);'));
      expect(src, contains('同一天已排保修提醒时不再排维护提醒'));
    });

    test('M15 保修 / 维护开关真正门控逐件排程与当天提醒', () {
      expect(src, contains('final includeWarranty = settingsProvider.summaryIncludeWarranty;'));
      expect(src, contains('final includeMaintenance = settingsProvider.summaryIncludeMaintenance;'));
      expect(src, contains('!includeWarranty'));
      expect(src, contains('!includeMaintenance'));
      expect(src, contains('const <ReminderPlan>[]'));
      expect(src, contains('if (includeWarranty)'));
      expect(src, contains('if (includeMaintenance)'));
    });

    test('未授通知权限时不写「今天发过了」标记', () {
      expect(src, contains('Future<bool> showNotification('));
      expect(src, contains('if (await showNotification(notificationId, item.name, body)) {'));
      expect(src, contains('return false;'));
      expect(src, isNot(contains('await showNotification(notificationId, item.name, body);\n              notificationCount++')));
    });
  });

  group('M15 设置页开关文案（静态）', () {
    test('保修 / 维护开关副标题写明同时作用于逐件提醒与每日汇总', () {
      final s = File('lib/pages/profile/reminder_settings_page.dart').readAsStringSync();
      expect(s, contains('逐件提醒与每日巡检汇总'));
      expect(s, contains('按物品维护周期（逐件提醒与每日巡检汇总）'));
    });
  });

  group('服务端白名单', () {
    test('NotificationType 收录保修 / 维护两类', () {
      final s = File('../server/app/schemas.py').readAsStringSync();
      expect(s, contains('"warranty_due"'));
      expect(s, contains('"maintenance_due"'));
    });
  });
}
