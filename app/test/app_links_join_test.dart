import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/pages/profile/invite_scanner_page.dart';

/// P2-12：`tidy://join?c=XXXX` 深链邀请码解析测试。
///
/// 覆盖：标准 URL 形式、纯 4 位 Crockford Base32 文本（手输变体）、大小写归一
/// （一律转大写）、非法字符（排除 0/1/I/L/O/U）、长度错误、错误参数名/协议、
/// 前后空白 trim。
void main() {
  group('parseInviteCode', () {
    test('标准 tidy://join?c=XXXX 解析并转大写', () {
      expect(parseInviteCode('tidy://join?c=Q7ZK'), 'Q7ZK');
      expect(parseInviteCode('tidy://join?c=q7zk'), 'Q7ZK');
    });

    test('纯 4 位 Base32 文本（手输变体）接受并转大写', () {
      expect(parseInviteCode('q7zk'), 'Q7ZK');
      expect(parseInviteCode('A3KZ'), 'A3KZ');
    });

    test('前后空白被 trim', () {
      expect(parseInviteCode('  tidy://join?c=Q7ZK  '), 'Q7ZK');
      expect(parseInviteCode('  q7zk '), 'Q7ZK');
    });

    test('非法字符（0/1/I/L/O/U）拒绝', () {
      expect(parseInviteCode('tidy://join?c=IL0U'), isNull);
      expect(parseInviteCode('tidy://join?c=Q7ZK'), 'Q7ZK'); // 对照组
      expect(parseInviteCode('0123'), isNull);
      expect(parseInviteCode('IL0U'), isNull);
    });

    test('长度错误拒绝（3 位 / 5 位）', () {
      expect(parseInviteCode('tidy://join?c=Q7Z'), isNull);
      expect(parseInviteCode('tidy://join?c=Q7ZKY'), isNull);
      expect(parseInviteCode('q7z'), isNull);
      expect(parseInviteCode('q7zky'), isNull);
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
