import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/models.dart';
import '../providers/ai_provider.dart';
import 'ai_gateway.dart';

/// 订单草稿行：双通道（截图 AI 提取 / CSV·Excel 列映射）的统一输出模型，
/// 经批量预览确认页人工逐行确认后，组装 manifest 单事务入库
/// （v1.7.15 订单导入批。铁律：AI/文件输出永远是草稿，人确认才入库）。
class OrderDraftItem {
  OrderDraftItem({
    required this.name,
    this.quantity,
    this.price,
    this.purchaseDate,
  });

  /// 品名（必填，空即不完整行）。
  String name;

  /// 数量（null 表示未解析到，行不完整，补全后才能入库）。
  int? quantity;

  /// 单价（可选）。
  double? price;

  /// 购买日期 yyyy-MM-dd（可选）。
  String? purchaseDate;

  /// 行完整性：品名非空且数量 ≥1 才能进「确认入库」总数
  /// （定稿决策：字段不全的行标红点改，不达标不进确认数）。
  bool get isComplete =>
      name.trim().isNotEmpty && quantity != null && quantity! > 0;
}

/// 提取失败（网络 / HTTP / 解析），[message] 为面向用户的中文描述。
class OrderExtractException implements Exception {
  OrderExtractException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// 订单截图 AI 提取服务（v1.7.15 E3）。
///
/// 平台无关：prompt 不出现任何电商/购物平台名。借鉴竞品订单导入的
/// 枚举约束 + 严格 JSON + few-shot 范式，内容原创。
class OrderExtractService {
  OrderExtractService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const String _prompt =
      '请从这张订单截图中提取所有商品条目，只输出一个严格的 JSON 数组，'
      '不要输出任何解释文字、代码块标记或其他内容。\n\n'
      '每个条目的格式：{"name": "品名", "quantity": 数量, "price": 单价或null, '
      '"purchase_date": "yyyy-MM-dd或null"}\n\n'
      '提取规则：\n'
      '1. 只提取商品条目，跳过订单号、收货人、地址、运费、优惠券、页眉页脚等非商品内容\n'
      '2. quantity 为正整数；未标数量的商品按 1\n'
      '3. price 为单个商品的成交单价（数字），无法判断时为 null\n'
      '4. purchase_date 从订单时间推断，格式 yyyy-MM-dd；无时间信息时为 null\n'
      '5. 品名保持简洁可读，去掉「包邮」「优惠券」等噪音词\n'
      '6. 若图中没有任何商品条目，输出 []\n\n'
      '输出示例：\n'
      '[{"name": "抽纸", "quantity": 3, "price": 12.9, '
      '"purchase_date": "2026-11-20"}]';

  /// 提取一张截图中的商品条目。失败抛 [OrderExtractException]。
  Future<List<OrderDraftItem>> extractFromImage({
    required File imageFile,
    required AiProviderProvider aiProvider,
    String? houseId,
  }) async {
    // v1.9.5 K4：本机优先、家庭回退——有效模型 ID 为空才拦
    final effectiveModelId = aiProvider.effectiveVisionModelId;
    if (effectiveModelId.isEmpty) {
      throw OrderExtractException('请先在"我的 → AI设置"中配置默认识图模型（本机或家庭公用）');
    }
    AiProvider provider;
    String modelId;
    final localVisionModel = aiProvider.getModel(effectiveModelId);
    if (localVisionModel != null) {
      modelId = localVisionModel.modelId;
      final localProvider = aiProvider.getProvider(localVisionModel.providerId);
      if (localProvider == null) {
        throw OrderExtractException('提供商不存在，请重新配置');
      }
      provider = localProvider;
    } else {
      // 家庭公用 AI：轻量 provider（apiKey 空 → AiGateway 走 /api/ai/proxy）
      modelId = effectiveModelId;
      final now = DateTime.now();
      provider = AiProvider(
        id: 'family-proxy',
        name: '家庭公用',
        apiBaseUrl: '',
        apiPath: '/chat/completions',
        apiKey: '',
        builtInApiKey: '',
        customHeaders: '{}',
        isBuiltIn: false,
        isEnabled: true,
        sortOrder: 0,
        createdAt: now,
        updatedAt: now,
      );
    }

    final bytes = await imageFile.readAsBytes();
    final base64Image = base64Encode(bytes);

    final baseUrl = provider.apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
    final path =
        provider.apiPath.startsWith('/') ? provider.apiPath : '/${provider.apiPath}';

    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Authorization': 'Bearer ${aiProvider.getEffectiveApiKey(provider)}',
    };
    if (provider.customHeaders.isNotEmpty && provider.customHeaders != '{}') {
      try {
        final custom = jsonDecode(provider.customHeaders) as Map<String, dynamic>;
        custom.forEach((k, v) => headers[k] = v.toString());
      } catch (_) {}
    }

    final body = jsonEncode({
      'model': modelId,
      'messages': [
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': _prompt},
            {
              'type': 'image_url',
              'image_url': {'url': 'data:image/jpeg;base64,$base64Image'},
            },
          ],
        },
      ],
      // 多条目数组输出比单品识别长得多，放宽 token 上限
      'max_tokens': 2000,
    });

    late final http.Response response;
    try {
      response = await AiGateway.postCompletion(
        url: Uri.parse('$baseUrl$path'),
        headers: headers,
        body: body,
        timeout: aiInferenceTimeout,
        provider: provider,
        houseId: houseId,
        builtInKey: provider.builtInApiKey,
        client: _client,
      );
    } catch (_) {
      throw OrderExtractException('网络异常，请检查网络后重试');
    }
    if (response.statusCode != 200) {
      String msg = 'HTTP ${response.statusCode}';
      try {
        final errorBody = jsonDecode(response.body) as Map<String, dynamic>;
        final m = errorBody['error']?['message'] ?? errorBody['message'] ?? '';
        if (m.toString().isNotEmpty) msg = m.toString();
      } catch (_) {}
      throw OrderExtractException(msg);
    }

    final responseBody = jsonDecode(response.body) as Map<String, dynamic>;
    final content =
        responseBody['choices']?[0]?['message']?['content'] as String? ?? '';
    return parseDraftItems(content);
  }

  /// 解析 AI 返回内容为草稿列表。与识图链同款容错：
  /// `<think>` 清理 → 代码块剥离 → 首尾中括号截取 → JSON 数组解析。
  /// 提取不到任何条目时抛 [OrderExtractException]。
  List<OrderDraftItem> parseDraftItems(String content) {
    var s = content.trim();
    s = s.replaceAll(
        RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false), '');
    final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(s);
    if (fence != null) s = fence.group(1)!.trim();
    final start = s.indexOf('[');
    final end = s.lastIndexOf(']');
    if (start < 0 || end <= start) {
      throw OrderExtractException('AI 返回格式异常，未能提取到条目');
    }
    s = s.substring(start, end + 1);

    List<dynamic> raw;
    try {
      raw = jsonDecode(s) as List<dynamic>;
    } catch (_) {
      throw OrderExtractException('AI 返回格式异常，未能解析条目');
    }

    final result = <OrderDraftItem>[];
    for (final e in raw) {
      if (e is! Map<String, dynamic>) continue;
      final name = e['name']?.toString().trim() ?? '';
      if (name.isEmpty) continue;
      result.add(OrderDraftItem(
        name: name,
        quantity: parseInt(e['quantity']),
        price: parseDouble(e['price']),
        purchaseDate: normalizeDate(e['purchase_date']?.toString()),
      ));
    }
    if (result.isEmpty) {
      throw OrderExtractException('本张截图没有提取到商品条目');
    }
    return result;
  }

  static int? parseInt(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toInt();
    final cleaned = v.toString().replaceAll(RegExp(r'[^\d]'), '');
    if (cleaned.isEmpty) return null;
    return int.tryParse(cleaned);
  }

  static double? parseDouble(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    final cleaned = v.toString().replaceAll(RegExp(r'[^\d.]'), '');
    if (cleaned.isEmpty) return null;
    return double.tryParse(cleaned);
  }

  /// 日期归一化为 yyyy-MM-dd；无法解析时返回 null。
  static String? normalizeDate(String? raw) {
    if (raw == null) return null;
    final s = raw.trim();
    if (s.isEmpty || s.toLowerCase() == 'null') return null;
    final m = RegExp(r'^(\d{4})[./年\-]\s*(\d{1,2})[./月\-]\s*(\d{1,2})').firstMatch(s);
    if (m == null) return null;
    final y = m.group(1)!;
    final mo = m.group(2)!.padLeft(2, '0');
    final d = m.group(3)!.padLeft(2, '0');
    try {
      final date = DateTime.parse('$y-$mo-$d');
      return '${date.year.toString().padLeft(4, '0')}-'
          '${date.month.toString().padLeft(2, '0')}-'
          '${date.day.toString().padLeft(2, '0')}';
    } catch (_) {
      return null;
    }
  }
}
