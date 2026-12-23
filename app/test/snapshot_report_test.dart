import 'package:flutter_test/flutter_test.dart';
import 'package:tidy/models/models.dart';
import 'package:tidy/services/snapshot_report_service.dart';

Space _space(String id, String name, {String? parentId}) => Space(
      id: id,
      houseId: 'h1',
      name: name,
      parentId: parentId,
      type: 'room',
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 1, 1),
    );

Item _item(String id, String name, String spaceId,
        {double? price, int quantity = 1, String? category, String? note, String? tags, String? barcode}) =>
    Item(
      id: id,
      houseId: 'h1',
      spaceId: spaceId,
      name: name,
      quantity: quantity,
      unit: '个',
      price: price,
      category: category,
      note: note,
      tags: tags,
      barcode: barcode,
      creatorId: 'u1',
      modifierId: 'u1',
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 1, 1),
    );

void main() {
  final spaces = [
    _space('s1', '主卧'),
    _space('s2', '衣柜', parentId: 's1'),
    _space('s3', '抽屉', parentId: 's2'),
    _space('s4', '客厅'),
  ];
  final items = [
    _item('i1', '未估值相机', 's1', quantity: 1, price: null, note: '无价'),
    _item('i2', '台灯', 's3', quantity: 2, price: 12.5, category: '灯具', note: '含\n换行'),
    _item('i3', '沙发', 's4', quantity: 1, price: 0, tags: 'secret@example.com',
        barcode: 'http://api/access_token=xyz'),
  ];

  group('SnapshotReportService', () {
    test('subtreeSpaceIds：三层树 / 叶子 / 未知 id', () {
      expect(SnapshotReportService.subtreeSpaceIds(spaces, 's1'), {'s1', 's2', 's3'});
      expect(SnapshotReportService.subtreeSpaceIds(spaces, 's3'), {'s3'});
      expect(SnapshotReportService.subtreeSpaceIds(spaces, 'unknown'), isEmpty);
    });

    test('itemsInScope：全家庭含全部，单空间仅子树，未估值也在结果中', () {
      expect(SnapshotReportService.itemsInScope(spaces: spaces, items: items).length, 3);
      final scoped = SnapshotReportService.itemsInScope(
          spaces: spaces, items: items, spaceId: 's1');
      expect(scoped.map((e) => e.id).toSet(), {'i1', 'i2'});
      expect(scoped.any((e) => e.price == null), isTrue);
    });

    test('totalValue：仅累加已估值（null 不计、0 计 0）', () {
      expect(SnapshotReportService.totalValue(items), closeTo(25.0, 0.001));
    });

    test('buildText：首行标注、未估值占位、合计仅已估值、无 PII/内部路径', () {
      final text = SnapshotReportService.buildText(
        scopeLabel: '全家庭「我的家」',
        spaces: spaces,
        items: items,
        now: DateTime(2026, 12, 23),
      );
      final lines = text.split('\n');
      expect(lines[0], '只读快照 · 导出于 2026-12-23 · 非实时数据');
      expect(lines[1], '范围：全家庭「我的家」');
      expect(lines[2], contains('共 3 件物品 · 合计估值 ¥25.00（仅累加已估值物品）'));
      expect(text, contains('未估值相机 | 未分类 | 主卧 | 1个 | — | 无价'));
      expect(text, contains('台灯 | 灯具 | 抽屉 | 2个 | ¥12.50'));
      // 诱饵放在不进快照的字段（tags / barcode）
      expect(text, isNot(contains('secret@example.com')));
      expect(text, isNot(contains('http://api/access_token=xyz')));
      expect(text, isNot(contains('@')));
      expect(text, isNot(contains('http')));
    });

    test('buildPdf：返回合法 PDF 字节', () async {
      final bytes = await SnapshotReportService().buildPdf(
        scopeLabel: '空间「主卧」含子空间',
        spaces: spaces,
        items: SnapshotReportService.itemsInScope(spaces: spaces, items: items, spaceId: 's1'),
        now: DateTime(2026, 12, 23),
      );
      expect(bytes.isNotEmpty, isTrue);
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    });

    test('safeSnapshotScope / snapshotYmd8', () {
      expect(safeSnapshotScope(null), '全家庭');
      expect(safeSnapshotScope('a/b:c*主卧'), 'abc主卧');
      expect(safeSnapshotScope('一二三四五六七八九十一二三四五六七八九十一二').length, 20);
      expect(snapshotYmd8(DateTime(2026, 12, 23)), '20261223');
    });
  });
}
