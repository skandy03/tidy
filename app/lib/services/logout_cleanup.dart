import 'package:flutter/foundation.dart';
import '../utils/prefs_namespace.dart';

import 'notification_service.dart';

/// v1.13.11 第 10 项（F7）：登出 / 换账号时清理的「个人态」本地键白名单。
///
/// 背景：约 70 个业务键没有账号命名空间，登出只清 token/username，
/// 本机 AI/扫码 Key、已读状态、搜索历史、购物清单勾选全留着——
/// 换账号后整套串号（前一个账号的 API Key 与浏览痕迹被下一个账号看到）。
///
/// 口径（与计划 §2.10 改法① 一致，不做全量键名重构）：
/// - **清**：AI 配置与候选链、扫码/图书源（含各源 API Key 与缓存）、
///   提醒去重标记、家庭动态已读位置、搜索历史、购物清单、上次家庭；
/// - **不清**：设备级偏好（显示模式、列表/网格模式、录入方式、热敏打印配对、
///   提醒开关与时间点、物品模板）——它们描述的是「这台机器怎么用」，
///   换账号仍应保留，不属于账号数据。
class LogoutCleanup {
  LogoutCleanup._();

  /// 整键删除清单（键名与写入处逐一对齐，改键名时两处必须同步）。
  static const List<String> keys = <String>[
    // AI：本机 AI 配置 / 候选链 / 默认模型（换账号不得沿用别人的 Key）
    'ai_providers_json',
    'ai_models_json',
    'default_chat_model_id',
    'default_vision_model_id',
    'ai_chat_candidates',
    'ai_vision_candidates',
    // 扫码 / 图书源：各源 API Key 与扫码缓存（缓存里存的是别人扫过的商品）
    'barcode_api_provider',
    'barcode_api_key_apizero',
    'barcode_api_key_apizero_pro',
    'barcode_api_key_apibyte',
    'barcode_api_key_rollapi',
    'barcode_backup_provider',
    'barcode_intl_fallback_enabled',
    'barcode_upcitemdb_enabled',
    'barcode_intl_master_enabled',
    'barcode_use_local',
    'barcode_use_server',
    'barcode_cache_v1',
    'book_svc_url',
    'book_source_config',
    'book_local_fallback',
    // 提醒：即时提醒去重日期 + 每日汇总去重体 / 时区版本 + 过期提醒对账表
    'last_immediate_notification_date',
    'daily_summary_last_body',
    'daily_summary_tz_version',
    'expire_scheduled_ids',
    // 搜索历史 / 购物清单 / 上次家庭
    'home_search_history',
    'shopping_list_manual_items',
    'shopping_list_restock_mode',
    'shopping_list_checked_only_ids',
    'lastHouseId',
  ];

  /// 前缀删除：键里拼了 houseId，无法逐个枚举。
  static const List<String> keyPrefixes = <String>[
    'activity_last_seen_', // 家庭动态已读位置
    'category_fix_done_', // 分类批量修复完成标记（一次性迁移旗标）
    'home_search_history_', // v1.15.0 A6：按家庭隔离的搜索历史
    'shopping:', // v1.13.12 第 7 项：购物清单按「账号 + 家庭」分键后的全部键
  ];

  /// 执行清理。`cancelNotifications=false` 供单测跳过平台通道。
  static Future<void> run({bool cancelNotifications = true}) async {
    final prefs = await NamespacedPrefs.getInstance();
    // v1.13.14 第 11 项：只清账号级 / 家庭级命名空间，dev: 设备级一律不动
    await prefs.clearAccount();
    for (final k in keys) {
      await prefs.remove(k);
    }
    // 先快照键列表：remove 过程中不得遍历正在变化的集合
    final all = prefs.getKeys().toList(growable: false);
    for (final k in all) {
      for (final p in keyPrefixes) {
        if (k.startsWith(p)) {
          await prefs.remove(k);
          break;
        }
      }
    }
    if (cancelNotifications) {
      // 旧账号的排程提醒必须撤掉：否则换账号后仍按旧数据响铃
      try {
        await NotificationService().cancelAllNotifications();
      } catch (e) {
        // 通知插件在桌面/测试环境可能未初始化，登出不能被它阻塞
        debugPrint('登出取消通知失败: $e');
      }
    }
  }
}
