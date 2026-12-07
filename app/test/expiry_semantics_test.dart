import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/domain/expiry_semantics.dart';
import 'package:tidy/models/models.dart';

/// 纯 Dart 单测：now 全部注入，不依赖 Flutter binding / Provider / 网络。
/// 阈值固定传 30（与 settings_provider 默认值一致），验证边界口径。
Item _item(DateTime? expireDate, {String? customAttributes}) => Item(
      id: 'item-1',
      houseId: 'house-1',
      spaceId: 'space-1',
      name: '测试物品',
      quantity: 1,
      unit: '个',
      expireDate: expireDate,
      customAttributes: customAttributes,
      creatorId: 'u-1',
      modifierId: 'u-1',
      createdAt: DateTime(2024, 1, 1),
      updatedAt: DateTime(2024, 1, 1),
    );

void main() {
  // 注入的固定「现在」特意带 23:59 时间部分，用于证明判定按本地日历日，
  // 而不是 24 小时差：今天 00:00 的过期日相对它 diff 仍应为 0。
  final now = DateTime(2026, 12, 7, 23, 59);
  const threshold = 30;

  ExpiryInfo of(DateTime? date, {String? customAttributes}) =>
      ExpiryInfo.ofItem(
        _item(date, customAttributes: customAttributes),
        threshold: threshold,
        now: now,
      );

  test('昨天 → expired，已过期1天 / error', () {
    final info = of(DateTime(2026, 12, 6, 8, 30));
    expect(info.level, ExpiryLevel.expired);
    expect(info.label, '已过期1天');
    expect(info.colorToken, 'error');
    expect(info.semanticsLabel, '过期状态：已过期1天');
  });

  test('今天（带任意时刻）→ today，今日过期 / warning', () {
    final info = of(DateTime(2026, 12, 7, 0, 1));
    expect(info.level, ExpiryLevel.today);
    expect(info.label, '今日过期');
    expect(info.colorToken, 'warning');
    expect(info.semanticsLabel, '过期状态：今日过期');
  });

  test('3天后 → soon，3天后过期 / warning', () {
    final info = of(DateTime(2026, 12, 10));
    expect(info.level, ExpiryLevel.soon);
    expect(info.label, '3天后过期');
    expect(info.colorToken, 'warning');
  });

  test('第30天（等于阈值）→ soon', () {
    final info = of(DateTime(2027, 1, 6));
    expect(info.level, ExpiryLevel.soon);
    expect(info.label, '30天后过期');
    expect(info.colorToken, 'warning');
  });

  test('第31天（超过阈值）→ later，中性 onSurfaceVariant（禁用绿）', () {
    final info = of(DateTime(2027, 1, 7));
    expect(info.level, ExpiryLevel.later);
    expect(info.label, '31天后过期');
    expect(info.colorToken, 'onSurfaceVariant');
  });

  test('null → unknown，显示破折号而非空白', () {
    final info = of(null);
    expect(info.level, ExpiryLevel.unknown);
    expect(info.label, '—');
    expect(info.colorToken, 'onSurfaceVariant');
    expect(info.semanticsLabel, '过期状态：无');
  });

  test('过保日期沿用「过保」后缀，不破坏 warranty 文案', () {
    expect(of(DateTime(2026, 12, 6), customAttributes: 'warranty').label,
        '已过保1天');
    expect(of(DateTime(2026, 12, 7), customAttributes: 'warranty').label,
        '今日过保');
    expect(of(DateTime(2026, 12, 10), customAttributes: 'warranty').label,
        '3天后过保');
  });
}
