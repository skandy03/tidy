import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'package:permission_handler/permission_handler.dart';
import 'package:android_intent_plus/android_intent.dart';
import '../api/api_client.dart';
import '../api/family_api.dart';
import '../api/houses_api.dart';
import '../api/items_api.dart';
import '../api/loans_api.dart';
import '../api/meta_api.dart';
import '../api/spaces_api.dart';
import '../models/models.dart';
import '../providers/settings_provider.dart';
import '../utils/maintenance_cycle.dart';
import '../utils/server_time.dart';
import '../utils/stable_hash.dart';
import '../main.dart';
import '../utils/prefs_namespace.dart';

class NotificationService {
  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;
  NotificationService._internal();

  final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();

  bool _initialized = false;

  void Function(String title, String body, String type, String? itemId)? onNotificationSent;

  /// 检查是否允许发送通知（Android 13+ 需要运行时权限）
  Future<bool> _canPostNotifications() async {
    if (Platform.isAndroid) {
      final status = await Permission.notification.status;
      return status.isGranted;
    }
    return true;
  }

  /// 检查是否可以 schedule exact alarm（Android 12+ 需要 SCHEDULE_EXACT_ALARM）
  Future<bool> _canScheduleExactAlarms() async {
    if (Platform.isAndroid) {
      final status = await Permission.scheduleExactAlarm.status;
      return status.isGranted;
    }
    return true;
  }

  /// 打开系统设置页让用户开启“闹钟与提醒”权限。
  /// v1.14.2 R22：失败不再静默吞，返回 false 并记录手动路径供调用方提示。
  Future<bool> openExactAlarmSettings() async {
    try {
      const intent = AndroidIntent(
        action: 'android.settings.REQUEST_SCHEDULE_EXACT_ALARM',
        data: 'package:com.tidy.app',
      );
      await intent.launch();
      return true;
    } catch (e) {
      debugPrint('精确闹钟设置跳转失败，请手动打开：系统设置 → 应用 → 简物 Tidy → 闹钟与提醒；$e');
      return false;
    }
  }

  Future<void> init() async {
    if (_initialized) return;

    try {
      tz.initializeTimeZones();
      // v1.13.8 第 9 项 9.5：显式设本地时区，否则 tz.local 默认 UTC，
      // 「每日 8:00 汇总」实际按北京时间 16:00 触发
      try {
        tz.setLocalLocation(tz.getLocation('Asia/Shanghai'));
      } catch (_) {
        // 时区表缺失时退回系统默认，不阻塞通知初始化
      }

      const AndroidInitializationSettings initializationSettingsAndroid =
          AndroidInitializationSettings('@mipmap/launcher_icon');

      const InitializationSettings initializationSettings =
          InitializationSettings(
        android: initializationSettingsAndroid,
      );

      await _notificationsPlugin.initialize(
        initializationSettings,
        onDidReceiveNotificationResponse: _handleNotificationTap,
      );

      _initialized = true;
    } catch (_) {
    // 失败不阻塞主流程
    }
  }

  void _handleNotificationTap(NotificationResponse response) async {
    navigatorKey.currentState?.pushNamed('/notifications');
  }

  Future<void> scheduleExpireNotification(
    int notificationId,
    String itemName,
    DateTime notificationTime,
    String body,
  ) async {
    try {
      if (!_initialized) {
        await init();
      }

      if (!_initialized) {
        return;
      }

      final scheduledUtcTime = notificationTime.toUtc();

      final scheduledTime = tz.TZDateTime.from(scheduledUtcTime, tz.UTC);
      final now = tz.TZDateTime.now(tz.UTC);
      

      if (scheduledTime.isBefore(now)) {
        return;
      }

      // v1.13.13 第 13 项（A3 定稿）：四处通知的 visibility 一律 private——
      // 锁屏只显示应用名与通用提示，解锁后可见正文；铃声/角标/下拉通知栏不变。
      const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
        'expire_reminder_channel',
        '过期提醒',
        channelDescription: '物品过期提醒通知',
        importance: Importance.high,
        priority: Priority.high,
        enableVibration: true,
        visibility: NotificationVisibility.private,
        icon: '@mipmap/launcher_icon',
        largeIcon: DrawableResourceAndroidBitmap('@mipmap/launcher_icon'),
        ongoing: false,
        autoCancel: true,
        category: AndroidNotificationCategory.reminder,
      );

      const NotificationDetails notificationDetails =
          NotificationDetails(android: androidDetails);

      // Android 12+ 精确闹钟需要 SCHEDULE_EXACT_ALARM 权限；
      // 无权限时使用 inexact 模式降级，避免 SecurityException 导致闪退。
      final canScheduleExact = await _canScheduleExactAlarms();
      final scheduleMode = canScheduleExact
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle;


      await _notificationsPlugin.zonedSchedule(
        notificationId,
        itemName,
        body,
        scheduledTime,
        notificationDetails,
        androidScheduleMode: scheduleMode,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );

    } catch (_) {
    // 失败不阻塞主流程
    }
  }

  /// v1.13.14 第 9 项：返回「是否真的发出去」——未授通知权限时返回 false，
  /// 调用方据此不写「今天发过了」标记，补授权后当天仍能补发。
  Future<bool> showNotification(int notificationId, String title, String body) async {
    try {
      if (!_initialized) {
        await init();
      }

      if (!_initialized) {
        return false;
      }

      const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
        'expire_reminder_channel',
        '过期提醒',
        channelDescription: '物品过期提醒通知',
        importance: Importance.high,
        priority: Priority.high,
        enableVibration: true,
        visibility: NotificationVisibility.private,
        icon: '@mipmap/launcher_icon',
        largeIcon: DrawableResourceAndroidBitmap('@mipmap/launcher_icon'),
        ongoing: false,
        autoCancel: true,
        category: AndroidNotificationCategory.reminder,
      );

      const NotificationDetails notificationDetails =
          NotificationDetails(android: androidDetails);

      // Android 13+ 发送通知前检查权限，未授权时静默跳过避免异常
      if (!await _canPostNotifications()) {
        return false;
      }

      await _notificationsPlugin.show(
        notificationId,
        title,
        body,
        notificationDetails,
      );

      onNotificationSent?.call(title, body, 'expire', null);
      return true;

    } catch (_) {
    // 失败不阻塞主流程
      return false;
    }
  }

  Future<void> testNotification() async {
    await showNotification(9999, '测试通知', '这是一条即时测试通知');
  }

  Future<void> testScheduledNotification() async {
    final scheduledTime = DateTime.now().add(const Duration(seconds: 10));
    await scheduleExpireNotification(8888, '测试定时通知', scheduledTime, '10秒后触发');
  }

  Future<void> cancelNotification(int notificationId) async {
    try {
      await _notificationsPlugin.cancel(notificationId);
    } catch (_) {
    // 失败不阻塞主流程
    }
  }

  // ==================== v1.11.0 B：借出到期提醒（§3.4 通路②，复用现有提醒能力，不新增通道） ====================

  /// 借出到期提醒偏移（天）：到期前 2 天与到期当天各一条。
  static const List<int> loanReminderOffsets = [2, 0];

  /// 通知 ID 注册表（id → 派生键）：v1.13.13 第 13 项（F3）碰撞兜底。
  /// 32 位截断哈希在大量 id 下仍有碰撞面；派生时与已占用 id 查重，冲突按「键#盐」重算。
  static final Map<int, String> _notificationIdOwner = <int, String>{};

  /// 通知 ID 派生（v1.13.13 第 13 项）：稳定键的 32 位 SHA-256 截断 + offset，
  /// 并与已占用的通知 id 查重（冲突递增盐）。不再用 `String.hashCode`
  /// （Dart 不保证跨进程稳定，且线性同余在大量 id 上碰撞面大——两条通知撞成同一 id 会互相顶掉）。
  static int notificationIdFor(String key, int offset) {
    var salt = 0;
    while (true) {
      final seed = salt == 0 ? key : '$key#$salt';
      final id = (stableHash32(seed) + offset) & 0x7FFFFFFF;
      final owner = _notificationIdOwner[id];
      if (owner == null || owner == key) {
        _notificationIdOwner[id] = key;
        return id;
      }
      salt++;
      if (salt > 64) return id; // 理论上到不了：64 次盐仍冲突
    }
  }

  /// 借出到期提醒排程计划（v1.13.11 第 11 项：从 `rescheduleLoanReminder` 抽出的纯数据，
  /// 让「重装后按服务端借单自愈重排」与文案可单测）。
  /// 只对「active 且有到期日」的借单出计划——已归还/已取消/无到期日不排。
  static List<LoanReminderPlan> loanReminderPlan(
    ItemLoan loan, {
    List<int> offsets = loanReminderOffsets,
    required TimeOfDay time,
  }) {
    final due = loan.dueDate;
    if (due == null || !loan.isActive) return const <LoanReminderPlan>[];
    final itemName = loan.itemName ?? '借出物品';
    final plans = <LoanReminderPlan>[];
    for (final offset in offsets) {
      final d = due.subtract(Duration(days: offset));
      plans.add(LoanReminderPlan(
        id: notificationIdFor('loan:${loan.id}', offset),
        when: DateTime(d.year, d.month, d.day, time.hour, time.minute),
        body: loanReminderBody(
          itemName: itemName,
          borrowerName: loan.borrowerNameSnapshot,
          due: due,
          daysAhead: due.difference(d).inDays,
        ),
      ));
    }
    return plans;
  }

  /// 排一条借出到期提醒（复用 zonedSchedule 与精确闹钟降级；失败不阻塞主流程）。
  Future<void> scheduleLoanReminder(
    int notificationId,
    String title,
    DateTime when,
    String body,
  ) async {
    try {
      if (!_initialized) {
        await init();
      }
      if (!_initialized) {
        return;
      }
      final scheduledTime = tz.TZDateTime.from(when.toUtc(), tz.UTC);
      if (!scheduledTime.isAfter(tz.TZDateTime.now(tz.UTC))) {
        return;
      }
      const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
        'expire_reminder_channel',
        '过期提醒',
        channelDescription: '物品过期提醒通知',
        importance: Importance.high,
        priority: Priority.high,
        enableVibration: true,
        visibility: NotificationVisibility.private,
        icon: '@mipmap/launcher_icon',
        largeIcon: DrawableResourceAndroidBitmap('@mipmap/launcher_icon'),
        ongoing: false,
        autoCancel: true,
        category: AndroidNotificationCategory.reminder,
      );
      const NotificationDetails notificationDetails =
          NotificationDetails(android: androidDetails);
      final canScheduleExact = await _canScheduleExactAlarms();
      final scheduleMode = canScheduleExact
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle;
      await _notificationsPlugin.zonedSchedule(
        notificationId,
        title,
        body,
        scheduledTime,
        notificationDetails,
        androidScheduleMode: scheduleMode,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
    } catch (_) {
      // 失败不阻塞主流程
    }
  }

  /// 按借出单重排到期提醒：重排前先 cancel 旧 id，避免重复。
  /// 与现有过期提醒共用「提醒总开关 enableExpireNotification + 时段」；
  /// 借出模块总开关关掉时由调用方（入口卡/列表页）跳过。
  Future<void> rescheduleLoanReminder(ItemLoan loan, SettingsProvider settings) async {
    await cancelLoanReminder(loan.id);
    if (!settings.enableExpireNotification) return;
    for (final plan in loanReminderPlan(loan,
        time: settings.expireNotificationTime)) {
      await scheduleLoanReminder(plan.id, '借出到期提醒', plan.when, plan.body);
    }
  }

  /// 取消某借出单的全部到期提醒（归还 / 取消 / 延期重排前调用）。
  Future<void> cancelLoanReminder(String loanId) async {
    for (final offset in loanReminderOffsets) {
      await cancelNotification(notificationIdFor('loan:$loanId', offset));
    }
  }

  /// 批量重排：列表页加载后调用，保证每笔 active 借出都按当前到期日排好。
  Future<void> refreshLoanReminders(
      List<ItemLoan> loans, SettingsProvider settings) async {
    for (final loan in loans) {
      await rescheduleLoanReminder(loan, settings);
    }
  }

  Future<void> cancelAllNotifications() async {
    try {
      await _notificationsPlugin.cancelAll();
    } catch (_) {
    // 失败不阻塞主流程
    }
  }

  /// 「过期提醒」属性 id 只与元数据有关，与物品无关：
  /// 之前每个物品都请求一次 listAttributes()，弱网下 N 件物品 = N 次串行请求，
  /// 启动时能卡几分钟。改为每个批次只查一次，把结果传下去。
  Future<String?> _findExpireReminderAttributeId(MetaApi metaApi) async {
    try {
      final attrs = await metaApi.listAttributes();
      final matched = attrs.where((a) => a.name == '过期提醒').toList();
      return matched.isEmpty ? null : matched.first.id;
    } catch (_) {
      return null;
    }
  }

  Future<int?> _getItemExpireReminderOffset(
    ItemsApi itemsApi,
    String? expireReminderAttributeId,
    String itemId,
  ) async {
    if (expireReminderAttributeId == null) return null;

    final itemAttrs = await itemsApi.listAttributes(itemId);
    final matched = itemAttrs
        .where((a) => a.attributeId == expireReminderAttributeId)
        .toList();
    if (matched.isEmpty) return null;

    return int.tryParse(matched.first.value ?? '');
  }

  Future<void> checkAndScheduleExpireReminders(
    ApiClient api,
    SettingsProvider settingsProvider,
  ) async {
    try {
      if (!settingsProvider.enableExpireNotification) {
        await cancelAllNotifications();
        // 总开关关掉时排程全撤，对账表也清空（否则下次打开会误 cancel 新排的 id）
        await _reconcileExpireSchedule(const <int>{});
        return;
      }


      await init();

      final now = DateTime.now();
      final scheduled = <int>{};
      // v1.13.15 M15：保修 / 维护开关真正门控逐件排程（此前只门控每日汇总）；
      // 关掉后下方计划为空，_reconcileExpireSchedule 会把已排的旧提醒撤掉。
      final includeWarranty = settingsProvider.summaryIncludeWarranty;
      final includeMaintenance = settingsProvider.summaryIncludeMaintenance;
      final notificationTime = TimeOfDay(
        hour: settingsProvider.expireNotificationTime.hour,
        minute: settingsProvider.expireNotificationTime.minute,
      );

      final housesApi = HousesApi(api);
      final itemsApi = ItemsApi(api);
      final metaApi = MetaApi(api);
      final spacesApi = SpacesApi(api);
      final houses = await housesApi.list();

      final expireReminderAttributeId = await _findExpireReminderAttributeId(metaApi);

      for (final house in houses) {
        // v1.13.14 第 9 项：垃圾桶 / 回收站里的物品不排提醒
        final trashIds = trashSpaceIdsOf(await spacesApi.list(houseId: house.id));
        final allItems = (await itemsApi.list(houseId: house.id))
            .where((item) => !isTrashedItem(item, trashIds))
            .toList();
        final items = allItems.where((item) => item.expireDate != null).toList();
        // 保修 / 维护计划要用的动态属性：整屋一次拉取，避免逐物品 N+1
        final attrsByItem = await _loadHouseAttrs(itemsApi, house.id);


        for (final item in items) {
          if (item.expireDate == null) continue;


          final itemOffset =
              await _getItemExpireReminderOffset(itemsApi, expireReminderAttributeId, item.id);
          final offsets = List<int>.from(settingsProvider.expireWarningOffsets);
          if (itemOffset != null && itemOffset >= 0 && !offsets.contains(itemOffset)) {
            offsets.add(itemOffset);
            offsets.sort();
          }

          for (final offset in offsets) {
            final reminderDate = item.expireDate!.subtract(Duration(days: offset));

            DateTime notificationDateTime = DateTime(
              reminderDate.year,
              reminderDate.month,
              reminderDate.day,
              notificationTime.hour,
              notificationTime.minute,
            );


            if (notificationDateTime.isBefore(now)) {
              continue;
            }

            final notificationId = _generateNotificationId(item.id, offset);
            final isWarranty = item.customAttributes == 'warranty';
            final suffix = isWarranty ? '过保' : '过期';
            final body = offset == 0
                ? '今天$suffix，请及时处理'
                : '将在 $offset 天后$suffix';

            await scheduleExpireNotification(
              notificationId,
              item.name,
              notificationDateTime,
              body,
            );
            scheduled.add(notificationId);
          }
        }

        // v1.13.14 第 9 项：保修到期 / 周期维护到期——同一套偏移、文案与稳定 id，
        // 与过期提醒共用同一份对账表（取消/改期同样走全量对账）。
        for (final item in allItems) {
          final warrantyPlans = !includeWarranty
              ? const <ReminderPlan>[]
              : warrantyReminderPlan(
                  item,
                  offsets: settingsProvider.expireWarningOffsets,
                  time: notificationTime,
                );
          final warrantyDays = <DateTime>{
            for (final p in warrantyPlans)
              DateTime(p.when.year, p.when.month, p.when.day),
          };
          for (final plan in warrantyPlans) {
            if (plan.when.isBefore(now)) continue;
            await scheduleExpireNotification(
                plan.id, plan.title, plan.when, plan.body);
            scheduled.add(plan.id);
          }
          final maintenancePlans = !includeMaintenance
              ? const <ReminderPlan>[]
              : maintenanceReminderPlan(
                  item,
                  attrsByItem[item.id] ?? const <String, String>{},
                  offsets: settingsProvider.expireWarningOffsets,
                  time: notificationTime,
                );
          for (final plan in maintenancePlans) {
            // 去重：同一物品同一天已排保修提醒时不再排维护提醒
            final day = DateTime(plan.when.year, plan.when.month, plan.when.day);
            if (warrantyDays.contains(day)) continue;
            if (plan.when.isBefore(now)) continue;
            await scheduleExpireNotification(
                plan.id, plan.title, plan.when, plan.body);
            scheduled.add(plan.id);
          }
        }
      }

      // v1.13.11 第 11 项（F3）：全量对账——上次排过、这次不再需要的 id 一律 cancel
      // （物品已删 / 偏移被关掉 / 到期日改到更远），旧提醒不再照响旧文案。
      await _reconcileExpireSchedule(scheduled);

    } catch (_) {
    // 失败不阻塞主流程
    }
  }

  static const String _keyLastImmediateNotificationDate = 'last_immediate_notification_date';

  Future<void> checkAndSendImmediateReminders(
    ApiClient api,
    SettingsProvider settingsProvider,
  ) async {
    try {
      if (!settingsProvider.enableExpireNotification) {
        return;
      }

      final now = DateTime.now();
      final todayStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

      final prefs = await NamespacedPrefs.getInstance();
      final lastSentDate = prefs.getString(_keyLastImmediateNotificationDate);
      if (!shouldSendImmediateReminders(lastSentDate, todayStr)) {
        return;
      }


      final housesApi = HousesApi(api);
      final itemsApi = ItemsApi(api);
      final metaApi = MetaApi(api);
      final spacesApi = SpacesApi(api);
      final houses = await housesApi.list();

      final expireReminderAttributeId = await _findExpireReminderAttributeId(metaApi);

      int notificationCount = 0;

      for (final house in houses) {
        // v1.13.14 第 9 项：垃圾桶 / 回收站里的物品不再弹提醒
        final trashIds = trashSpaceIdsOf(await spacesApi.list(houseId: house.id));
        final allItems = (await itemsApi.list(houseId: house.id))
            .where((item) => !isTrashedItem(item, trashIds))
            .toList();
        final items = allItems.where((item) => item.expireDate != null).toList();
        final attrsByItem = await _loadHouseAttrs(itemsApi, house.id);


        for (final item in items) {
          if (item.expireDate == null) continue;

          final itemOffset =
              await _getItemExpireReminderOffset(itemsApi, expireReminderAttributeId, item.id);
          final offsets = List<int>.from(settingsProvider.expireWarningOffsets);
          if (itemOffset != null && itemOffset >= 0 && !offsets.contains(itemOffset)) {
            offsets.add(itemOffset);
            offsets.sort();
          }

          for (final offset in offsets) {
            final reminderDate = item.expireDate!.subtract(Duration(days: offset));

            if (_isSameDay(reminderDate, now)) {
              final notificationId = _generateNotificationId(item.id, offset);
              final isWarranty = item.customAttributes == 'warranty';
              final suffix = isWarranty ? '过保' : '过期';
              final body = offset == 0
                  ? '今天$suffix，请及时处理'
                  : '将在 $offset 天后$suffix';

              // v1.13.14 第 9 项：只有真的弹出去才计数（未授权时不计）
              if (await showNotification(notificationId, item.name, body)) {
                notificationCount++;
              }
            }
          }

          // v1.13.11 第 11 项（F3）：逾期补发——到期日已过、但当天没开 App 没收到
          // 任何即时提醒的物品，启动时补一条「已逾期 N 天」；沿用当天去重标记，
          // 同一天二次启动不会重复弹。id 用负偏移避开与排程 id 撞车。
          final overdue = overdueDays(item.expireDate!, now);
          if (overdue != null) {
            final isWarranty = item.customAttributes == 'warranty';
            final suffix = isWarranty ? '过保' : '过期';
            if (await showNotification(
              _generateNotificationId(item.id, -1),
              item.name,
              '已$suffix $overdue 天，请及时处理',
            )) {
              notificationCount++;
            }
          }
        }

        // v1.13.14 第 9 项：保修 / 维护当天提醒（同一物品同一天只发一条）
        final notificationTime = TimeOfDay(
          hour: settingsProvider.expireNotificationTime.hour,
          minute: settingsProvider.expireNotificationTime.minute,
        );
        // v1.13.15 M15：与排程同口径——开关关掉则当天也不弹该类提醒
        final includeWarranty = settingsProvider.summaryIncludeWarranty;
        final includeMaintenance = settingsProvider.summaryIncludeMaintenance;
        for (final item in allItems) {
          final plans = <ReminderPlan>[
            if (includeWarranty)
              ...warrantyReminderPlan(item,
                  offsets: settingsProvider.expireWarningOffsets,
                  time: notificationTime),
            if (includeMaintenance)
              ...maintenanceReminderPlan(
                  item, attrsByItem[item.id] ?? const <String, String>{},
                  offsets: settingsProvider.expireWarningOffsets,
                  time: notificationTime),
          ];
          final seenDays = <DateTime>{};
          for (final plan in plans) {
            if (!_isSameDay(plan.when, now)) continue;
            final day = DateTime(plan.when.year, plan.when.month, plan.when.day);
            if (!seenDays.add(day)) continue;
            if (await showNotification(plan.id, plan.title, plan.body)) {
              notificationCount++;
            }
          }
        }
      }

      // v1.13.14 第 9 项：只有真的发出去才写「今天发过了」——未授通知权限时
      // 不吞掉当天的补发机会（补授权后同日重启仍会补发）。
      if (notificationCount > 0) {
        await prefs.setString(_keyLastImmediateNotificationDate, todayStr);
      }

    } catch (_) {
    // 失败不阻塞主流程
    }
  }

  bool _isSameDay(DateTime date1, DateTime date2) {
    return date1.year == date2.year &&
        date1.month == date2.month &&
        date1.day == date2.day;
  }

  int _generateNotificationId(String itemId, int offset) {
    // v1.13.13 第 13 项（F3）：hashCode → 稳定 SHA-256 截断 + 查重盐（见 notificationIdFor）
    return notificationIdFor('item:$itemId', offset);
  }

  // ==================== v1.13.11 第 11 项（F3）：提醒自愈与全量对账 ====================

  /// 上次排过的过期提醒 id（对账用：只留需要的，其余 cancel）。
  static const String keyScheduledExpireIds = 'expire_scheduled_ids';

  /// 逾期补发窗口：到期日 < 今天且逾期不超过 30 天才补一条「已逾期 N 天」。
  /// 更老的过期物品只在每日汇总里计数——否则一次启动会把几百件陈年过期全弹一遍。
  static const int overdueReissueMaxDays = 30;

  /// 对账：上次排过、这次不再需要的 id（物品已删 / 偏移被关掉 / 到期日改到更远）→ 取消。
  static List<int> expireIdsToCancel(
    Iterable<int> previous,
    Iterable<int> desired,
  ) {
    final keep = desired.toSet();
    return previous.where((id) => !keep.contains(id)).toSet().toList();
  }

  /// 逾期天数（>0 且在补发窗口内返回 N，否则 null）。
  static int? overdueDays(DateTime expireDate, DateTime today) {
    final d = DateTime(expireDate.year, expireDate.month, expireDate.day);
    final t = DateTime(today.year, today.month, today.day);
    final n = t.difference(d).inDays;
    if (n <= 0 || n > overdueReissueMaxDays) return null;
    return n;
  }

  /// 即时提醒当天去重（沿用 `last_immediate_notification_date`）。
  static bool shouldSendImmediateReminders(String? lastSentDate, String today) =>
      lastSentDate != today;

  /// 借出到期提醒文案。
  /// v1.13.11 修正：括号里此前是「提醒日」（到期日 − 偏移），到期前 2 天那条会写
  /// 「将在 2 天后到期（12月25日）」而实际到期是 12月27日 —— 改成到期日本身。
  static String loanReminderBody({
    required String itemName,
    required String? borrowerName,
    required DateTime due,
    required int daysAhead,
  }) {
    if (daysAhead <= 0) {
      return '「$itemName」今天到期，请提醒 ${borrowerName ?? '借用人'} 归还';
    }
    return '「$itemName」将在 $daysAhead 天后到期（${due.month}月${due.day}日），'
        '请提醒 ${borrowerName ?? '借用人'} 归还';
  }

  /// 全量对账过期提醒排程：只 cancel 不再需要的 id，不动借出提醒与每日汇总。
  Future<void> _reconcileExpireSchedule(Set<int> desired) async {
    try {
      final prefs = await NamespacedPrefs.getInstance();
      final previous = <int>[];
      final raw = prefs.getString(keyScheduledExpireIds);
      if (raw != null && raw.isNotEmpty) {
        final list = jsonDecode(raw);
        if (list is List) {
          for (final e in list) {
            final v = e is int ? e : int.tryParse('$e');
            if (v != null) previous.add(v);
          }
        }
      }
      for (final id in expireIdsToCancel(previous, desired)) {
        await cancelNotification(id);
      }
      await prefs.setString(keyScheduledExpireIds, jsonEncode(desired.toList()));
    } catch (_) {
      // 对账失败不阻塞主流程
    }
  }

  /// v1.7.26 D-6：由购买日期 + 保修月数算保修到期日（纯客户端，无服务端改动）。
  /// 未填全两项或物品本身走了 expireDate 保修标记时不返回，避免重复计数。
  static DateTime? _warrantyExpiry(Item item) {
    final purchase = item.purchaseDate;
    final months = item.warrantyMonths;
    if (purchase == null || months == null || months <= 0) return null;
    // 已用 expireDate 承载保修（customAttributes=='warranty'）的物品交给原逻辑，避免双算
    if (item.customAttributes == 'warranty' || item.expireDate != null) return null;
    final monthIndex = purchase.month - 1 + months;
    final year = purchase.year + monthIndex ~/ 12;
    final month = monthIndex % 12 + 1;
    final day = purchase.day > 28
        ? 28 // 规避大小月溢出（2 月 30 日等），与常见保修口径一致
        : purchase.day;
    return DateTime(year, month, day);
  }

  // ==================== v1.13.14 第 9 项：保修 / 维护提醒计划 ====================

  /// 垃圾桶 / 回收站空间 id 集合（里面的物品不再排提醒）。
  static Set<String> trashSpaceIdsOf(Iterable<Space> spaces) => {
        for (final s in spaces)
          if (s.type == 'trash' || s.type == 'recycle') s.id,
      };

  /// 物品是否躺在垃圾桶 / 回收站里。
  static bool isTrashedItem(Item item, Set<String> trashSpaceIds) =>
      trashSpaceIds.contains(item.spaceId);

  /// 保修到期提醒计划：沿用过期提醒的偏移与稳定 id 派生，
  /// 键加 `warranty:` 前缀，避免与 `item:` / `loan:` 撞车。
  static List<ReminderPlan> warrantyReminderPlan(
    Item item, {
    required List<int> offsets,
    required TimeOfDay time,
  }) {
    final end = _warrantyExpiry(item);
    if (end == null) return const <ReminderPlan>[];
    return _dateReminderPlans(
      item: item,
      dueDate: end,
      offsets: offsets,
      time: time,
      keyPrefix: 'warranty',
      label: '保修',
    );
  }

  /// 周期维护提醒计划：下次维护日 = 上次完成日（或购买日 / 创建日）+ 周期。
  static List<ReminderPlan> maintenanceReminderPlan(
    Item item,
    Map<String, String> attrs, {
    required List<int> offsets,
    required TimeOfDay time,
  }) {
    final next = nextMaintenanceDate(item, attrs);
    if (next == null) return const <ReminderPlan>[];
    final label = maintenanceIntervalLabel(attrs[maintenanceIntervalKey]);
    return _dateReminderPlans(
      item: item,
      dueDate: next,
      offsets: offsets,
      time: time,
      keyPrefix: 'maintenance',
      label: '维护（$label）',
    );
  }

  static List<ReminderPlan> _dateReminderPlans({
    required Item item,
    required DateTime dueDate,
    required List<int> offsets,
    required TimeOfDay time,
    required String keyPrefix,
    required String label,
  }) {
    final plans = <ReminderPlan>[];
    for (final offset in offsets) {
      final d = dueDate.subtract(Duration(days: offset));
      plans.add(ReminderPlan(
        id: notificationIdFor('$keyPrefix:${item.id}', offset),
        title: item.name,
        body: offset == 0 ? '今天$label到期，请及时处理' : '将在 $offset 天后$label到期',
        when: DateTime(d.year, d.month, d.day, time.hour, time.minute),
      ));
    }
    return plans;
  }

  /// 整屋动态属性一次拉取（失败返回空表，不阻塞排程）。
  Future<Map<String, Map<String, String>>> _loadHouseAttrs(
    ItemsApi itemsApi,
    String houseId,
  ) async {
    final out = <String, Map<String, String>>{};
    try {
      final rows = await itemsApi.listAllAttributes(houseId: houseId);
      for (final a in rows) {
        out.putIfAbsent(a.itemId, () => <String, String>{})[a.attributeId] =
            a.value ?? '';
      }
    } catch (_) {
      // 批量属性失败时退化为「无维护计划」，不影响过期提醒
    }
    return out;
  }

  // ==================== C 项：每日巡检汇总推送（v1.7.14） ====================

  /// 每日汇总固定通知 id（唯一，重排前先取消旧调度）。
  static const int dailySummaryNotificationId = 860001;
  static const String _keyLastSummaryBody = 'daily_summary_last_body';
  // v1.13.15 G17：每日汇总调度时刻指纹——只改 hour/minute、文案不变时也要重排。
  static const String _keyLastSummaryHour = 'daily_summary_last_hour';
  static const String _keyLastSummaryMinute = 'daily_summary_last_minute';

  /// v1.13.9 第 8 项：调度时区版本号。v1.13.8 把汇总时区从 UTC 改成 Asia/Shanghai 后，
  /// 存量用户的 body 与「已排程」标记都没变，unchanged 短路导致永远不重排、仍按旧时区响。
  /// 版本号不一致时无视 unchanged 强制 cancel + 重排，并写回版本号（一次性迁移）。
  static const String _keySummaryTzVersion = 'daily_summary_tz_version';
  static const String _summaryTzVersion = 'Asia/Shanghai';

  /// 纯函数：每日汇总是否需要（重新）调度。抽出以便单测覆盖版本号迁移与短路优化。
  /// v1.13.15 G17：增加 hour/minute 指纹比较——改汇总时刻但文案不变时也要重排。
  static bool shouldRescheduleDailySummary({
    required String? storedBody,
    required String? storedTzVersion,
    required String body,
    required bool alreadyScheduled,
    int? storedHour,
    int? storedMinute,
    int? hour,
    int? minute,
  }) =>
      storedTzVersion != _summaryTzVersion ||
      storedBody != body ||
      !alreadyScheduled ||
      (hour != null && storedHour != hour) ||
      (minute != null && storedMinute != minute);

  /// 每日重复调度：每天 [hour]:[minute] 弹一条汇总。
  /// 用 matchDateTimeComponents.time 让插件每天重复；重排前取消旧 id。
  /// 注意：通知文案在调度时刻固定（本地通知的固有限制），计数为「上次打开
  /// App 时」的快照，文案已注明以 App 内为准。
  Future<void> scheduleDailySummary({
    required int hour,
    required int minute,
    required String body,
  }) async {
    try {
      if (!_initialized) await init();
      if (!_initialized) return;

      final now = tz.TZDateTime.now(tz.local);
      var scheduled = tz.TZDateTime(
        tz.local, now.year, now.month, now.day, hour, minute,
      );
      if (!scheduled.isAfter(now)) {
        scheduled = scheduled.add(const Duration(days: 1));
      }

      final prefs = await NamespacedPrefs.getInstance();
      // v1.13.9 第 8 项：时区版本号不一致（存量用户首次升级）时无视 unchanged 强制重排
      final needsSchedule = shouldRescheduleDailySummary(
        storedBody: prefs.getString(_keyLastSummaryBody),
        storedTzVersion: prefs.getString(_keySummaryTzVersion),
        body: body,
        alreadyScheduled: await _isDailySummaryScheduled(),
        storedHour: prefs.getInt(_keyLastSummaryHour),
        storedMinute: prefs.getInt(_keyLastSummaryMinute),
        hour: hour,
        minute: minute,
      );
      if (!needsSchedule) return; // 内容与调度都没变，不重排（减少无谓 alarm 重建）

      await _notificationsPlugin.cancel(dailySummaryNotificationId);

      const AndroidNotificationDetails androidDetails =
          AndroidNotificationDetails(
        'daily_summary_channel',
        '每日巡检汇总',
        channelDescription: '每天一条过期/库存概括通知',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
        enableVibration: true,
        visibility: NotificationVisibility.private,
        icon: '@mipmap/launcher_icon',
        largeIcon: DrawableResourceAndroidBitmap('@mipmap/launcher_icon'),
        autoCancel: true,
        category: AndroidNotificationCategory.reminder,
      );
      const NotificationDetails details =
          NotificationDetails(android: androidDetails);

      final canScheduleExact = await _canScheduleExactAlarms();
      final scheduleMode = canScheduleExact
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle;

      await _notificationsPlugin.zonedSchedule(
        dailySummaryNotificationId,
        '今日巡检',
        body,
        scheduled,
        details,
        androidScheduleMode: scheduleMode,
        matchDateTimeComponents: DateTimeComponents.time,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );

      await prefs.setString(_keyLastSummaryBody, body);
      await prefs.setString(_keySummaryTzVersion, _summaryTzVersion);
      await prefs.setInt(_keyLastSummaryHour, hour);
      await prefs.setInt(_keyLastSummaryMinute, minute);
    } catch (_) {
      // 失败不阻塞主流程
    }
  }

  Future<void> cancelDailySummary() async {
    try {
      await _notificationsPlugin.cancel(dailySummaryNotificationId);
      final prefs = await NamespacedPrefs.getInstance();
      await prefs.remove(_keyLastSummaryBody);
      await prefs.remove(_keySummaryTzVersion);
      await prefs.remove(_keyLastSummaryHour);
      await prefs.remove(_keyLastSummaryMinute);
    } catch (_) {
      // 失败不阻塞主流程
    }
  }

  /// 插件层是否已挂 dailySummaryNotificationId 的调度（用于跳过无谓重排）。
  Future<bool> _isDailySummaryScheduled() async {
    try {
      final pending =
          await _notificationsPlugin.pendingNotificationRequests();
      return pending.any((p) => p.id == dailySummaryNotificationId);
    } catch (_) {
      return false;
    }
  }

  /// 编排：读设置 → 统计计数 → 调度或取消。
  /// 启动时 fire-and-forget 调用；设置页开关/改时间时同步调用。
  ///
  /// 计数口径（全部标注以 App 内为准）：
  /// - 即将过期：expireDate 在 expiringThresholdDays 天内（缓存阈值）
  /// - 低库存：quantity ≤ 每物品动态属性 _low_stock_threshold
  /// - 待耗尽：quantity ≤ 1
  Future<void> refreshDailySummarySchedule(
    ApiClient api,
    SettingsProvider settings,
  ) async {
    try {
      if (!settings.enableDailySummary) {
        await cancelDailySummary();
        return;
      }

      final housesApi = HousesApi(api);
      final itemsApi = ItemsApi(api);
      final spacesApi = SpacesApi(api);
      final houses = await housesApi.list();

      int expiring = 0;
      int lowStock = 0;
      int depleting = 0;
      int warrantySoon = 0; // v1.7.26 D-6：保修到期（ purchaseDate + warrantyMonths ）
      int maintenanceSoon = 0; // v1.12.0 D2：周期维护 / 电池提醒
      final now = DateTime.now();
      final thresholdEnd =
          now.add(Duration(days: settings.expiringThresholdDays));
      final today = DateTime(now.year, now.month, now.day);

      for (final house in houses) {
        // v1.13.14 第 9 项：垃圾桶 / 回收站里的物品不计入巡检汇总
        final trashIds = trashSpaceIdsOf(await spacesApi.list(houseId: house.id));
        final items = (await itemsApi.list(houseId: house.id))
            .where((it) => !isTrashedItem(it, trashIds))
            .toList();
        // 物品过多时跳过动态属性统计（属性为逐物品请求，N+1 成本高）：
        // 通知文案自动省略该段，其余计数不受影响。
        // v1.8.1 F4：内容开关关掉的维度同样跳过统计；v1.12.0 D2 维护不依赖库存开关。
        final fetchAttrs =
            items.length <= 300 && settings.summaryIncludeStock;
        final fetchMaintenance =
            items.length <= 300 && settings.summaryIncludeMaintenance;
        for (final item in items) {
          final ed = item.expireDate;
          if (settings.summaryIncludeExpiry &&
              ed != null &&
              !ed.isBefore(today) &&
              !ed.isAfter(thresholdEnd)) {
            expiring++;
          }
          if (settings.summaryIncludeStock && item.quantity <= 1) depleting++;
          // v1.7.26 D-6：保修到期日落在阈值窗口内则计入
          final warrantyEnd = _warrantyExpiry(item);
          final warrantyHit = settings.summaryIncludeWarranty &&
              warrantyEnd != null &&
              !warrantyEnd.isBefore(today) &&
              !warrantyEnd.isAfter(thresholdEnd);
          if (warrantyHit) warrantySoon++;
          // 两个维度共用一次 listAttributes，避免同一物品重复请求；
          // 两个开关都关时完全不发 listAttributes 请求。
          if (fetchAttrs || fetchMaintenance) {
            final rows = await itemsApi.listAttributes(item.id);
            final attrMap = <String, String>{
              for (final a in rows) a.attributeId: a.value ?? '',
            };
            if (fetchAttrs) {
              final t = int.tryParse(attrMap['_low_stock_threshold'] ?? '');
              if (t != null && item.quantity <= t) lowStock++;
            }
            // 去重：同一物品同日已有保修提醒则不再计维护（优先保修）
            if (fetchMaintenance &&
                !warrantyHit &&
                isMaintenanceDue(
                  item,
                  attrMap,
                  now: now,
                  thresholdDays: settings.expiringThresholdDays,
                )) {
              maintenanceSoon++;
            }
          }
        }
      }

      // A 组：家庭动态段（默认关）——对每个 house best-effort 统计 24h 内条数；
      // 请求失败跳过该段，不影响其余计数（对齐「失败不阻塞主流程」）。
      int activityCount = 0;
      if (settings.summaryIncludeActivity) {
        final familyApi = FamilyApi(api);
        final since = now.subtract(const Duration(hours: 24));
        for (final house in houses) {
          try {
            final logs = await familyApi.activity(house.id, limit: 100);
            for (final log in logs) {
              final t = parseServerTime(log['created_at']?.toString());
              if (t != null && t.isAfter(since)) activityCount++;
            }
          } catch (_) {
            // 单个 house 拉取失败跳过
          }
        }
      }

      // v1.11.0 §3.5：借出待还段（默认关）——双重门控：巡检开关 + 模块总开关，
      // 任一关都不拉 loans 请求（对齐 summaryIncludeStock 的短路省请求做法）。
      // 只统计逾期未还（due_date < 本地今天 且 status=active），不把在借都算进去。
      int overdueLoans = 0;
      if (settings.summaryIncludeLoans && settings.enableLoans) {
        final loansApi = LoansApi(api);
        final today = DateTime(now.year, now.month, now.day);
        for (final house in houses) {
          try {
            final loans = await loansApi.list(house.id, status: 'active');
            for (final l in loans) {
              final dd = l.dueDate;
              if (dd != null && dd.isBefore(today)) overdueLoans++;
            }
          } catch (_) {
            // 单个 house 拉取失败跳过
          }
        }
      }

      final parts = <String>[
        if (settings.summaryIncludeExpiry && expiring > 0)
          '即将过期 $expiring 件',
        if (settings.summaryIncludeWarranty && warrantySoon > 0)
          '保修将至 $warrantySoon 件',
        if (settings.summaryIncludeMaintenance && maintenanceSoon > 0)
          '维护将至 $maintenanceSoon 件',
        // v1.11.9 改动 4：措辞改「建议补货」，与购物清单（家庭共享联动）区分，
        // 避免用户误以为已进共享清单。
        if (settings.summaryIncludeStock && lowStock > 0) '建议补货 $lowStock 件',
        if (settings.summaryIncludeStock && depleting > 0)
          '待耗尽 $depleting 件',
        if (settings.summaryIncludeActivity && activityCount > 0)
          '家庭动态 $activityCount 条',
        if (settings.summaryIncludeLoans && overdueLoans > 0)
          '借出待还 $overdueLoans 笔',
      ];
      final body = parts.isEmpty
          ? '各项指标正常，点击查看详情（以 App 内为准）'
          : '${parts.join(' · ')}（以 App 内为准）';

      await scheduleDailySummary(
        hour: settings.dailySummaryTime.hour,
        minute: settings.dailySummaryTime.minute,
        body: body,
      );
    } catch (_) {
      // 失败不阻塞主流程
    }
  }
}

/// v1.13.14 第 9 项：一条本地提醒的计划（纯数据，便于单测）。
class ReminderPlan {
  const ReminderPlan({
    required this.id,
    required this.title,
    required this.body,
    required this.when,
  });

  final int id;
  final String title;
  final String body;
  final DateTime when;
}

/// 借出到期提醒的一条排程（v1.13.11 第 11 项）。
/// 从 `rescheduleLoanReminder` 抽出纯数据，让「重装后自愈重排」与文案可单测。
class LoanReminderPlan {
  final int id;
  final DateTime when;
  final String body;

  const LoanReminderPlan({
    required this.id,
    required this.when,
    required this.body,
  });
}
