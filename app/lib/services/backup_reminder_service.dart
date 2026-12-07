import 'package:shared_preferences/shared_preferences.dart';

/// 完整备份（推荐 JSON，或导出后未超限的 ZIP）提醒：仅本机记录，不涉及服务器。
///
/// 计时口径：
/// - 首次使用时先写入 next_prompt = now + interval，不立刻打扰；
/// - JSON / 未超限 ZIP 导出成功后 markBackedUp() 重置计时；
/// - 「7 天后再提醒」只推后下次提示，不改变上次备份时间。
class BackupReminderService {
  static const _keyLastExportAt = 'backup_last_export_at';
  static const _keyNextPromptAt = 'backup_next_prompt_at';
  static const _keyIntervalDays = 'backup_interval_days';
  static const int _dayMs = 24 * 60 * 60 * 1000;

  Future<int> getIntervalDays() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_keyIntervalDays) ?? 30;
  }

  Future<void> setIntervalDays(int days) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyIntervalDays, days);
    final now = DateTime.now().millisecondsSinceEpoch;
    if (days <= 0) {
      await prefs.remove(_keyNextPromptAt);
    } else {
      await prefs.setInt(_keyNextPromptAt, now + days * _dayMs);
    }
  }

  Future<DateTime?> lastBackupAt() async {
    final prefs = await SharedPreferences.getInstance();
    final ms = prefs.getInt(_keyLastExportAt);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// 是否该弹提醒；首次调用只埋下时间点，返回 false。
  Future<bool> shouldRemind() async {
    final interval = await getIntervalDays();
    if (interval <= 0) return false;
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now().millisecondsSinceEpoch;
    final next = prefs.getInt(_keyNextPromptAt);
    if (next == null) {
      await prefs.setInt(_keyNextPromptAt, now + interval * _dayMs);
      return false;
    }
    return now >= next;
  }

  /// 完整备份成功后调用（CSV 不是完整备份，不计入）。
  Future<void> markBackedUp() async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now().millisecondsSinceEpoch;
    final interval = await getIntervalDays();
    await prefs.setInt(_keyLastExportAt, now);
    if (interval > 0) {
      await prefs.setInt(_keyNextPromptAt, now + interval * _dayMs);
    }
  }

  Future<void> snooze([int days = 7]) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(
      _keyNextPromptAt,
      DateTime.now().millisecondsSinceEpoch + days * _dayMs,
    );
  }
}
