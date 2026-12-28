import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:tidy/domain/expiry_semantics.dart';
import 'package:tidy/models/models.dart';
import 'package:tidy/pages/profile/family_activity_page.dart';
import 'package:tidy/providers/ai_provider.dart';
import 'package:tidy/services/prefs_store.dart';
import 'package:tidy/services/settings_backup_service.dart';
import 'package:tidy/utils/invite_quota.dart';
import 'package:tidy/utils/prefs_namespace.dart';

/// v1.7.8 契约回归三件套（QA 建议）：
/// ① AI Provider Key 键名/升级状态契约  ② 日历日过期口径补全  ③ 设置备份 round-trip（含模型 ID 重映射）。

AiProvider _provider(String id) => AiProvider(
      id: id,
      name: '面壁智能',
      apiBaseUrl: 'https://api.modelbest.cn/v1',
      apiPath: '/chat/completions',
      apiKey: '',
      builtInApiKey: '',
      customHeaders: '{}',
      isBuiltIn: true,
      isEnabled: true,
      sortOrder: 0,
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );

AiModel _model(String id, String providerId) => AiModel(
      id: id,
      providerId: providerId,
      modelId: 'MiniCPM-V-4.6-Instruct',
      name: 'MiniCPM',
      type: 'chat',
      isBuiltIn: true,
      isEnabled: true,
      sortOrder: 0,
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );

Item _item(DateTime? expireDate) => Item(
      id: 'item-1',
      houseId: 'house-1',
      spaceId: 'space-1',
      name: '测试物品',
      quantity: 1,
      unit: '个',
      expireDate: expireDate,
      creatorId: 'u-1',
      modifierId: 'u-1',
      createdAt: DateTime(2024, 1, 1),
      updatedAt: DateTime(2024, 1, 1),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('① AI Provider 契约', () {
    test('A3 决策纯函数：内置 Key 清空且用户无自填 Key → 禁用', () {
      expect(
        shouldDemoteBuiltInProvider(
            oldBuiltInApiKey: 'sk-live-x', newBuiltInApiKey: '', userApiKey: ''),
        isTrue,
      );
      // 用户已自填 Key：开关保持不变
      expect(
        shouldDemoteBuiltInProvider(
            oldBuiltInApiKey: 'sk-live-x', newBuiltInApiKey: '', userApiKey: 'sk-user'),
        isFalse,
      );
      // 本来就没有内置 Key：不触发
      expect(
        shouldDemoteBuiltInProvider(
            oldBuiltInApiKey: '', newBuiltInApiKey: '', userApiKey: ''),
        isFalse,
      );
      // Key 未变：不触发
      expect(
        shouldDemoteBuiltInProvider(
            oldBuiltInApiKey: 'sk-live-x', newBuiltInApiKey: 'sk-live-x', userApiKey: ''),
        isFalse,
      );
    });

    test('AiProvider.copyWith：未指定字段保留（isEnabled 不传=不变）', () {
      final p = _provider('p1').copyWith(apiBaseUrl: 'https://example.com/v1');
      expect(p.apiBaseUrl, 'https://example.com/v1');
      expect(p.name, '面壁智能');
      expect(p.isEnabled, isTrue);
      expect(p.builtInApiKey, '');
    });

    test('AiProvider 序列化键名契约：toJson/fromJson snake_case 往返无损', () {
      final p = _provider('p1').copyWith(apiKey: 'sk-user', registerUrl: 'https://reg');
      final restored = AiProvider.fromJson(p.toJson());
      expect(restored.id, p.id);
      expect(restored.name, p.name);
      expect(restored.apiKey, 'sk-user');
      expect(restored.registerUrl, 'https://reg');
      expect(restored.isEnabled, isTrue);
    });
  });

  group('② 日历日过期口径', () {
    test('跨月边界：1月31日的明天是2月1日，差值为1天而非负数/28+', () {
      final now = DateTime(2026, 1, 31, 23, 59);
      expect(isExpiredByCalendarDay(_item(DateTime(2026, 1, 30)), now: now), isTrue);
      expect(isExpiredByCalendarDay(_item(DateTime(2026, 1, 31)), now: now), isFalse);
      expect(isExpiredByCalendarDay(_item(DateTime(2026, 2, 1)), now: now), isFalse);
    });

    test('今天 00:00 的过期日在 23:59 仍判「未过期」（日历日而非 24h 差）', () {
      final now = DateTime(2026, 12, 7, 23, 59);
      expect(isExpiredByCalendarDay(_item(DateTime(2026, 12, 7, 0, 0)), now: now), isFalse);
      expect(isExpiredByCalendarDay(_item(DateTime(2026, 12, 6, 23, 0)), now: now), isTrue);
    });
  });

  group('③ 设置备份 round-trip', () {
    test('同机导出→清空→导入：AI 配置与默认模型不丢', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = PrefsStore();
      await prefs.saveAiProviders([_provider('p1')]);
      await prefs.saveAiModels([_model('m1', 'p1')]);
      (await NamespacedPrefs.getInstance())
          .setString('default_chat_model_id', 'm1');

      final service = SettingsBackupService();
      final backup = await service.exportSettings();

      // 模拟换机：清空后恢复
      final sp = await NamespacedPrefs.getInstance();
      await sp.clear();
      final (ok, msg, _, _) = await service.importSettings(backup);
      expect(ok, isTrue, reason: msg);

      final providers = await prefs.loadAiProviders();
      final models = await prefs.loadAiModels();
      expect(providers.any((p) => p.name == '面壁智能'), isTrue);
      expect(models.any((m) => m.modelId == 'MiniCPM-V-4.6-Instruct'), isTrue);
      expect(sp.getString('default_chat_model_id'), 'm1');
    });

    test('换机恢复：备份旧 UUID 经映射指向本地模型 id（D1 回归）', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = PrefsStore();
      // 本地已有同名提供商与模型，但 id 与备份中的旧 UUID 不同
      await prefs.saveAiProviders([_provider('local-p')]);
      await prefs.saveAiModels([_model('local-m', 'local-p')]);

      final backup = jsonEncode({
        'version': 1,
        'aiProviders': [
          {
            'id': 'old-p',
            'name': '面壁智能',
            'api_base_url': 'https://api.modelbest.cn/v1',
            'api_key': 'sk-user-key',
            'is_built_in': true,
            'is_enabled': true,
            'sort_order': 0,
            'created_at': '2026-01-01T00:00:00.000',
            'updated_at': '2026-01-01T00:00:00.000',
          }
        ],
        'aiModels': [
          {
            'id': 'old-m',
            'provider_id': 'old-p',
            'model_id': 'MiniCPM-V-4.6-Instruct',
            'name': 'MiniCPM',
            'type': 'chat',
            'is_built_in': true,
            'is_enabled': true,
            'sort_order': 0,
            'created_at': '2026-01-01T00:00:00.000',
            'updated_at': '2026-01-01T00:00:00.000',
          }
        ],
        'aiDefaults': {'defaultChatModelId': 'old-m', 'defaultVisionModelId': ''},
      });

      final service = SettingsBackupService();
      final (ok, msg, _, _) = await service.importSettings(backup);
      expect(ok, isTrue, reason: msg);

      final models = await prefs.loadAiModels();
      // 按 provider+modelId 匹配到本地模型 → 保留本地 id，不重复新建
      final matched = models.where((m) => m.modelId == 'MiniCPM-V-4.6-Instruct').toList();
      expect(matched.length, 1, reason: '不应重复新建模型');
      expect(matched.first.id, 'local-m');

      // aiDefaults 经重映射指向本地 id，而不是失效的旧 UUID
      final sp = await NamespacedPrefs.getInstance();
      expect(sp.getString('default_chat_model_id'), 'local-m');
    });
  });

  // v1.13.12 第 13 项：服务端新增动作类型 / 旧数据缺 summary 时条目不空白。
  group('④ 家庭动态未知动作兜底', () {
    test('有 summary 原样返回，空 / 缺失时显示「发生了动态变更」', () {
      expect(kUnknownActivitySummary, '发生了动态变更');
      expect(
        activitySummaryText({'action': 'item_add', 'summary': '添加了「牛奶」'}),
        '添加了「牛奶」',
      );
      expect(
        activitySummaryText({'action': 'item_archive_v9'}),
        kUnknownActivitySummary,
      );
      expect(
        activitySummaryText({'action': 'item_archive_v9', 'summary': '   '}),
        kUnknownActivitySummary,
      );
      expect(
        activitySummaryText({'action': '', 'summary': null}),
        kUnknownActivitySummary,
      );
      expect(activitySummaryText({}), kUnknownActivitySummary);
    });

    test('兜底只作用于主文案：未知动作仍归入「其他」筛选与 sync 图标', () {
      final src = File('lib/pages/profile/family_activity_page.dart')
          .readAsStringSync();
      expect(src.contains('_summaryView(activitySummaryText(log))'), isTrue);
      expect(src.contains("return '其他';"), isTrue);
      expect(src.contains('_ => Icons.sync_outlined,'), isTrue);
    });
  });
  // v1.13.13 第 12 项（3-D.2）：邀请码使用次数展示（旧码无上限显示「不限次数」）。
  group('⑤ 邀请次数展示契约', () {
    test('max_uses/used_count 有值 → 已用 x/y 次', () {
      expect(inviteQuotaText({'max_uses': 5, 'used_count': 2}), '已用 2/5 次');
      expect(inviteQuotaText({'max_uses': 1, 'used_count': 0}), '已用 0/1 次');
    });

    test('旧码缺字段或 max_uses<=0 → 不限次数', () {
      expect(inviteQuotaText({}), '不限次数');
      expect(inviteQuotaText({'max_uses': null, 'used_count': 1}), '不限次数');
      expect(inviteQuotaText({'max_uses': 0, 'used_count': 1}), '不限次数');
      // 有上限但缺 used_count 时按 0 计，不崩
      expect(inviteQuotaText({'max_uses': 3}), '已用 0/3 次');
    });

    test('成员页邀请弹窗与邀请列表都展示次数', () {
      final src = File('lib/pages/profile/house_members_page.dart')
          .readAsStringSync();
      expect(src.contains('inviteQuotaText(inv)'), isTrue);
      expect(src.contains('invite_quota.dart'), isTrue);
    });
  });

}
