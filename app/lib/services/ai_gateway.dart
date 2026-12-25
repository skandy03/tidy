import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../api/api_client.dart';
import '../models/models.dart';

/// AI 推理统一网关（v1.9.0 D 组）：收敛 5 处直连，按优先级路由。
///
/// 优先级：本地自填 Key（apiKey）> 家庭公用（服务端 /api/ai/proxy）> 内置 Key > 报错。
/// 对外返回 [http.Response]，调用方沿用既有 statusCode/body 解析逻辑，零改动解析。
///
/// 注意：ApiClient 自身 20s 超时 + 服务端 proxy 60s 超时；代理路径依赖服务端在线，
/// 离线时 [ApiClient] 抛 ApiException，本网关转成 http.Response(503) 让调用方走既有的
/// 「网络异常」文案，不阻断内置 Key 之外的使用。
class AiGateway {
  AiGateway._();

  static final ApiClient _api = ApiClient.instance;

  /// v1.12.1：客户端本地时区偏移（东八区=480）。与 stats_api.dart 口径一致，
  /// 用于家庭 AI 日配额按用户本地日历日归零（服务端缺省 0 = UTC 日，旧端兼容）。
  static int get tzOffsetMinutes => DateTime.now().timeZoneOffset.inMinutes;

  /// 同口径的 GET query 参数（供 ai-config 读取 ai_daily_used 时使用）。
  static Map<String, String> get tzQuery =>
      {'tz_offset_minutes': '$tzOffsetMinutes'};

  /// 发一次 OpenAI 兼容 chat/completions。
  ///
  /// [url]/[headers]/[body] 为调用方已构造好的直连参数（家庭代理路径下 [url] 不用，
  /// 但保留以便本地直连原样复用）；[body] 是已 jsonEncode 的字符串。
  /// [houseId] 当前家庭 id，家庭代理必需；[builtInKey] 内置 Key（最后兜底）。
  static Future<http.Response> postCompletion({
    required Uri url,
    required Map<String, String> headers,
    required String body,
    required Duration timeout,
    required AiProvider provider,
    required String? houseId,
    required String builtInKey,
    required http.Client client,
  }) async {
    final localKey = provider.apiKey;
    if (localKey.isNotEmpty) {
      // 本地自填 Key：直连（覆盖优先）
      return client.post(url, headers: headers, body: body).timeout(timeout);
    }

    if (_api.hasToken && houseId != null && houseId.isNotEmpty) {
      // 家庭公用：走服务端代理，Key 留在服务端
      try {
        final decoded = jsonDecode(body) as Map<String, dynamic>;
        // v1.12.1：只给服务端代理加日界偏移，不污染直连 OpenAI 的 body；
        // 服务端转发上游时会显式剔除 house_id 与 tz_offset_minutes。
        final proxyBody = Map<String, dynamic>.from(decoded)
          ..['house_id'] = houseId
          ..['tz_offset_minutes'] = tzOffsetMinutes;
        final result = await _api.post('/api/ai/proxy', proxyBody);
        return http.Response(jsonEncode(result), 200, headers: {
          'content-type': 'application/json; charset=utf-8',
        });
      } on ApiException catch (e) {
        // 转成调用方可解析的 error 结构，避免 Key 泄漏（服务端已脱敏）
        final respHeaders = <String, String>{
          'content-type': 'application/json; charset=utf-8',
        };
        final reason = e.headers['x-tidy-rate-reason'];
        if (reason != null) respHeaders['x-tidy-rate-reason'] = reason;
        return http.Response(
          jsonEncode({'error': {'message': e.message}}),
          e.statusCode,
          headers: respHeaders,
        );
      } catch (_) {
        return http.Response(
          jsonEncode({'error': {'message': '网络异常，请检查网络后重试'}}),
          503,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
    }

    if (builtInKey.isNotEmpty) {
      // 内置 Key 兜底：直连
      return client.post(url, headers: headers, body: body).timeout(timeout);
    }

    // 都没有：友好错误（走调用方既有「未配置 Key」文案路径）
    return http.Response(
      jsonEncode({'error': {'message': '请先在 AI 设置中配置 Key（本地或家庭公用）'}}),
      400,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }

  /// 多候选回落编排（v1.11.1）：按 [candidates] 顺序逐个尝试，成功即停。
  ///
  /// 触发条件（决策 2，已拍板）：
  /// - 401 / 429 / 5xx / 网络超时 / HTTP 200 软失败（[parseOk] 返回 false）→ 换下一候选；
  /// - 400 / 403 参数或权限错 → **立即停**，返回该响应（换源也没用）；
  /// - 429 → **只允许因限流回落 1 次**（命中后换 1 档，下一档仍 429 则停，避免家庭
  ///   `proxy_limiter` 5 次失败锁 5 分钟被多换加速触发）。
  ///
  /// [enabled] 为全局「失败自动换源」开关：false 时只跑第 0 项、不回落（等同旧行为）。
  /// [includeBuiltIn] 为预留钩子：当前无内置 Key（§1.5），内置档由 [postCompletion] 的
  /// 内置分支在单候选内天然兜底（候选 provider 的 [AiProvider.builtInApiKey] 非空时），
  /// 本批调用方一律传 false；将来真正恢复内置 Key 时再在候选链层启用独立内置档。
  ///
  /// [onAttempt] 在每次尝试候选前回调，index 从 0 起（0 = 主源），调用方可据此显示
  /// 「正在尝试备用源 N/M」状态（坑 C）。
  ///
  /// 全部失败（各候选均为可回落错误）时返回**最后一次尝试的响应**，不抛异常——调用方
  /// 看到的是末档错误文案，而非首个模型的问题（§3.3 执行逻辑 4）。
  static Future<http.Response> postCompletionWithFallback({
    required List<AiCandidate> candidates,
    required String? houseId,
    required http.Client client,
    required Duration timeout,
    required Uri Function(AiCandidate c) urlBuilder,
    required Map<String, String> Function(AiCandidate c) headersBuilder,
    required String Function(AiCandidate c) bodyBuilder,
    required bool Function(http.Response r) parseOk,
    bool enabled = true,
    bool includeBuiltIn = false,
    void Function(int index, int total, AiCandidate c)? onAttempt,
  }) async {
    // 次数上限（决策 3）：整体最多 3 项（主 + 2 备），按组装顺序截断。
    final chain = candidates.take(3).toList();
    if (chain.isEmpty) {
      return _error(400, '未启用 AI 线路（请在 AI 设置中勾选至少一条线路）');
    }

    // enabled=false：等同旧行为，只跑主项、不回落（坑 B：即使 parseOk=false 也原样返回）。
    if (!enabled) {
      final c = chain.first;
      onAttempt?.call(0, 1, c);
      return _tryOnce(c, houseId, client, timeout, urlBuilder, headersBuilder, bodyBuilder);
    }

    http.Response last = _error(503, '网络异常，请检查网络后重试');
    var used429Fallback = false;
    for (var i = 0; i < chain.length; i++) {
      final c = chain[i];
      onAttempt?.call(i, chain.length, c);
      final r = await _tryOnce(c, houseId, client, timeout, urlBuilder, headersBuilder, bodyBuilder);
      last = r;

      // 成功：HTTP 200 且调用方解析成功（parseOk 为软失败信号，坑 B）。
      if (r.statusCode == 200 && parseOk(r)) return r;

      if (r.statusCode == 429) {
        // v1.11.8 D2：家庭 AI 日配额超限也是 429——配额是家庭级闸，换候选一样
        // 超限，立即停并透传服务端文案（原来会被误当上游限流换 1 档，浪费一次
        // 上游调用且用户看不到「今日已达上限」）。
        if (isQuotaExceeded(r)) return r;
        // 429 限流：只允许因限流回落 1 次（决策 2 / §4.3）。
        if (used429Fallback) return r; // 已经因 429 换过 1 档，再 429 → 立即停
        used429Fallback = true;
        continue;
      }
      if (r.statusCode == 400 || r.statusCode == 403) {
        // 参数或权限错：换源也没用，立即停（§3.4）。
        return r;
      }
      // 401 / 5xx / 503 / 200 软失败（parseOk=false）等：可回落，进入下一候选。
    }
    return last;
  }

  /// 单次候选请求：把候选的 (url/headers/body) 交给 [postCompletion] 执行。
  ///
  /// 网络层异常（超时 / ClientException 等）统一转成可回落信号（等价 503），
  /// 不向上抛出——否则回落链会被单个候选的网络故障打断。
  static Future<http.Response> _tryOnce(
    AiCandidate c,
    String? houseId,
    http.Client client,
    Duration timeout,
    Uri Function(AiCandidate) urlBuilder,
    Map<String, String> Function(AiCandidate) headersBuilder,
    String Function(AiCandidate) bodyBuilder,
  ) async {
    try {
      return await postCompletion(
        url: urlBuilder(c),
        headers: headersBuilder(c),
        body: bodyBuilder(c),
        timeout: timeout,
        provider: c.provider,
        houseId: houseId,
        builtInKey: c.provider.builtInApiKey,
        client: client,
      );
    } on TimeoutException {
      return _error(503, '请求超时，请检查网络后重试');
    } catch (_) {
      return _error(503, '网络异常，请检查网络后重试');
    }
  }

  /// v1.13.6：优先认服务端结构化头 X-Tidy-Rate-Reason: quota；
  /// 旧服务端无头时沿用中文文案兜底，区别于上游限流 429。
  @visibleForTesting
  static bool isQuotaExceeded(http.Response r) {
    if (r.statusCode != 429) return false;
    if (r.headers['x-tidy-rate-reason'] == 'quota') return true;
    final body = r.body;
    return body.contains('已达上限') || body.contains('今日家庭 AI 用量');
  }

  static http.Response _error(int statusCode, String message) {
    return http.Response(
      jsonEncode({'error': {'message': message}}),
      statusCode,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }
}

/// AI 回落候选：一个具体的 (provider, modelId, type) 组合（v1.11.1）。
///
/// [type] 决定请求体按哪种能力构造：
/// - `'vision'` → 图片 base64 进 `content[]` + 视觉 prompt（与识图路一致）；
/// - `'chat'`   → 图片仅作封面、纯文字 prompt。
/// 这样跨能力换源（本机 vision → 家庭 chat 或反之）时，调用点的 bodyBuilder 按
/// 候选能力重建消息体，不再出现「带图打到不支持图的模型触发 400、白换一次」（坑 E3）。
class AiCandidate {
  final AiProvider provider;
  final String modelId;
  final String type;

  const AiCandidate({
    required this.provider,
    required this.modelId,
    required this.type,
  });

  bool get isVision => type == 'vision';
}
