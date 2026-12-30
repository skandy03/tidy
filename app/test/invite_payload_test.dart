import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/pages/profile/invite_scanner_page.dart';
import 'package:tidy/utils/invite_quota.dart';

void main() {
  group('v1.15.0 P1-3 邀请码 payload', () {
    test('带 server 参数的链接可解析出码，向后兼容旧码', () {
      expect(parseInviteCode('tidy://join?c=ABCD&server=https%3A%2F%2Fa.com'),
          'ABCD');
      expect(parseInviteCode('tidy://join?c=abcd'), 'ABCD');
      expect(parseInviteCode('abcd'), 'ABCD');
      expect(parseInviteCode('  tidy://join?c=2345  '), '2345');
    });

    test('非邀请码内容返回 null（不误触发加入）', () {
      expect(parseInviteCode('tidy://join?c=AB'), isNull);
      expect(parseInviteCode('hello world'), isNull);
      expect(parseInviteCode(''), isNull);
    });

    test('parseInviteServer 提取目标服务器；缺省/非邀请链接返回 null', () {
      expect(parseInviteServer('tidy://join?c=ABCD&server=https%3A%2F%2Fa.com'),
          'https://a.com');
      expect(parseInviteServer('tidy://join?c=ABCD'), isNull);
      expect(parseInviteServer('tidy://join?c=ABCD&server='), isNull);
      expect(parseInviteServer('https://example.com/join?c=ABCD'), isNull);
    });

    test('sameInviteServer 忽略大小写与末尾斜杠', () {
      expect(sameInviteServer('https://A.com/', 'https://a.com'), isTrue);
      expect(sameInviteServer('https://a.com//', 'https://a.com'), isTrue);
      expect(sameInviteServer('https://a.com', 'https://b.com'), isFalse);
    });
  });

  group('v1.15.0 P1-3 已加入态撤销入口', () {
    test('inviteHasRemainingUses：还有剩余次数才给撤销入口', () {
      expect(inviteHasRemainingUses({'max_uses': 3, 'used_count': 1}), isTrue);
      expect(inviteHasRemainingUses({'max_uses': 3, 'used_count': 3}), isFalse);
      expect(inviteHasRemainingUses({'max_uses': 0, 'used_count': 0}), isFalse);
      expect(inviteHasRemainingUses({'used_count': 1}), isFalse);
      expect(inviteHasRemainingUses({'max_uses': 3}), isTrue);
    });

    test('inviteQuotaText 文案未受影响', () {
      expect(inviteQuotaText({'max_uses': 3, 'used_count': 1}), '已用 1/3 次');
      expect(inviteQuotaText({'max_uses': 0, 'used_count': 0}), '不限次数');
    });
  });

  test('v1.15.0 P1-3 源码守卫：服务端有效期可配 + 客户端不再写死小时数', () {
    final invites =
        File('../server/app/services/invites.py').readAsStringSync();
    expect(invites.contains('TIDY_INVITE_DEFAULT_HOURS'), isTrue);
    expect(invites.contains('def invite_default_hours()'), isTrue);

    final houses = File('../server/app/routers/houses.py').readAsStringSync();
    expect(houses.contains('invite_default_hours()'), isTrue);

    final schemas = File('../server/app/schemas.py').readAsStringSync();
    expect(schemas.contains('expires_hours'), isTrue);

    final api = File('lib/api/family_api.dart').readAsStringSync();
    expect(api.contains("'expires_hours': ?expiresHours"), isTrue);

    final members =
        File('lib/pages/profile/house_members_page.dart').readAsStringSync();
    expect(members.contains('&server='), isTrue);
    expect(members.contains('撤销剩余次数'), isTrue);
  });
}
