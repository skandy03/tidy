import 'dart:convert';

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
        final proxyBody = Map<String, dynamic>.from(decoded)..['house_id'] = houseId;
        final result = await _api.post('/api/ai/proxy', proxyBody);
        return http.Response(jsonEncode(result), 200, headers: {
          'Content-Type': 'application/json',
        });
      } on ApiException catch (e) {
        // 转成调用方可解析的 error 结构，避免 Key 泄漏（服务端已脱敏）
        return http.Response(
          jsonEncode({'error': {'message': e.message}}),
          e.statusCode,
          headers: {'Content-Type': 'application/json'},
        );
      } catch (_) {
        return http.Response(
          jsonEncode({'error': {'message': '网络异常，请检查网络后重试'}}),
          503,
          headers: {'Content-Type': 'application/json'},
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
      headers: {'Content-Type': 'application/json'},
    );
  }
}
