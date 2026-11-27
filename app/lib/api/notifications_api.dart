import '../models/models.dart';
import 'api_client.dart';

class NotificationsApi {
  final ApiClient client;
  NotificationsApi(this.client);

  Future<List<AppNotification>> list({bool unreadOnly = false}) async {
    final data = await client.get('/api/notifications',
        unreadOnly ? {'unread_only': 'true'} : null);
    return (data as List).map((e) => AppNotification.fromJson(e)).toList();
  }

  Future<AppNotification> create({
    required String title,
    required String body,
    String type = 'expire',
    String? itemId,
  }) async {
    final data = await client.post('/api/notifications', {
      'title': title,
      'body': body,
      'type': type,
      'item_id': itemId,
    });
    return AppNotification.fromJson(data);
  }

  Future<AppNotification> markRead(String id) async {
    final data = await client.put('/api/notifications/$id/read', {});
    return AppNotification.fromJson(data);
  }

  Future<void> markAllRead() async {
    await client.put('/api/notifications/read-all', {});
  }

  Future<void> delete(String id) async {
    await client.delete('/api/notifications/$id');
  }
}
