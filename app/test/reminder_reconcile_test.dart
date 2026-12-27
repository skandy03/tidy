import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/models/models.dart';
import 'package:tidy/services/notification_service.dart';

/// v1.13.11 第 11 项（F3）：提醒自愈与全量对账。
///
/// 旧行为：过期提醒只增不删（改日期/删物品/关偏移后旧提醒照响旧文案）；
/// 昨天过期昨天没开 App 永远收不到提醒；`refreshLoanReminders` 全仓无调用方
/// （换设备/重装后借出提醒全丢无自愈）；借出提醒文案括号里写的是「提醒日」
/// 而不是到期日。
void main() {
  group('过期提醒全量对账（改日期 / 删物品 / 关偏移）', () {
    test('上次排过、这次不再需要的 id 一律取消', () {
      // 物品已删（id=11）与偏移被关掉（id=12）→ 取消；仍需要的（13）保留
      final toCancel = NotificationService.expireIdsToCancel(
        [11, 12, 13],
        [13, 14],
      );
      expect(toCancel, containsAll(<int>[11, 12]));
      expect(toCancel.length, 2);
      expect(toCancel.contains(13), isFalse, reason: '仍需要的提醒不得被取消');
    });

    test('删光所有物品：上次排过的全部取消', () {
      expect(NotificationService.expireIdsToCancel([7, 8], const <int>[]),
          containsAll(<int>[7, 8]));
    });

    test('首次启动（无对账表）：没有可取消的', () {
      expect(NotificationService.expireIdsToCancel(const <int>[], [1, 2]), isEmpty);
    });

    test('对账幂等：同一份 desired 再跑一遍不产生取消', () {
      expect(
        NotificationService.expireIdsToCancel([1, 2, 3], [1, 2, 3]),
        isEmpty,
      );
    });
  });

  group('逾期补发（到期日 < 今天且未提醒）', () {
    final today = DateTime(2026, 12, 27);

    test('昨天过期 → 补「已逾期 1 天」', () {
      expect(NotificationService.overdueDays(DateTime(2026, 12, 26), today), 1);
    });

    test('窗口边界：第 30 天仍补，第 31 天起不再补（避免陈年过期刷屏）', () {
      expect(NotificationService.overdueDays(DateTime(2026, 11, 27), today), 30);
      expect(NotificationService.overdueDays(DateTime(2026, 11, 26), today), isNull);
    });

    test('今天到期不算逾期（走正常的当天即时提醒）', () {
      expect(NotificationService.overdueDays(DateTime(2026, 12, 27), today), isNull);
    });

    test('未来到期不补发', () {
      expect(NotificationService.overdueDays(DateTime(2026, 12, 28), today), isNull);
    });
  });

  group('即时提醒当天去重', () {
    test('同一天二次启动不再重复发', () {
      expect(
        NotificationService.shouldSendImmediateReminders('2026-12-27', '2026-12-27'),
        isFalse,
      );
    });

    test('没发过 / 昨天发过 → 今天要发', () {
      expect(NotificationService.shouldSendImmediateReminders(null, '2026-12-27'), isTrue);
      expect(
        NotificationService.shouldSendImmediateReminders('2026-12-26', '2026-12-27'),
        isTrue,
      );
    });
  });

  group('借出到期提醒文案（括号里是到期日，不是提醒日）', () {
    final due = DateTime(2026, 12, 27);

    test('到期前 2 天：括号写到期日 12月27日，不写提醒日 12月25日', () {
      final body = NotificationService.loanReminderBody(
        itemName: '电钻',
        borrowerName: '张三',
        due: due,
        daysAhead: 2,
      );
      expect(body, contains('2 天后到期'));
      expect(body, contains('12月27日'));
      expect(body, isNot(contains('12月25日')));
      expect(body, contains('张三'));
    });

    test('到期当天：今天到期', () {
      final body = NotificationService.loanReminderBody(
        itemName: '电钻',
        borrowerName: '张三',
        due: due,
        daysAhead: 0,
      );
      expect(body, contains('今天到期'));
      expect(body, contains('张三'));
    });

    test('借用人快照为空时兜底「借用人」，不出现 null', () {
      final body = NotificationService.loanReminderBody(
        itemName: '电钻',
        borrowerName: null,
        due: due,
        daysAhead: 2,
      );
      expect(body, isNot(contains('null')));
      expect(body, contains('借用人'));
    });
  });

  group('借出提醒重装后自愈（启动按服务端借单全量重排）', () {
    const time = TimeOfDay(hour: 9, minute: 0);
    final due = DateTime(2026, 12, 27);

    ItemLoan loan({
      required String status,
      DateTime? dueDate,
      String borrower = '张三',
    }) =>
        ItemLoan(
          id: 'loan-1',
          houseId: 'h1',
          itemId: 'i1',
          itemName: '电钻',
          borrowerNameSnapshot: borrower,
          quantity: 1,
          returnedQuantity: 0,
          loanedAt: DateTime(2026, 12, 20),
          dueDate: dueDate,
          loanedBy: 'u1',
          status: status,
        );

    test('active 借单：重装后按到期日重排两条（提前 2 天 + 到期当天）', () {
      final plans =
          NotificationService.loanReminderPlan(loan(status: 'active', dueDate: due), time: time);
      expect(plans.length, 2);
      // 到期前 2 天那条排在 12-25 09:00，文案括号写到期日 12月27日
      expect(plans.first.when, DateTime(2026, 12, 25, 9, 0));
      expect(plans.first.body, contains('12月27日'));
      // 到期当天那条排在 12-27 09:00
      expect(plans.last.when, DateTime(2026, 12, 27, 9, 0));
      expect(plans.last.body, contains('今天到期'));
      // 两条 id 不同，互不覆盖
      expect(plans.first.id == plans.last.id, isFalse);
    });

    test('已归还 / 已取消的借单不再排（自愈不会复活旧提醒）', () {
      expect(
        NotificationService.loanReminderPlan(
            loan(status: 'returned', dueDate: due),
            time: time),
        isEmpty,
      );
      expect(
        NotificationService.loanReminderPlan(
            loan(status: 'cancelled', dueDate: due),
            time: time),
        isEmpty,
      );
    });

    test('没有到期日的借单不排', () {
      expect(
        NotificationService.loanReminderPlan(loan(status: 'active'), time: time),
        isEmpty,
      );
    });
  });
}
