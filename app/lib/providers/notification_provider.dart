import 'package:flutter/foundation.dart';
import '../api/api_client.dart';
import '../api/notifications_api.dart';
import '../models/models.dart';

class NotificationProvider extends ChangeNotifier {
  final ApiClient _api;
  late final NotificationsApi _notificationsApi;
  List<AppNotification> _notifications = [];

  NotificationProvider(this._api) {
    _notificationsApi = NotificationsApi(_api);
  }

  List<AppNotification> get notifications => _notifications;
  int get unreadCount => _notifications.where((n) => !n.isRead).length;

  Future<void> loadNotifications() async {
    _notifications = await _notificationsApi.list();
    notifyListeners();
  }

  Future<void> addNotification({
    required String title,
    required String body,
    String type = 'expire',
    String? itemId,
  }) async {
    await _notificationsApi.create(
      title: title,
      body: body,
      type: type,
      itemId: itemId,
    );
    await loadNotifications();
  }

  Future<void> markAsRead(String notificationId) async {
    await _notificationsApi.markRead(notificationId);
    await loadNotifications();
  }

  Future<void> markAllAsRead() async {
    await _notificationsApi.markAllRead();
    await loadNotifications();
  }

  Future<void> deleteNotification(String notificationId) async {
    await _notificationsApi.delete(notificationId);
    await loadNotifications();
  }

  Future<void> deleteAllNotifications() async {
    for (final n in List<AppNotification>.from(_notifications)) {
      try {
        await _notificationsApi.delete(n.id);
      } catch (_) {
        // 忽略单条删除失败
      }
    }
    await loadNotifications();
  }
}
