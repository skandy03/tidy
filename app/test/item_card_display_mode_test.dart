import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/models/models.dart';
import 'package:tidy/widgets/item_card.dart';

Item _item({double? price, DateTime? expireDate}) => Item(
      id: 'i1',
      houseId: 'h1',
      spaceId: 's1',
      name: '测试物品',
      quantity: 1,
      unit: '个',
      price: price,
      expireDate: expireDate,
      creatorId: 'u1',
      modifierId: 'u1',
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );

void main() {
  test('v1.15.0 CARD-EN2：默认模式不再自动进价格分支（有价格也走默认卡）', () {
    expect(itemCardDisplayMode(_item(price: 12.5), 'default'), 'default');
  });

  test('显式 price 模式仍渲染价格卡', () {
    expect(itemCardDisplayMode(_item(price: 12.5), 'price'), 'price');
  });

  test('有过期日期时默认模式走 expire 文案（优先于默认卡）', () {
    expect(
      itemCardDisplayMode(_item(price: 12.5, expireDate: DateTime(2026, 6, 1)),
          'default'),
      'expire',
    );
    expect(itemCardDisplayMode(_item(expireDate: DateTime(2026, 6, 1)), 'default'),
        'expire');
  });

  test('其他显式模式原样透传', () {
    expect(itemCardDisplayMode(_item(), 'expire'), 'expire');
    expect(itemCardDisplayMode(_item(), 'price'), 'price');
    expect(itemCardDisplayMode(_item(), 'default'), 'default');
  });
}
