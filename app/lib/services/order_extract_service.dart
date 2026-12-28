import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../providers/ai_provider.dart';
import '../providers/family_ai_provider.dart';
import 'ai_candidate_chain.dart';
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

  /// 释放底层连接。调用方按「单次导入一个实例」使用，用完后关闭；
  /// 测试注入的 client 由测试自行管理。
  void close() => _client.close();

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
      '6. 若图中没有任何商品条目，输出 []\n'
      '7. 退款 / 退货 / 售后行不要提取（整单退款行直接跳过）\n'
      '8. price 只填单个商品的成交单价，不要用订单总价或小计代替\n\n'
      '输出示例：\n'
      '[{"name": "抽纸", "quantity": 3, "price": 12.9, '
      '"purchase_date": "2026-11-20"}]';

  /// 提取一张截图中的商品条目。失败抛 [OrderExtractException]。
  ///
  /// v1.11.1：改走识图候选链（本机 → 家庭）+ 失败自动换源，
  /// 候选为空 / 用户关了自动换源时的口径与其它三个调用点一致。
  Future<List<OrderDraftItem>> extractFromImage({
    required File imageFile,
    required AiProviderProvider aiProvider,
    required FamilyAiProvider family,
    String? houseId,
  }) async {
    final candidates = AiCandidateChain.build(
      task: AiCandidateTask.vision,
      aiProvider: aiProvider,
      family: family,
    );
    if (candidates.isEmpty) {
      throw OrderExtractException(
        AiCandidateChain.emptyReason(
          task: AiCandidateTask.vision,
          ai: aiProvider,
          family: family,
        ),
      );
    }

    final bytes = await imageFile.readAsBytes();
    final base64Image = base64Encode(bytes);

    Uri urlBuilder(AiCandidate c) {
      final baseUrl =
          c.provider.apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
      final apiPath =
          c.provider.apiPath.startsWith('/') ? c.provider.apiPath : '/${c.provider.apiPath}';
      return Uri.parse('$baseUrl$apiPath');
    }

    Map<String, String> headersBuilder(AiCandidate c) {
      final headers = <String, String>{
        'Content-Type': 'application/json',
        'Authorization': 'Bearer ${aiProvider.getEffectiveApiKey(c.provider)}',
      };
      if (c.provider.customHeaders.isNotEmpty &&
          c.provider.customHeaders != '{}') {
        try {
          final custom =
              jsonDecode(c.provider.customHeaders) as Map<String, dynamic>;
          custom.forEach((k, v) => headers[k] = v.toString());
        } catch (_) {}
      }
      return headers;
    }

    String bodyBuilder(AiCandidate c) {
      return jsonEncode({
        'model': c.modelId,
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
    }

    List<OrderDraftItem>? lastResult;
    String? lastParseError;

    final response = await AiGateway.postCompletionWithFallback(
      candidates: candidates,
      houseId: houseId,
      client: _client,
      timeout: aiInferenceTimeout,
      urlBuilder: urlBuilder,
      headersBuilder: headersBuilder,
      bodyBuilder: bodyBuilder,
      parseOk: (r) {
        if (r.statusCode != 200) return false;
        try {
          final decoded = jsonDecode(r.body) as Map<String, dynamic>;
          final content =
              decoded['choices']?[0]?['message']?['content'] as String? ?? '';
          lastResult = parseDraftItems(content);
          return true;
        } catch (e) {
          lastParseError = e is OrderExtractException ? e.message : null;
          return false;
        }
      },
      enabled: aiProvider.fallbackEnabled,
    );

    if (response.statusCode != 200 || lastResult == null) {
      if (response.statusCode == 200) {
        throw OrderExtractException(
          lastParseError ?? 'AI 返回格式异常，未能提取到条目',
        );
      }
      String msg = 'HTTP ${response.statusCode}';
      try {
        final errorBody = jsonDecode(response.body) as Map<String, dynamic>;
        final m = errorBody['error']?['message'] ?? errorBody['message'] ?? '';
        if (m.toString().isNotEmpty) msg = m.toString();
      } catch (_) {}
      throw OrderExtractException(msg);
    }

    return lastResult!;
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
    final seenKeys = <String>{};
    for (final e in raw) {
      if (e is! Map<String, dynamic>) continue;
      final name = e['name']?.toString().trim() ?? '';
      if (name.isEmpty) continue;
      // v1.13.12 第 12 项（F5）：退款 / 退货行直接跳过——此前负值被取绝对值后
      // 当成入库行，退货也变成了进货
      if (_isRefundEntry(e)) continue;
      final key = _dedupeKey(e);
      if (key != null && !seenKeys.add(key)) continue;
      result.add(OrderDraftItem(
        name: name,
        quantity: parseInt(e['quantity']),
        // price 只认单价字段：total / subtotal 是总价，不冒充单价
        price: parseDouble(e['price']),
        purchaseDate: normalizeDate(e['purchase_date']?.toString()),
      ));
    }
    if (result.isEmpty) {
      throw OrderExtractException('本张截图没有提取到商品条目');
    }
    return result;
  }

  /// v1.13.12 第 12 项（F5）：严格数值提取。
  ///
  /// 先识别完整数字 token（允许前导负号、小数点、科学计数法），再交给
  /// int.tryParse / double.tryParse。旧做法「删掉所有非数字字符」会把
  /// `-2` 变成 2、`1.5` 变成 15、`2026-01-02` 变成 20260102。
  static final RegExp _numberToken = RegExp(
    r'[+-]?(?:\d+(?:\.\d+)?|\.\d+)(?:[eE][+-]?\d+)?',
  );

  /// 形如 2026-01-02 / 2026/1/2 / 2026年1月2日 的日期串：不是数量。
  static final RegExp _dateLike = RegExp(
    r'^\d{4}\s*[-/.年]\s*\d{1,2}\s*[-/.月]\s*\d{1,2}',
  );

  /// 千分位：12,345.67 → 12345.67（只在数字之间去逗号）。
  static final RegExp _thousandsSep = RegExp(r'(?<=\d),(?=\d{3}(?!\d))');

  static String? _numberTokenOf(dynamic v) {
    if (v == null) return null;
    var s = v.toString().trim();
    if (s.isEmpty) return null;
    if (_dateLike.hasMatch(s)) return null;
    s = s.replaceAll(_thousandsSep, '');
    return _numberToken.firstMatch(s)?.group(0);
  }

  /// 退款 / 退货行判定：显式 type 标记，或数量 / 单价为负。
  static bool _isRefundEntry(Map<String, dynamic> e) {
    final type = e['type']?.toString().trim().toLowerCase() ?? '';
    if (type.isNotEmpty &&
        (type.contains('refund') ||
            type.contains('return') ||
            type.contains('退款') ||
            type.contains('退货'))) {
      return true;
    }
    final q = parseInt(e['quantity']);
    if (q != null && q < 0) return true;
    final p = parseDouble(e['price']);
    if (p != null && p < 0) return true;
    return false;
  }

  /// 批内去重键：订单号 + 行号（AI 重复输出同一行时只留一条）。
  /// 没有订单号时不参与去重，避免不同订单的同一行号被误合并。
  static String? _dedupeKey(Map<String, dynamic> e) {
    final orderNo =
        (e['order_no'] ?? e['order_id'] ?? e['order'] ?? '').toString().trim();
    if (orderNo.isEmpty) return null;
    final lineNo =
        (e['line_no'] ?? e['line'] ?? e['row'] ?? e['seq'] ?? '')
            .toString()
            .trim();
    return '$orderNo#$lineNo';
  }

  static int? parseInt(dynamic v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is num) return v.isFinite ? v.toInt() : null;
    final token = _numberTokenOf(v);
    if (token == null) return null;
    final i = int.tryParse(token);
    if (i != null) return i;
    final d = double.tryParse(token);
    if (d == null || !d.isFinite) return null;
    // 科学计数法或 x.0 写法按整数取；非整数（1.5）拒绝
    return d == d.truncateToDouble() ? d.toInt() : null;
  }

  static double? parseDouble(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.isFinite ? v.toDouble() : null;
    final token = _numberTokenOf(v);
    if (token == null) return null;
    final d = double.tryParse(token);
    return (d != null && d.isFinite) ? d : null;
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
