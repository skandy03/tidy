import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/api/codes_api.dart';

/// P3-6：bind 短码归属兜底校验文案 单元测试。
///
/// 覆盖三分支（item 打开 / space 打开 / move 移库）的归属判定：
/// 同家庭放行、跨家庭拒绝并提示「标签属于其他家庭」，以及 currentHouseId /
/// resolvedHouseId 为空时不拦截的兜底分支。
void main() {
  group('shortCodeOwnershipMessage', () {
    test('同家庭：放行（打开）', () {
      expect(
        shortCodeOwnershipMessage(
          resolvedHouseId: 'home-a',
          currentHouseId: 'home-a',
          action: '打开',
        ),
        isNull,
      );
    });

    test('跨家庭：拒绝并提示「标签属于其他家庭，无法打开」', () {
      expect(
        shortCodeOwnershipMessage(
          resolvedHouseId: 'home-b',
          currentHouseId: 'home-a',
          action: '打开',
        ),
        '标签属于其他家庭，无法打开',
      );
    });

    test('跨家庭：移库分支提示「标签属于其他家庭，无法移库」', () {
      expect(
        shortCodeOwnershipMessage(
          resolvedHouseId: 'home-b',
          currentHouseId: 'home-a',
          action: '移库',
        ),
        '标签属于其他家庭，无法移库',
      );
    });

    test('当前家庭为空：不拦截（放行）', () {
      expect(
        shortCodeOwnershipMessage(
          resolvedHouseId: 'home-b',
          currentHouseId: null,
          action: '打开',
        ),
        isNull,
      );
    });

    test('resolved 无 houseId：不拦截（放行）', () {
      expect(
        shortCodeOwnershipMessage(
          resolvedHouseId: null,
          currentHouseId: 'home-a',
          action: '移库',
        ),
        isNull,
      );
    });

    test('大小写不同也算跨家庭', () {
      expect(
        shortCodeOwnershipMessage(
          resolvedHouseId: 'Home-A',
          currentHouseId: 'home-a',
          action: '打开',
        ),
        '标签属于其他家庭，无法打开',
      );
    });
  });
}
