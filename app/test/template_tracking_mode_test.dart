// v1.14.2 R24⑤：模板「只填空字段」——用户已显式选择追踪模式时不覆盖。
import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/pages/add/item_form_page.dart';

void main() {
  group('模板套用不覆盖用户已选追踪模式', () {
    test('用户未显式选择时套用模板追踪模式', () {
      expect(shouldApplyTemplateTrackingMode(false, 'serial'), isTrue);
      expect(shouldApplyTemplateTrackingMode(false, 'qty'), isTrue);
    });

    test('用户已显式选择时不覆盖', () {
      expect(shouldApplyTemplateTrackingMode(true, 'serial'), isFalse);
      expect(shouldApplyTemplateTrackingMode(true, 'qty'), isFalse);
    });

    test('模板未带合法追踪模式时不改动', () {
      expect(shouldApplyTemplateTrackingMode(false, null), isFalse);
      expect(shouldApplyTemplateTrackingMode(false, 'unknown'), isFalse);
    });
  });
}
