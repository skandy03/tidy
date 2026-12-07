import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:android_intent_plus/android_intent.dart';
import '../api/api_client.dart';
import '../api/houses_api.dart';
import '../api/items_api.dart';
import '../api/meta_api.dart';
import '../providers/settings_provider.dart';
import '../main.dart';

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

  /// 打开系统设置页让用户开启“闹钟与提醒”权限
  Future<void> openExactAlarmSettings() async {
    try {
      const intent = AndroidIntent(
        action: 'android.settings.REQUEST_SCHEDULE_EXACT_ALARM',
        data: 'package:com.tidy.app',
      );
      await intent.launch();
    } catch (e) {
    // 失败不阻塞主流程
    }
  }

  Future<void> init() async {
    if (_initialized) return;

    try {
      tz.initializeTimeZones();

      const AndroidInitializationSettings initializationSettingsAndroid =
          AndroidInitializationSettings('@mipmap/launcher_icon');

      const InitializationSettings initializationSettings =
          InitializationSettings(
        android: initializationSettingsAndroid,
      );

      final result = await _notificationsPlugin.initialize(
        initializationSettings,
        onDidReceiveNotificationResponse: _handleNotificationTap,
      );

      _initialized = true;
    } catch (e) {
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

      const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
        'expire_reminder_channel',
        '过期提醒',
        channelDescription: '物品过期提醒通知',
        importance: Importance.high,
        priority: Priority.high,
        enableVibration: true,
        visibility: NotificationVisibility.public,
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

    } catch (e, stackTrace) {
    // 失败不阻塞主流程
    }
  }

  Future<void> showNotification(int notificationId, String title, String body) async {
    try {
      if (!_initialized) {
        await init();
      }

      if (!_initialized) {
        return;
      }

      const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
        'expire_reminder_channel',
        '过期提醒',
        channelDescription: '物品过期提醒通知',
        importance: Importance.high,
        priority: Priority.high,
        enableVibration: true,
        visibility: NotificationVisibility.public,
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
        return;
      }

      await _notificationsPlugin.show(
        notificationId,
        title,
        body,
        notificationDetails,
      );

      onNotificationSent?.call(title, body, 'expire', null);

    } catch (e, stackTrace) {
    // 失败不阻塞主流程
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
    } catch (e) {
    // 失败不阻塞主流程
    }
  }

  Future<void> cancelAllNotifications() async {
    try {
      await _notificationsPlugin.cancelAll();
    } catch (e) {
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
    } catch (e) {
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
        return;
      }


      await init();

      final now = DateTime.now();
      final notificationTime = TimeOfDay(
        hour: settingsProvider.expireNotificationTime.hour,
        minute: settingsProvider.expireNotificationTime.minute,
      );

      final housesApi = HousesApi(api);
      final itemsApi = ItemsApi(api);
      final metaApi = MetaApi(api);
      final houses = await housesApi.list();

      final expireReminderAttributeId = await _findExpireReminderAttributeId(metaApi);

      int scheduledCount = 0;

      for (final house in houses) {
        final allItems = await itemsApi.list(houseId: house.id);
        final items = allItems.where((item) => item.expireDate != null).toList();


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
            scheduledCount++;
          }
        }
      }

    } catch (e, stackTrace) {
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

      final prefs = await SharedPreferences.getInstance();
      final lastSentDate = prefs.getString(_keyLastImmediateNotificationDate);
      if (lastSentDate == todayStr) {
        return;
      }


      final housesApi = HousesApi(api);
      final itemsApi = ItemsApi(api);
      final metaApi = MetaApi(api);
      final houses = await housesApi.list();

      final expireReminderAttributeId = await _findExpireReminderAttributeId(metaApi);

      int notificationCount = 0;

      for (final house in houses) {
        final allItems = await itemsApi.list(houseId: house.id);
        final items = allItems.where((item) => item.expireDate != null).toList();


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

              await showNotification(notificationId, item.name, body);
              notificationCount++;
            }
          }
        }
      }

      if (notificationCount > 0) {
        await prefs.setString(_keyLastImmediateNotificationDate, todayStr);
      }

    } catch (e, stackTrace) {
    // 失败不阻塞主流程
    }
  }

  bool _isSameDay(DateTime date1, DateTime date2) {
    return date1.year == date2.year &&
        date1.month == date2.month &&
        date1.day == date2.day;
  }

  int _generateNotificationId(String itemId, int offset) {
    return itemId.hashCode + offset;
  }
}
