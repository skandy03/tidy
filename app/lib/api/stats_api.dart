import '../models/models.dart';
import 'api_client.dart';

/// 消耗统计（服务端按本地日历日聚合的 quantity_logs 流水）。
class ConsumptionDay {
  final String date; // YYYY-MM-DD
  final int consumed;
  final int changes;

  const ConsumptionDay({
    required this.date,
    required this.consumed,
    required this.changes,
  });

  factory ConsumptionDay.fromJson(Map<String, dynamic> json) =>
      ConsumptionDay(
        date: json['date'] as String? ?? '',
        consumed: (json['consumed'] as num?)?.toInt() ?? 0,
        changes: (json['changes'] as num?)?.toInt() ?? 0,
      );
}

class StatsApi {
  final ApiClient client;
  StatsApi(this.client);

  /// 近 [days] 天逐日消耗（缺日补 0，可直接画图）。
  Future<List<ConsumptionDay>> consumption(String houseId,
      {int days = 30}) async {
    final data = await client.get('/api/stats/consumption', {
      'house_id': houseId,
      'days': '$days',
    });
    return (data as List).map((e) => ConsumptionDay.fromJson(e)).toList();
  }
}
