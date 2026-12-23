import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/models/models.dart';

void main() {
  group('ItemDocument 模型（v10 文档附件）', () {
    test('fromJson 映射 snake_case 字段与展示名', () {
      final doc = ItemDocument.fromJson({
        'id': 'doc-1',
        'item_id': 'item-1',
        'original_name': '收据.pdf',
        'display_name': '2026 保修卡',
        'mime': 'application/pdf',
        'size': 2048,
        'uploaded_by': 'user-1',
        'created_at': '2026-12-23T00:00:00Z',
      });
      expect(doc.id, 'doc-1');
      expect(doc.itemId, 'item-1');
      expect(doc.originalName, '收据.pdf');
      expect(doc.displayName, '2026 保修卡');
      expect(doc.shownName, '2026 保修卡');
      expect(doc.mime, 'application/pdf');
      expect(doc.size, 2048);
      expect(doc.uploadedBy, 'user-1');
      expect(doc.createdAt, isNotNull);
      expect(doc.sizeLabel, '2.0 KB');
    });

    test('display_name 为 null 或空串时回落 original_name', () {
      final base = {
        'id': 'doc-2',
        'item_id': 'item-1',
        'original_name': 'IMG_0001.JPG',
        'mime': 'image/jpeg',
        'size': 600,
        'uploaded_by': 'user-1',
      };
      expect(ItemDocument.fromJson(base).shownName, 'IMG_0001.JPG');
      expect(ItemDocument.fromJson({...base, 'display_name': ''}).shownName, 'IMG_0001.JPG');
      expect(ItemDocument.fromJson({...base, 'display_name': '   '}).shownName, 'IMG_0001.JPG');
    });

    test('sizeLabel 覆盖 B/KB/MB', () {
      ItemDocument doc(int size) => ItemDocument(
            id: 'd', itemId: 'i', originalName: 'a.pdf', mime: 'application/pdf',
            size: size, uploadedBy: 'u',
          );
      expect(doc(512).sizeLabel, '512 B');
      expect(doc(1024).sizeLabel, '1.0 KB');
      expect(doc(1024 * 1024).sizeLabel, '1.0 MB');
    });
  });
}
