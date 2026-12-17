import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/models/models.dart';
import 'package:tidy/providers/ai_provider.dart';
import 'package:tidy/providers/family_ai_provider.dart';
import 'package:tidy/services/ai_candidate_chain.dart';
import 'package:tidy/services/ai_gateway.dart';
import 'package:tidy/services/prefs_store.dart';

/// v1.11.1 AI 多源回落（本机 + 家庭双路）· 网关回落编排 + 候选链组装 单元测试。
///
/// 网关测试只测本机路径（provider.apiKey 非空 → 直连，MockClient 拦截）；
/// 家庭路径走 ApiClient 静态单例、不在本测试覆盖（见蓝图 §6 真机回归）。
void main() {
  group('AiGateway.postCompletionWithFallback', () {
    AiProvider provider({String apiKey = 'key', String builtIn = ''}) {
      final now = DateTime.now();
      return AiProvider(
        id: 'p1',
        name: 'P',
        apiBaseUrl: 'http://x',
        apiPath: '/chat/completions',
        apiKey: apiKey,
        builtInApiKey: builtIn,
        customHeaders: '{}',
        isBuiltIn: false,
        isEnabled: true,
        sortOrder: 0,
        createdAt: now,
        updatedAt: now,
      );
    }

    AiCandidate cand(String modelId, {String type = 'chat', String apiKey = 'key'}) =>
        AiCandidate(provider: provider(apiKey: apiKey), modelId: modelId, type: type);

    Uri urlBuilder(AiCandidate c) => Uri.parse('http://x/chat/completions');
    Map<String, String> headersBuilder(AiCandidate c) => {'Content-Type': 'application/json'};
    String bodyBuilder(AiCandidate c) => jsonEncode({'model': c.modelId});
    bool parseOk(http.Response r) {
      try {
        return (jsonDecode(r.body) as Map<String, dynamic>)['ok'] == true;
      } catch (_) {
        return false;
      }
    }

    http.Response jsonRes(int code, Map<String, dynamic> body) => http.Response(
          jsonEncode(body),
          code,
          headers: {'Content-Type': 'application/json'},
        );

    http.Response ok(String modelId) => jsonRes(200, {'ok': true, 'model': modelId});

    test('主源成功：只调 1 次，不触发回落', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        return ok('m1');
      });
      final r = await AiGateway.postCompletionWithFallback(
        candidates: [cand('m1'), cand('m2')],
        houseId: null,
        client: client,
        timeout: const Duration(seconds: 5),
        urlBuilder: urlBuilder,
        headersBuilder: headersBuilder,
        bodyBuilder: bodyBuilder,
        parseOk: parseOk,
      );
      expect(r.statusCode, 200);
      expect(calls, 1);
    });

    test('主源 401 → 换源成功即停', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        final model = (jsonDecode(req.body) as Map)['model'];
        return model == 'm1'
            ? jsonRes(401, {'error': {'message': 'unauthorized'}})
            : ok('m2');
      });
      final r = await AiGateway.postCompletionWithFallback(
        candidates: [cand('m1'), cand('m2')],
        houseId: null,
        client: client,
        timeout: const Duration(seconds: 5),
        urlBuilder: urlBuilder,
        headersBuilder: headersBuilder,
        bodyBuilder: bodyBuilder,
        parseOk: parseOk,
      );
      expect(r.statusCode, 200);
      expect(calls, 2);
    });

    test('主源 5xx → 换源', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        final model = (jsonDecode(req.body) as Map)['model'];
        return model == 'm1' ? jsonRes(502, {'error': {'message': 'bad gateway'}}) : ok('m2');
      });
      final r = await AiGateway.postCompletionWithFallback(
        candidates: [cand('m1'), cand('m2')],
        houseId: null,
        client: client,
        timeout: const Duration(seconds: 5),
        urlBuilder: urlBuilder,
        headersBuilder: headersBuilder,
        bodyBuilder: bodyBuilder,
        parseOk: parseOk,
      );
      expect(r.statusCode, 200);
      expect(calls, 2);
    });

    test('HTTP 200 软失败（parseOk=false）→ 回落', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        final model = (jsonDecode(req.body) as Map)['model'];
        return model == 'm1' ? jsonRes(200, {'ok': false}) : ok('m2');
      });
      final r = await AiGateway.postCompletionWithFallback(
        candidates: [cand('m1'), cand('m2')],
        houseId: null,
        client: client,
        timeout: const Duration(seconds: 5),
        urlBuilder: urlBuilder,
        headersBuilder: headersBuilder,
        bodyBuilder: bodyBuilder,
        parseOk: parseOk,
      );
      expect(r.statusCode, 200);
      expect((jsonDecode(r.body) as Map)['model'], 'm2');
      expect(calls, 2);
    });

    test('400 参数错 → 立即停，不换源', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        return jsonRes(400, {'error': {'message': 'bad request'}});
      });
      final r = await AiGateway.postCompletionWithFallback(
        candidates: [cand('m1'), cand('m2')],
        houseId: null,
        client: client,
        timeout: const Duration(seconds: 5),
        urlBuilder: urlBuilder,
        headersBuilder: headersBuilder,
        bodyBuilder: bodyBuilder,
        parseOk: parseOk,
      );
      expect(r.statusCode, 400);
      expect(calls, 1);
    });

    test('403 权限错 → 立即停，不换源', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        return jsonRes(403, {'error': {'message': 'forbidden'}});
      });
      final r = await AiGateway.postCompletionWithFallback(
        candidates: [cand('m1'), cand('m2')],
        houseId: null,
        client: client,
        timeout: const Duration(seconds: 5),
        urlBuilder: urlBuilder,
        headersBuilder: headersBuilder,
        bodyBuilder: bodyBuilder,
        parseOk: parseOk,
      );
      expect(r.statusCode, 403);
      expect(calls, 1);
    });

    test('全部可回落失败 → 返回最后一次响应，不抛异常', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        return jsonRes(500, {'error': {'message': 'server error'}});
      });
      final r = await AiGateway.postCompletionWithFallback(
        candidates: [cand('m1'), cand('m2'), cand('m3')],
        houseId: null,
        client: client,
        timeout: const Duration(seconds: 5),
        urlBuilder: urlBuilder,
        headersBuilder: headersBuilder,
        bodyBuilder: bodyBuilder,
        parseOk: parseOk,
      );
      expect(r.statusCode, 500);
      expect(calls, 3);
    });

    test('enabled=false：只跑主项，即使软失败也不回落', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        return jsonRes(200, {'ok': false});
      });
      final r = await AiGateway.postCompletionWithFallback(
        candidates: [cand('m1'), cand('m2')],
        houseId: null,
        client: client,
        timeout: const Duration(seconds: 5),
        urlBuilder: urlBuilder,
        headersBuilder: headersBuilder,
        bodyBuilder: bodyBuilder,
        parseOk: parseOk,
        enabled: false,
      );
      expect(r.statusCode, 200);
      expect(calls, 1);
    });

    test('429 只回落一次：第一档 429 → 第二档成功', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        final model = (jsonDecode(req.body) as Map)['model'];
        return model == 'm1' ? jsonRes(429, {'error': {'message': 'rate limited'}}) : ok('m2');
      });
      final r = await AiGateway.postCompletionWithFallback(
        candidates: [cand('m1'), cand('m2'), cand('m3')],
        houseId: null,
        client: client,
        timeout: const Duration(seconds: 5),
        urlBuilder: urlBuilder,
        headersBuilder: headersBuilder,
        bodyBuilder: bodyBuilder,
        parseOk: parseOk,
      );
      expect(r.statusCode, 200);
      expect(calls, 2);
    });

    test('429 只回落一次：一二档都 429 → 停，不调第三档', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        return jsonRes(429, {'error': {'message': 'rate limited'}});
      });
      final r = await AiGateway.postCompletionWithFallback(
        candidates: [cand('m1'), cand('m2'), cand('m3')],
        houseId: null,
        client: client,
        timeout: const Duration(seconds: 5),
        urlBuilder: urlBuilder,
        headersBuilder: headersBuilder,
        bodyBuilder: bodyBuilder,
        parseOk: parseOk,
      );
      expect(r.statusCode, 429);
      expect(calls, 2);
    });

    test('候选链最多 3 项：传 4 项只尝试前 3', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        return jsonRes(500, {'error': {'message': 'err'}});
      });
      final r = await AiGateway.postCompletionWithFallback(
        candidates: [cand('m1'), cand('m2'), cand('m3'), cand('m4')],
        houseId: null,
        client: client,
        timeout: const Duration(seconds: 5),
        urlBuilder: urlBuilder,
        headersBuilder: headersBuilder,
        bodyBuilder: bodyBuilder,
        parseOk: parseOk,
      );
      expect(r.statusCode, 500);
      expect(calls, 3);
    });

    test('空候选 → 未启用 AI 线路 400', () async {
      final client = MockClient((req) async => ok('m1'));
      final r = await AiGateway.postCompletionWithFallback(
        candidates: const [],
        houseId: null,
        client: client,
        timeout: const Duration(seconds: 5),
        urlBuilder: urlBuilder,
        headersBuilder: headersBuilder,
        bodyBuilder: bodyBuilder,
        parseOk: parseOk,
      );
      expect(r.statusCode, 400);
    });

    test('onAttempt 依次回调 index/total/candidate', () async {
      final attempts = <int>[];
      final client = MockClient((req) async {
        return jsonRes(500, {'error': {'message': 'err'}});
      });
      await AiGateway.postCompletionWithFallback(
        candidates: [cand('m1'), cand('m2')],
        houseId: null,
        client: client,
        timeout: const Duration(seconds: 5),
        urlBuilder: urlBuilder,
        headersBuilder: headersBuilder,
        bodyBuilder: bodyBuilder,
        parseOk: parseOk,
        onAttempt: (i, total, c) => attempts.add(i),
      );
      expect(attempts, [0, 1]);
    });

    test('网络异常（超时）→ 作为可回落信号', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        // 模拟卡住：延迟远超 timeout
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return ok('m1');
      });
      final r = await AiGateway.postCompletionWithFallback(
        candidates: [cand('m1'), cand('m2')],
        houseId: null,
        client: client,
        timeout: const Duration(milliseconds: 30),
        urlBuilder: urlBuilder,
        headersBuilder: headersBuilder,
        bodyBuilder: bodyBuilder,
        parseOk: parseOk,
      );
      expect(r.statusCode, 503);
      expect(calls, 2);
    });
  });

  group('AiCandidateChain.build', () {
    Future<AiProviderProvider> initAiWithKey() async {
      SharedPreferences.setMockInitialValues({});
      final ai = AiProviderProvider(PrefsStore());
      await ai.init();
      // 给「默认聊天模型的 provider」填自填 Key，让本机段候选非空。
      // （首启默认模型 MiniCPM-V-4.6-Instruct 为 vision 型，种子里 vision 型充足。）
      final def = ai.defaultChatModel;
      if (def != null && def.providerId.isNotEmpty) {
        await ai.updateProviderApiKey(def.providerId, 'test-key');
      } else {
        final withModels = ai.providers
            .where((p) => ai.getModelsForProvider(p.id).isNotEmpty)
            .toList();
        expect(withModels, isNotEmpty, reason: '种子应含带模型的 provider');
        await ai.updateProviderApiKey(withModels.first.id, 'test-key');
      }
      expect(ai.enabledModels, isNotEmpty, reason: '填 Key 后本机应有可用模型');
      return ai;
    }

    FamilyAiProvider familyWith({
      List<FamilyAiModelEntry>? models,
      Set<String>? usable,
      String? defaultChat,
      String? defaultVision,
    }) {
      final f = FamilyAiProvider(ApiClient.instance);
      f.debugSetFamilyData(
        models: models,
        usableProviderIds: usable,
        defaultChatModelId: defaultChat,
        defaultVisionModelId: defaultVision,
      );
      return f;
    }

    const famModels = [
      FamilyAiModelEntry(modelId: 'fam-vision', providerId: 'pv', type: 'vision', sortOrder: 1, isEnabled: true),
      FamilyAiModelEntry(modelId: 'fam-chat', providerId: 'pv', type: 'chat', sortOrder: 2, isEnabled: true),
    ];

    testWidgets('双勾 chat：本机段在前、家庭主占第 3 槽；本机默认模型排第一、整体 ≤3 项', (t) async {
      final ai = await initAiWithKey();
      final family = familyWith(models: famModels, usable: {'pv'}, defaultChat: 'fam-chat');
      final chain = AiCandidateChain.build(task: AiCandidateTask.chat, aiProvider: ai, family: family);
      expect(chain, isNotEmpty);
      expect(chain.length, lessThanOrEqualTo(3));
      // 本机段在前：候选 provider 带自填 Key。
      expect(chain.first.provider.apiKey, 'test-key');
      // 本机默认聊天模型排第一（modelId 值与 defaultChatModel 一致）。
      final defModel = ai.defaultChatModel;
      if (defModel != null) {
        expect(chain.first.modelId, defModel.modelId);
      }
      // 双勾截断（决策 3）：本机主 + 本机备 + 家庭主；家庭段为第 3 槽、占位为家庭默认模型。
      // （「家庭池不过滤 type、vision/chat 都纳入」由「仅家庭 chat」用例覆盖。）
      final fam = chain.where((c) => c.provider.apiKey.isEmpty).toList();
      expect(fam, isNotEmpty);
      expect(fam.first.modelId, 'fam-chat');
    });

    testWidgets('仅家庭 chat：全候选走家庭代理，且 vision/chat 都纳入', (t) async {
      final ai = await initAiWithKey();
      await ai.setChatUseLocal(false);
      final family = familyWith(models: famModels, usable: {'pv'}, defaultChat: 'fam-chat');
      final chain = AiCandidateChain.build(task: AiCandidateTask.chat, aiProvider: ai, family: family);
      expect(chain, isNotEmpty);
      expect(chain.every((c) => c.provider.apiKey.isEmpty), isTrue);
      expect(chain.map((c) => c.type).contains('vision'), isTrue);
      expect(chain.map((c) => c.type).contains('chat'), isTrue);
    });

    testWidgets('仅本机 vision：全候选本机直连，且 type 全 vision', (t) async {
      final ai = await initAiWithKey();
      await ai.setVisionUseFamily(false);
      final family = familyWith(models: famModels, usable: {'pv'}, defaultVision: 'fam-vision');
      final chain = AiCandidateChain.build(task: AiCandidateTask.vision, aiProvider: ai, family: family);
      expect(chain, isNotEmpty);
      expect(chain.every((c) => c.provider.apiKey.isNotEmpty), isTrue);
      expect(chain.every((c) => c.type == 'vision'), isTrue);
    });

    testWidgets('双勾 vision：家庭段只取 vision 型', (t) async {
      final ai = await initAiWithKey();
      final family = familyWith(models: famModels, usable: {'pv'}, defaultVision: 'fam-vision');
      final chain = AiCandidateChain.build(task: AiCandidateTask.vision, aiProvider: ai, family: family);
      final fam = chain.where((c) => c.provider.apiKey.isEmpty).toList();
      expect(fam, isNotEmpty);
      expect(fam.every((c) => c.type == 'vision'), isTrue);
    });

    testWidgets('都不勾：chat 与 vision 都返回空（未启用）', (t) async {
      final ai = await initAiWithKey();
      await ai.setChatUseLocal(false);
      await ai.setChatUseFamily(false);
      await ai.setVisionUseLocal(false);
      await ai.setVisionUseFamily(false);
      final family = familyWith(models: famModels, usable: {'pv'});
      expect(AiCandidateChain.build(task: AiCandidateTask.chat, aiProvider: ai, family: family), isEmpty);
      expect(AiCandidateChain.build(task: AiCandidateTask.vision, aiProvider: ai, family: family), isEmpty);
    });

    testWidgets('决策 3 截断：双勾 chat 组装后最多 3 项', (t) async {
      final ai = await initAiWithKey();
      final family = familyWith(
        models: [
          for (var i = 0; i < 4; i++)
            FamilyAiModelEntry(modelId: 'fam-$i', providerId: 'pv', type: 'chat', sortOrder: i, isEnabled: true),
        ],
        usable: {'pv'},
        defaultChat: 'fam-0',
      );
      final chain = AiCandidateChain.build(task: AiCandidateTask.chat, aiProvider: ai, family: family);
      expect(chain.length, lessThanOrEqualTo(3));
    });

    // ===== v1.11.2 改动二：显式候选链 =====

    testWidgets('显式链：按列表顺序构造（本机 + 家庭混合，去重）', (t) async {
      final ai = await initAiWithKey();
      final family = familyWith(models: famModels, usable: {'pv'}, defaultChat: 'fam-chat');
      final def = ai.defaultChatModel!;
      await ai.setChatCandidates([
        AiChainItem(useFamily: false, modelId: def.modelId),
        AiChainItem(useFamily: true, modelId: 'fam-chat'),
        AiChainItem(useFamily: false, modelId: def.modelId), // 重复 → 去重
      ]);
      final chain =
          AiCandidateChain.build(task: AiCandidateTask.chat, aiProvider: ai, family: family);
      expect(chain.length, 2);
      expect(chain[0].modelId, def.modelId);
      expect(chain[0].provider.apiKey, 'test-key');
      expect(chain[1].modelId, 'fam-chat');
      expect(chain[1].provider.apiKey, isEmpty);
    });

    testWidgets('显式链：家庭线路未勾选 → 家庭项跳过、后面项补位', (t) async {
      final ai = await initAiWithKey();
      await ai.setChatUseFamily(false);
      final family = familyWith(models: famModels, usable: {'pv'}, defaultChat: 'fam-chat');
      final def = ai.defaultChatModel!;
      await ai.setChatCandidates([
        AiChainItem(useFamily: true, modelId: 'fam-chat'),
        AiChainItem(useFamily: false, modelId: def.modelId),
      ]);
      final chain =
          AiCandidateChain.build(task: AiCandidateTask.chat, aiProvider: ai, family: family);
      expect(chain.length, 1);
      expect(chain[0].modelId, def.modelId);
      expect(chain[0].provider.apiKey, 'test-key');
    });

    testWidgets('显式链：失效模型跳过不报错', (t) async {
      final ai = await initAiWithKey();
      final family = familyWith(models: famModels, usable: {'pv'});
      await ai.setChatCandidates([
        AiChainItem(useFamily: false, modelId: 'does-not-exist'),
        AiChainItem(useFamily: true, modelId: 'fam-chat'),
      ]);
      final chain =
          AiCandidateChain.build(task: AiCandidateTask.chat, aiProvider: ai, family: family);
      expect(chain.length, 1);
      expect(chain[0].modelId, 'fam-chat');
    });

    testWidgets('显式链全失效：返回空、不回落旧逻辑、emptyReason 指明', (t) async {
      final ai = await initAiWithKey();
      final family = familyWith(models: famModels, usable: {'pv'});
      await ai.setChatCandidates([
        AiChainItem(useFamily: false, modelId: 'does-not-exist'),
      ]);
      final chain =
          AiCandidateChain.build(task: AiCandidateTask.chat, aiProvider: ai, family: family);
      expect(chain, isEmpty);
      final reason =
          AiCandidateChain.emptyReason(task: AiCandidateTask.chat, ai: ai, family: family);
      expect(reason, contains('候选链已配置'));
    });

    testWidgets('显式链空（升级后默认）：回退旧逻辑、AI 不失效', (t) async {
      final ai = await initAiWithKey();
      final family = familyWith(models: famModels, usable: {'pv'}, defaultChat: 'fam-chat');
      final chain =
          AiCandidateChain.build(task: AiCandidateTask.chat, aiProvider: ai, family: family);
      expect(chain, isNotEmpty);
    });

    testWidgets('解析容错：脏数据项跳过不崩、整链不失效', (t) async {
      expect(AiChainItem.decode('garbage'), isNull);
      expect(AiChainItem.decode('local:'), isNull);
      expect(AiChainItem.decode(':abc'), isNull);
      final ok = AiChainItem.decode('family:abc');
      expect(ok, isNotNull);
      expect(ok!.useFamily, isTrue);
      expect(ok.modelId, 'abc');
      // 脏项混入 JSON 串：provider 解码只保留合法项
      SharedPreferences.setMockInitialValues({
        'ai_chat_candidates': '["local:good","junk","family:","local:ok2"]',
      });
      final ai2 = AiProviderProvider(PrefsStore());
      await ai2.init();
      expect(ai2.chatCandidates.length, 2);
      expect(ai2.chatCandidates[0].modelId, 'good');
      expect(ai2.chatCandidates[1].modelId, 'ok2');
    });

    testWidgets('显式链：识图链仅 vision（聊天链含 chat+vision）', (t) async {
      final ai = await initAiWithKey();
      final family = familyWith(models: famModels, usable: {'pv'});
      final defVision = ai.defaultVisionModel!;
      await ai.setVisionCandidates([
        AiChainItem(useFamily: true, modelId: 'fam-chat'), // chat 型 → 识图链跳过
        AiChainItem(useFamily: false, modelId: defVision.modelId),
      ]);
      final chain =
          AiCandidateChain.build(task: AiCandidateTask.vision, aiProvider: ai, family: family);
      expect(chain.length, 1);
      expect(chain[0].type, 'vision');
    });

    // ===== v1.11.2 改动三：入口徽章 =====

    testWidgets('徽章：混合 / 本机 / 家庭 / 空链沿用旧标签', (t) async {
      final ai = await initAiWithKey();
      // 空链 → 沿用旧标签口径
      expect(ai.chatSourceBadge, ai.chatSourceLabel);
      final def = ai.defaultChatModel!;
      await ai.setChatCandidates([
        AiChainItem(useFamily: false, modelId: def.modelId),
        AiChainItem(useFamily: true, modelId: 'fam-x'),
      ]);
      expect(ai.chatSourceBadge, '混合');
      await ai.setChatCandidates([AiChainItem(useFamily: false, modelId: def.modelId)]);
      expect(ai.chatSourceBadge, '本机');
      await ai.setChatCandidates([AiChainItem(useFamily: true, modelId: 'fam-x')]);
      expect(ai.chatSourceBadge, '家庭');
      // 家庭线路关闭且链里只有家庭项 → 未配置
      await ai.setChatUseFamily(false);
      expect(ai.chatSourceBadge, '未配置');
    });

    // ===== v1.11.2 改动二：家庭模型 name 补读 =====

    testWidgets('家庭模型 name 补读（下拉显示 friendly name）', (t) async {
      const e = FamilyAiModelEntry(
        modelId: 'm1',
        providerId: 'pv',
        type: 'vision',
        sortOrder: 0,
        isEnabled: true,
        name: '我的识图模型',
      );
      expect(e.name, '我的识图模型');
    });
  });
}
