import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/pages/profile/invite_scanner_page.dart';

/// P2-12：`tidy://join?c=XXXX` 深链邀请码解析测试。
///
/// 覆盖：标准 URL 形式、纯 Crockford Base32 码文本（手输变体）、大小写归一
/// （一律转大写）、非法字符（排除 0/1/I/L/O/U）、长度错误、错误参数名/协议、
/// 前后空白 trim。
/// v1.13.12 第 1 项：邀请码改为 6 位（解析区间放宽为 4~8 位，兼容存量 4 位码）。
void main() {
  group('parseInviteCode', () {
    test('标准 tidy://join?c=XXXX 解析并转大写（6 位新码 / 4 位存量码）', () {
      expect(parseInviteCode('tidy://join?c=8CJW2M'), '8CJW2M');
      expect(parseInviteCode('tidy://join?c=8cjw2m'), '8CJW2M');
      expect(parseInviteCode('tidy://join?c=Q7ZK'), 'Q7ZK');
      expect(parseInviteCode('tidy://join?c=q7zk'), 'Q7ZK');
    });

    test('纯 Base32 码文本（手输变体）接受并转大写', () {
      expect(parseInviteCode('8cjw2m'), '8CJW2M');
      expect(parseInviteCode('q7zk'), 'Q7ZK');
      expect(parseInviteCode('A3KZ'), 'A3KZ');
    });

    test('前后空白被 trim', () {
      expect(parseInviteCode('  tidy://join?c=8CJW2M  '), '8CJW2M');
      expect(parseInviteCode('  tidy://join?c=Q7ZK  '), 'Q7ZK');
      expect(parseInviteCode('  q7zk '), 'Q7ZK');
    });

    test('非法字符（0/1/I/L/O/U）拒绝', () {
      expect(parseInviteCode('tidy://join?c=IL0U'), isNull);
      expect(parseInviteCode('tidy://join?c=Q7ZK'), 'Q7ZK'); // 对照组
      expect(parseInviteCode('0123'), isNull);
      expect(parseInviteCode('IL0U'), isNull);
      expect(parseInviteCode('8CJW20'), isNull); // 6 位但含 0
    });

    test('长度错误拒绝（3 位 / 9 位；4~8 位为兼容区间）', () {
      expect(parseInviteCode('tidy://join?c=Q7Z'), isNull);
      expect(parseInviteCode('tidy://join?c=8CJW2M8CJ'), isNull);
      expect(parseInviteCode('q7z'), isNull);
      expect(parseInviteCode('8cjw2m8cj'), isNull);
    });

    test('错误参数名/协议/前缀拒绝', () {
      expect(parseInviteCode('tidy://join?x=Q7ZK'), isNull);
      expect(parseInviteCode('tidy://item/abc'), isNull);
      expect(parseInviteCode('tidy://space/abc'), isNull);
      expect(parseInviteCode('http://join?c=Q7ZK'), isNull);
      expect(parseInviteCode('tidy://join'), isNull);
    });
  });
}
