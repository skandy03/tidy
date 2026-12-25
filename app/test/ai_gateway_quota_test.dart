import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tidy/services/ai_gateway.dart';

const _jsonUtf8 = {'content-type': 'application/json; charset=utf-8'};

void main() {
  test('结构化头 quota 命中', () {
    final r = http.Response('{"detail":"rate limited"}', 429,
        headers: {'x-tidy-rate-reason': 'quota'});
    expect(AiGateway.isQuotaExceeded(r), isTrue);
  });

  test('旧服务端无头时中文文案兜底命中', () {
    final r = http.Response.bytes(utf8.encode('{"detail":"今日家庭 AI 用量已达上限（1/1）"}'), 429,
        headers: _jsonUtf8);
    expect(AiGateway.isQuotaExceeded(r), isTrue);
    final r2 = http.Response.bytes(utf8.encode('{"detail":"已达上限"}'), 429,
        headers: _jsonUtf8);
    expect(AiGateway.isQuotaExceeded(r2), isTrue);
  });

  test('限流 429 与非 429 不命中', () {
    final r = http.Response.bytes(utf8.encode('{"detail":"请求过于频繁，请稍后再试"}'), 429,
        headers: _jsonUtf8);
    expect(AiGateway.isQuotaExceeded(r), isFalse);
    final r2 = http.Response.bytes(utf8.encode('{"detail":"已达上限"}'), 200,
        headers: {'x-tidy-rate-reason': 'quota'});
    expect(AiGateway.isQuotaExceeded(r2), isFalse);
  });
}
