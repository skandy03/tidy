import 'dart:io';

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

  group('v1.15.0 SLIDE-EN1：过期页右滑「扔掉」= 二次确认后入垃圾桶，不可滑回', () {
    final src = File('lib/pages/home/expired_items_page.dart').readAsStringSync();

    test('只给右侧动作窗，无左侧滑回手势 / 无 Dismissible', () {
      expect(src.contains('_buildEndSlideActions('), isTrue);
      expect(src.contains('startActionPane'), isFalse);
      expect(src.contains('Dismissible'), isFalse);
    });

    test('扔掉前必须二次确认，确认后移入垃圾桶空间（可从回收站找回）', () {
      expect(src.contains("title: '扔掉物品'"), isTrue);
      expect(src.contains('确定将「\${item.name}」移至垃圾桶吗？'), isTrue);
      expect(src.contains("confirmLabel: '扔掉'"), isTrue);
      expect(src.contains('await itemProvider.moveItem(item, trashSpace.id)'), isTrue);
      expect(src.contains("semanticsLabel: '扔掉，移至垃圾桶，可在垃圾桶找回'"), isTrue);
      expect(src.contains('不属不可逆操作（U7 语义纠正）'), isTrue);
    });

    test('未确认 / 找不到垃圾桶空间 → 不移动', () {
      expect(src.contains('if (trashSpace.id.isEmpty) {'), isTrue);
      expect(src.contains("Text('未找到垃圾桶空间')"), isTrue);
      expect(src.contains('if (confirmed ?? false) {'), isTrue);
    });
  });
}
