import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/services/notification_service.dart';

/// v1.13.9 第 8 项：每日汇总强制重排（调度时区版本号一次性迁移）。
///
/// v1.13.8 把汇总时区从 UTC 改成 Asia/Shanghai 后，存量用户的 body 与「已排程」
/// 标记都没变，unchanged 短路导致永远不重排、仍按旧时区响。修法：prefs 存时区版本号，
/// 不一致时无视 unchanged 强制 cancel + 重排，并写回版本号。
void main() {
  const body = '今日巡检：过期 1 件，临期 2 件';

  test('存量用户（无时区版本号）无视 unchanged 强制重排', () {
    expect(
      NotificationService.shouldRescheduleDailySummary(
        storedBody: body,
        storedTzVersion: null,
        body: body,
        alreadyScheduled: true,
      ),
      isTrue,
    );
  });

  test('旧版本号（如 UTC）强制重排', () {
    expect(
      NotificationService.shouldRescheduleDailySummary(
        storedBody: body,
        storedTzVersion: 'UTC',
        body: body,
        alreadyScheduled: true,
      ),
      isTrue,
    );
  });

  test('版本号与内容都一致且已排程时短路（减少无谓 alarm 重建）', () {
    expect(
      NotificationService.shouldRescheduleDailySummary(
        storedBody: body,
        storedTzVersion: 'Asia/Shanghai',
        body: body,
        alreadyScheduled: true,
      ),
      isFalse,
    );
  });

  test('文案变化或插件层未排程时仍需重排', () {
    expect(
      NotificationService.shouldRescheduleDailySummary(
        storedBody: '旧文案',
        storedTzVersion: 'Asia/Shanghai',
        body: body,
        alreadyScheduled: true,
      ),
      isTrue,
    );
    expect(
      NotificationService.shouldRescheduleDailySummary(
        storedBody: body,
        storedTzVersion: 'Asia/Shanghai',
        body: body,
        alreadyScheduled: false,
      ),
      isTrue,
    );
  });

  test('G17 改每日汇总时刻（hour/minute）也触发重排', () {
    expect(
      NotificationService.shouldRescheduleDailySummary(
        storedBody: body,
        storedTzVersion: 'Asia/Shanghai',
        body: body,
        alreadyScheduled: true,
        storedHour: 9,
        storedMinute: 0,
        hour: 10,
        minute: 0,
      ),
      isTrue,
    );
    expect(
      NotificationService.shouldRescheduleDailySummary(
        storedBody: body,
        storedTzVersion: 'Asia/Shanghai',
        body: body,
        alreadyScheduled: true,
        storedHour: 9,
        storedMinute: 30,
        hour: 9,
        minute: 0,
      ),
      isTrue,
    );
    expect(
      NotificationService.shouldRescheduleDailySummary(
        storedBody: body,
        storedTzVersion: 'Asia/Shanghai',
        body: body,
        alreadyScheduled: true,
        storedHour: 9,
        storedMinute: 0,
        hour: 9,
        minute: 0,
      ),
      isFalse,
    );
  });
}
