import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:tidy/services/notification_service.dart';
import 'package:tidy/utils/stable_hash.dart';

/// v1.13.13 第 13 项（F3）：通知 ID 唯一性与锁屏隐私。
/// ① 通知 ID 不再是 `String.hashCode + offset`，改稳定 SHA-256 截断 + 查重盐；
/// ② 四处 AndroidNotificationDetails 的 visibility 一律 private（锁屏不显示物品名/借用人）。
void main() {
  group('stableHash32（SHA-256 首个 32 位字）', () {
    test('标准向量与 Python hashlib 一致', () {
      String h(String s) => stableHash32(s).toRadixString(16).padLeft(8, '0');
      expect(h(''), 'e3b0c442');
      expect(h('abc'), 'ba7816bf');
      expect(h('abcd'), '88d4266f');
    });
  });

  group('通知 ID 唯一性', () {
    test('不同 itemId / loanId 派生出的 ID 不碰撞', () {
      final seen = <int, String>{};
      for (var i = 0; i < 500; i++) {
        for (final offset in [7, 3, 1, 0, -1]) {
          final key = 'item:item-$i';
          final id = NotificationService.notificationIdFor(key, offset);
          expect(id >= 0, isTrue);
          final owner = seen[id];
          expect(owner == null || owner == key, isTrue,
              reason: 'id $id 被 $owner 与 $key 共用');
          seen[id] = key;
        }
        final loanKey = 'loan:loan-$i';
        final loanId = NotificationService.notificationIdFor(loanKey, 2);
        final owner = seen[loanId];
        expect(owner == null || owner == loanKey, isTrue,
            reason: 'id $loanId 被 $owner 与 $loanKey 共用');
        seen[loanId] = loanKey;
      }
    });

    test('同一键同偏移重复派生结果一致（取消/重排路径可复算）', () {
      final a = NotificationService.notificationIdFor('loan:fixed-1', 2);
      final b = NotificationService.notificationIdFor('loan:fixed-1', 2);
      expect(a, b);
    });

    test('ID 不再是 String.hashCode + offset', () {
      for (final key in [
        'loan:a',
        'item:b',
        'item:00000000-0000-4000-8000-000000000001',
      ]) {
        expect(NotificationService.notificationIdFor(key, 2), isNot(key.hashCode + 2));
      }
    });
  });

  group('锁屏隐私', () {
    test('源码不再出现 NotificationVisibility.public，四处均为 private', () {
      final src = File('lib/services/notification_service.dart').readAsStringSync();
      expect(src.contains('NotificationVisibility.public'), isFalse);
      expect('NotificationVisibility.private'.allMatches(src).length, 4);
    });
  });
}
