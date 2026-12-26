import 'dart:convert';
import 'dart:io';

import 'package:csv/csv.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../api/api_client.dart';
import '../api/export_api.dart';
import '../api/items_api.dart';
import '../api/meta_api.dart';
import '../api/spaces_api.dart';
import '../models/models.dart';
import 'order_extract_service.dart' show OrderDraftItem;

/// 导入预检结果（JSON/ZIP 来自服务端 dry_run，CSV 由客户端按行统计）。
/// v1.13.9 第 9 项：CSV 公式注入转义。以 `=` `+` `-` `@` 或制表符/回车开头的单元格，
/// 导出前前置单引号，避免 Excel/WPS 打开即执行公式；导入时再剥离该前缀还原原文。
const List<String> _csvFormulaPrefixes = ['=', '+', '-', '@', '\t', '\r'];

String escapeCsvFormulaCell(String value) {
  if (value.isEmpty) return value;
  if (_csvFormulaPrefixes.any((p) => value.startsWith(p))) return "'$value";
  return value;
}

/// 单元格是否带导出侧加的公式转义前缀（导入预览计数用）。
bool isCsvFormulaEscaped(String value) =>
    value.length > 1 &&
    value.startsWith("'") &&
    _csvFormulaPrefixes.any((p) => value.substring(1).startsWith(p));

/// 导入时还原导出侧的转义：仅当前导单引号后紧跟公式前缀时才剥离，
/// 否则原样返回（避免误伤以单引号开头的正常名称）。
String unescapeCsvFormulaCell(String value) {
  if (!isCsvFormulaEscaped(value)) return value;
  return value.substring(1);
}

class ImportPreview {
  final int createdItems;
  final int reusedItems;
  final int skippedItems;
  final int images;

  /// CSV 含「家庭」列时的不同家庭数（>1 提示归属不保留）；JSON/ZIP 恒为 0。
  final int familyCount;

  /// v1.13.9 第 9 项：CSV 中带公式转义前缀（`'=` 等）的单元格数，>0 时预览提示已还原。
  final int escapedCells;

  const ImportPreview({
    required this.createdItems,
    required this.reusedItems,
    required this.skippedItems,
    required this.images,
    this.familyCount = 0,
    this.escapedCells = 0,
  });

  factory ImportPreview.fromReport(Map<String, dynamic> report) {
    int count(String key) {
      final map = (report[key] as Map?)?.cast<String, dynamic>() ?? {};
      return (map['items'] as num?)?.toInt() ?? 0;
    }
    return ImportPreview(
      createdItems: count('created'),
      reusedItems: count('reused'),
      skippedItems: count('skipped'),
      images: (report['images_written'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 数据导出 / 导入：数据源为服务器（/api/export 与 /api/import）。
/// 页面入口与方法签名保持不变。
class ImportExportService {
  final ApiClient _api;
  late final ExportApi _exportApi;
  late final ItemsApi _itemsApi;
  late final SpacesApi _spacesApi;
  late final MetaApi _metaApi;

  ImportExportService(this._api) {
    _exportApi = ExportApi(_api);
    _itemsApi = ItemsApi(_api);
    _spacesApi = SpacesApi(_api);
    _metaApi = MetaApi(_api);
  }

  /// 导出 JSON：直接使用服务器全量导出（manifest.json）。
  Future<String> exportToJson(String houseId) async {
    final jsonContent = await _exportApi.exportJson();
    final dir = await getTemporaryDirectory();
    final timestamp = _formatTimestamp(DateTime.now());
    final file = File(p.join(dir.path, 'tidy_export_$timestamp.json'));
    await file.writeAsString(jsonContent);
    return file.path;
  }

  /// 导出 CSV：从服务器拉取数据后按原列格式在客户端生成。
  /// v1.7.18 P8：支持多家庭——逐家庭拉取合并，新增「家庭」列标明归属；
  /// 导入端按列头名查列（不看列序），加列对旧文件兼容。
  Future<String> exportToCsv(List<House> houses) async {
    // 全局共享元数据（分类/属性/二级分类不带家庭维度），只拉一次。
    final categories = await _metaApi.listCategories();
    final attributes = await _metaApi.listAttributes();
    final subcategories = await _metaApi.listSubcategories();

    final categoryMap = {for (var c in categories) c.id: c};
    final subcategoryMap = {for (var sc in subcategories) sc.id: sc};
    final attrMap = {for (var a in attributes) a.id: a};

    String getSpacePath(String? spaceId, Map<String, Space> spaceMap) {
      if (spaceId == null) return '';
      final space = spaceMap[spaceId];
      if (space == null) return '';
      final parts = <String>[];
      Space? current = space;
      while (current != null) {
        parts.insert(0, current.name);
        if (current.parentId != null) {
          current = spaceMap[current.parentId];
        } else {
          current = null;
        }
      }
      return parts.join(' > ');
    }

    final sortedAttrs = attributes.toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    final attrNames = sortedAttrs.map((a) => a.name).toList();

    final systemHeaderNames = {'备注', '创建时间', '更新时间'};
    final csvAttrNames =
        attrNames.where((name) => !systemHeaderNames.contains(name)).toList();

    final baseHeaders = [
      '家庭', '名称', '数量', '单位', '单价', '总价', '分类', '二级分类', '位置', '标签',
      '最低库存阈值',
    ];
    final extendedHeaders = csvAttrNames;
    final systemHeaders = ['备注', '创建时间', '更新时间'];
    final allHeaders = [...baseHeaders, ...extendedHeaders, ...systemHeaders];

    final rows = <List<String>>[];
    rows.add(allHeaders);

    // v1.7.18 P8：逐家庭拉取（items/spaces/属性按家庭维度），合并进同一张表。
    for (final house in houses) {
      final items = await _itemsApi.list(houseId: house.id);
      final spaces = await _spacesApi.list(houseId: house.id);
      final spaceMap = {for (var s in spaces) s.id: s};

      final itemAttrValues = <String, Map<String, String>>{};
      final lowStockThresholds = <String, String>{};
      // N6：一次批量拉全家庭属性（替代逐物品请求，消除 N+1）；
      // 批量失败时回退逐物品模式，不让导出直接挂掉。
      List<ItemAttribute> allAttrs = [];
      try {
        allAttrs = await _itemsApi.listAllAttributes(houseId: house.id);
      } catch (_) {}
      if (allAttrs.isNotEmpty) {
        for (final ia in allAttrs) {
          if (ia.attributeId == '_low_stock_threshold' &&
              ia.value != null &&
              ia.value!.isNotEmpty) {
            lowStockThresholds[ia.itemId] = ia.value!;
            continue;
          }
          final attrName = attrMap[ia.attributeId]?.name;
          if (attrName != null && ia.value != null && ia.value!.isNotEmpty) {
            itemAttrValues.putIfAbsent(ia.itemId, () => {});
            itemAttrValues[ia.itemId]![attrName] = ia.value!;
          }
        }
      } else {
        for (final item in items) {
          try {
            final itemAttrs = await _itemsApi.listAttributes(item.id);
            for (final ia in itemAttrs) {
              if (ia.attributeId == '_low_stock_threshold' &&
                  ia.value != null &&
                  ia.value!.isNotEmpty) {
                lowStockThresholds[item.id] = ia.value!;
                continue;
              }
              final attrName = attrMap[ia.attributeId]?.name;
              if (attrName != null && ia.value != null && ia.value!.isNotEmpty) {
                itemAttrValues.putIfAbsent(item.id, () => {});
                itemAttrValues[item.id]![attrName] = ia.value!;
              }
            }
          } catch (_) {
            // 单个物品属性拉取失败不阻塞导出
          }
        }
      }

      for (final item in items) {
        final categoryName = item.category ??
            (item.categoryId != null
                ? categoryMap[item.categoryId]?.name ?? ''
                : '');
        final subcategoryName = item.subcategoryId != null
            ? subcategoryMap[item.subcategoryId]?.name ?? ''
            : '';
        final attrs = itemAttrValues[item.id] ?? {};
        final isWarranty = item.customAttributes == 'warranty';

        final baseRow = [
          house.name,
          item.name,
          item.quantity.toString(),
          item.unit,
          item.price?.toStringAsFixed(2) ?? '',
          item.price != null ? (item.price! * item.quantity).toStringAsFixed(2) : '',
          categoryName,
          subcategoryName,
          getSpacePath(item.spaceId, spaceMap),
          item.tags ?? '',
          lowStockThresholds[item.id] ?? '',
        ];

        final extendedRow = <String>[];
        for (final dbName in csvAttrNames) {
          if (dbName == '过期日期') {
            if (isWarranty) {
              extendedRow.add(attrs['过期日期'] ?? '');
            } else {
              extendedRow.add(_formatDate(item.expireDate));
            }
          } else if (dbName == '过保日期') {
            if (isWarranty) {
              extendedRow.add(_formatDate(item.expireDate));
            } else {
              extendedRow.add(attrs['过保日期'] ?? '');
            }
          } else if (dbName == '生产日期') {
            extendedRow.add(attrs['生产日期'] ?? _formatDate(item.productionDate));
          } else if (dbName == '保质期') {
            extendedRow.add(attrs['保质期'] ?? (item.shelfLife?.toString() ?? ''));
          } else {
            extendedRow.add(attrs[dbName] ?? '');
          }
        }

        final systemRow = [
          item.note ?? '',
          _formatDateTime(item.createdAt),
          _formatDateTime(item.updatedAt),
        ];

        rows.add([...baseRow, ...extendedRow, ...systemRow]);
      }
    }

    // v1.13.9 第 9 项：逐格转义公式前缀（数字单元格保持原样），防 Excel/WPS 打开即执行
    final safeRows = rows
        .map((row) => row.map(escapeCsvFormulaCell).toList())
        .toList();
    final csvString = const ListToCsvConverter().convert(safeRows);
    final dir = await getTemporaryDirectory();
    final timestamp = _formatTimestamp(DateTime.now());
    final file = File(p.join(dir.path, 'tidy_export_$timestamp.csv'));

    final bom = utf8.encode('\ufeff');
    final csvBytes = utf8.encode(csvString);
    await file.writeAsBytes([...bom, ...csvBytes]);
    return file.path;
  }

  /// 导出 ZIP（含三档图片）：服务器打包，客户端落盘。
  Future<String> exportToZip(String houseId) async {
    final dir = await getTemporaryDirectory();
    final timestamp = _formatTimestamp(DateTime.now());
    final zipPath = p.join(dir.path, 'tidy_export_$timestamp.zip');
    await _exportApi.exportZip(File(zipPath));
    return zipPath;
  }

  /// JSON / ZIP 预检：服务端 dry_run（事务回滚、不写图片），只返回统计。
  Future<ImportPreview> previewImportFile(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) throw Exception('文件不存在');
    return ImportPreview.fromReport(
      await _exportApi.importFile(file, dryRun: true),
    );
  }

  /// CSV 预检：服务端 dry_run 不认 CSV 格式，客户端按行统计。
  /// CSV 导入始终按行新增（不去重），名称为空的行会被跳过。
  Future<ImportPreview> previewCsv(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) throw Exception('文件不存在');
    var content = utf8.decode(await file.readAsBytes());
    if (content.startsWith('\ufeff')) content = content.substring(1);
    final rawRows = const CsvToListConverter().convert(content);
    // v1.13.9 第 9 项：还原导出侧为防公式注入加的单引号前缀（预览与导入的名称都按原文）
    final escapedCells = rawRows
        .expand((row) => row)
        .whereType<String>()
        .where(isCsvFormulaEscaped)
        .length;
    final rows = rawRows
        .map((row) => row
            .map((c) => c is String ? unescapeCsvFormulaCell(c) : c)
            .toList())
        .toList();
    if (rows.isEmpty) throw Exception('CSV文件为空');
    final header = rows.first.map((e) => e.toString()).toList();
    final nameIdx = _findIndex(header, '名称');
    if (nameIdx == -1) throw Exception('CSV缺少"名称"列');
    // v1.7.18 P8：检测「家庭」列——本应用多家庭导出会带此列，
    // 不同家庭数 >1 时由页面在确认弹窗提示「归属不保留」。
    final familyIdx = _findIndex(header, '家庭');
    final families = <String>{};
    var created = 0;
    var skipped = 0;
    for (var i = 1; i < rows.length; i++) {
      final row = rows[i];
      final name = nameIdx < row.length ? _getCellValue(row, nameIdx).trim() : '';
      if (name.isEmpty) {
        skipped++;
      } else {
        created++;
      }
      if (familyIdx != -1 && familyIdx < row.length) {
        final f = _getCellValue(row, familyIdx).trim();
        if (f.isNotEmpty) families.add(f);
      }
    }
    return ImportPreview(
      createdItems: created,
      reusedItems: 0,
      skippedItems: skipped,
      images: 0,
      familyCount: families.length,
      escapedCells: escapedCells,
    );
  }

  /// 导入 JSON / CSV / ZIP：统一走服务器 /api/import（dry_run=false 直接写入）。
  /// 服务器导入按 id 幂等（已存在则复用）。
  Future<ImportResult> importFromJson(String filePath, String targetHouseId) async {
    return _importFile(filePath, targetHouseId);
  }

  Future<ImportResult> importFromCsv(String filePath, String houseId) async {
    // CSV 是客户端自定义格式，服务器无法解析；先在客户端解析再通过 API 写入。
    return _importCsvViaApi(filePath, houseId);
  }

  Future<ImportResult> importFromZip(String filePath, String houseId) async {
    return _importFile(filePath, houseId);
  }

  Future<ImportResult> _importFile(String filePath, String houseId) async {
    final file = File(filePath);
    if (!await file.exists()) throw Exception('文件不存在');

    final report = await _exportApi.importFile(file, dryRun: false);
    final created = (report['created'] as Map?)?.cast<String, dynamic>() ?? {};
    final itemCount = (created['items'] as num?)?.toInt() ?? 0;
    final spaceCount = (created['spaces'] as num?)?.toInt() ?? 0;

    return ImportResult(
      success: true,
      houseId: houseId,
      houseName: '',
      itemCount: itemCount,
      spaceCount: spaceCount,
      message: '成功导入 $itemCount 个物品',
    );
  }

  /// CSV 导入（v1.7.7 服务端化）：客户端解析 CSV → 组装 manifest JSON →
  /// 一次性提交 /api/import。服务端单事务，失败整体回滚，不会留下半截数据；
  /// 服务端按 id 幂等（已存在则复用），重复导入不会翻倍。
  Future<ImportResult> _importCsvViaApi(String filePath, String houseId) async {
    final file = File(filePath);
    if (!await file.exists()) throw Exception('文件不存在');

    var bytes = await file.readAsBytes();
    var content = utf8.decode(bytes);
    if (content.startsWith('\ufeff')) {
      content = content.substring(1);
    }

    // v1.13.9 第 9 项：还原导出侧的公式转义前缀，保证「导出→导入」物品名保持原文
    final rows = const CsvToListConverter()
        .convert(content)
        .map((row) => row
            .map((c) => c is String ? unescapeCsvFormulaCell(c) : c)
            .toList())
        .toList();
    if (rows.isEmpty) throw Exception('CSV文件为空');

    final header = rows.first.map((e) => e.toString()).toList();
    final nameIdx = _findIndex(header, '名称');
    final quantityIdx = _findIndex(header, '数量');
    final unitIdx = _findIndex(header, '单位');
    final priceIdx = _findIndex(header, '单价');
    final categoryIdx = _findIndex(header, '分类');
    final subcategoryIdx = _findIndex(header, '二级分类');
    final spaceIdx = _findIndex(header, '位置');
    final tagsIdx = _findIndex(header, '标签');
    final lowStockIdx = _findIndex(header, '最低库存阈值') != -1
        ? _findIndex(header, '最低库存阈值')
        : _findIndex(header, '最低库存提醒');
    final noteIdx = _findIndex(header, '备注');

    if (nameIdx == -1) throw Exception('CSV缺少"名称"列');

    final spaces = await _spacesApi.list(houseId: houseId);
    var pendingSpace = spaces.firstWhere(
      (s) => s.type == 'pending',
      orElse: () => spaces.isNotEmpty ? spaces.first : Space(
        id: '', houseId: houseId, name: '', type: 'pending',
        createdAt: DateTime.now(), updatedAt: DateTime.now(),
      ),
    );

    // 全局共享分类 / 属性
    final categories = await _metaApi.listCategories();
    final categoryNameMap = {for (var c in categories) c.name: c};
    final newCategoryIds = <String, String>{};

    final existingSubcategories = await _metaApi.listSubcategories();
    final subcategoryNameMap = <String, Map<String, Subcategory>>{};
    for (final sc in existingSubcategories) {
      subcategoryNameMap.putIfAbsent(sc.categoryId, () => {});
      subcategoryNameMap[sc.categoryId]![sc.name] = sc;
    }
    final newSubcategoryIds = <String, String>{};

    final existingAttributes = await _metaApi.listAttributes();
    final attrNameToId = {for (var a in existingAttributes) a.name: a.id};

    final baseHeaderNames = {
      '家庭', '名称', '数量', '单位', '单价', '总价', '分类', '二级分类', '位置', '标签',
      '最低库存阈值', '备注', '创建时间', '更新时间',
    };

    final extendedAttrNames = <String>[];
    for (final h in header) {
      final trimmed = h.trim();
      if (!baseHeaderNames.contains(trimmed) && trimmed.isNotEmpty) {
        extendedAttrNames.add(trimmed);
      }
    }

    // ---- manifest 累积器：全部行进同一事务，服务端失败整体回滚 ----
    final spacesManifest = <Map<String, dynamic>>[];
    final categoriesManifest = <Map<String, dynamic>>[];
    final subcategoriesManifest = <Map<String, dynamic>>[];
    final attributesManifest = <Map<String, dynamic>>[];
    final itemAttributesManifest = <Map<String, dynamic>>[];
    final categoryAttributesManifest = <Map<String, dynamic>>[];
    final itemsManifest = <Map<String, dynamic>>[];

    int itemCount = 0;
    int skippedCount = 0;
    final now = DateTime.now();
    final iso = now.toIso8601String();
    const uuid = Uuid();

    for (int i = 1; i < rows.length; i++) {
      final row = rows[i];
      final name = _getCellValue(row, nameIdx).trim();
      if (name.isEmpty) {
        skippedCount++;
        continue;
      }

      final quantityStr = _getCellValue(row, quantityIdx);
      final quantity = int.tryParse(quantityStr) ?? 1;
      final unit = _getCellValue(row, unitIdx);
      final priceStr = _getCellValue(row, priceIdx);
      final price = double.tryParse(priceStr);
      final categoryName = _getCellValue(row, categoryIdx).trim();
      final spacePath = _getCellValue(row, spaceIdx);
      final tagsStr = _getCellValue(row, tagsIdx);
      final note = _getCellValue(row, noteIdx);

      String spaceId = pendingSpace.id;
      if (spacePath.isNotEmpty) {
        final pathParts = spacePath.split('>').map((e) => e.trim()).toList();
        String? parentId;
        for (final partName in pathParts) {
          Space? existingSpace;
          for (final s in spaces) {
            if (s.name == partName &&
                s.houseId == houseId &&
                s.parentId == parentId) {
              existingSpace = s;
              break;
            }
          }
          if (existingSpace != null) {
            spaceId = existingSpace.id;
            parentId = existingSpace.id;
          } else {
            // 只入 manifest，不再逐个调接口——由服务端同一事务创建
            final newId = uuid.v4();
            final type = parentId == null ? 'room' : 'container';
            spacesManifest.add({
              'id': newId,
              'house_id': houseId,
              'name': partName,
              'type': type,
              'parent_id': parentId,
              'created_at': iso,
              'updated_at': iso,
            });
            spaces.add(Space(
              id: newId, houseId: houseId, name: partName,
              type: type, parentId: parentId,
              createdAt: now, updatedAt: now,
            ));
            spaceId = newId;
            parentId = newId;
          }
        }
      }

      String? categoryId;
      if (categoryName.isNotEmpty) {
        categoryId = categoryNameMap[categoryName]?.id ?? newCategoryIds[categoryName];
        if (categoryId == null) {
          categoryId = uuid.v4();
          newCategoryIds[categoryName] = categoryId;
          categoriesManifest.add({
            'id': categoryId,
            'house_id': houseId,
            'name': categoryName,
            'created_at': iso,
          });
        }
      }

      final subcategoryName = _getCellValue(row, subcategoryIdx).trim();
      String? subcategoryId;
      if (subcategoryName.isNotEmpty && categoryId != null) {
        final subkey = '$categoryId|$subcategoryName';
        subcategoryId = subcategoryNameMap[categoryId]?[subcategoryName]?.id
            ?? newSubcategoryIds[subkey];
        if (subcategoryId == null) {
          subcategoryId = uuid.v4();
          newSubcategoryIds[subkey] = subcategoryId;
          subcategoriesManifest.add({
            'id': subcategoryId,
            'category_id': categoryId,
            'name': subcategoryName,
            'created_at': iso,
          });
        }
      }

      final lowStockValue = _getCellValue(row, lowStockIdx);
      final lowStockThreshold = int.tryParse(lowStockValue);

      final extendedValues = <String, String>{};
      for (final attrName in extendedAttrNames) {
        final idx = _findIndex(header, attrName);
        final val = _getCellValue(row, idx);
        if (val.isNotEmpty) {
          extendedValues[attrName] = val;
        }
      }

      final expireDateStr = extendedValues['过期日期'] ?? '';
      final warrantyExpireDateStr = extendedValues['过保日期'] ?? '';
      final productionDateStr = extendedValues['生产日期'] ?? '';
      final shelfLifeStr = extendedValues['保质期'] ?? '';

      DateTime? expireDate = _parseFlexibleDate(expireDateStr);
      DateTime? warrantyExpireDate = _parseFlexibleDate(warrantyExpireDateStr);
      DateTime? productionDate = _parseFlexibleDate(productionDateStr);
      int? shelfLife = int.tryParse(shelfLifeStr);

      String? expireDateSource;
      DateTime? finalExpireDate;

      if (expireDate != null) {
        finalExpireDate = expireDate;
        expireDateSource = 'expire';
      } else if (warrantyExpireDate != null) {
        finalExpireDate = warrantyExpireDate;
        expireDateSource = 'warranty';
      }

      if (finalExpireDate == null && productionDate != null && shelfLife != null) {
        finalExpireDate = productionDate.add(Duration(days: shelfLife));
        expireDateSource = 'expire';
      }

      final id = uuid.v4();
      itemsManifest.add({
        'id': id,
        'house_id': houseId,
        'space_id': spaceId,
        'name': name,
        'quantity': quantity,
        'unit': unit.isEmpty ? '件' : unit,
        'price': price,
        'production_date': productionDate?.toIso8601String(),
        'shelf_life': shelfLife,
        'expire_date': finalExpireDate?.toIso8601String(),
        'category': categoryName.isNotEmpty ? categoryName : null,
        'category_id': categoryId,
        'subcategory_id': subcategoryId,
        'tags': tagsStr.isNotEmpty ? tagsStr : null,
        'note': note.isNotEmpty ? note : null,
        'custom_attributes': expireDateSource,
        'creator_id': 'user',
        'modifier_id': 'user',
        'created_at': iso,
        'updated_at': iso,
      });
      itemCount++;

      final categoryAttrIds = <String>[];

      for (final entry in extendedValues.entries) {
        final csvAttrName = entry.key;
        final attrValue = entry.value;

        if (csvAttrName == '过期日期' || csvAttrName == '过保日期') continue;

        var attrId = attrNameToId[csvAttrName];
        if (attrId == null) {
          attrId = uuid.v4();
          attrNameToId[csvAttrName] = attrId;
          attributesManifest.add({
            'id': attrId,
            'house_id': houseId,
            'name': csvAttrName,
            'type': _inferAttributeType(csvAttrName),
            'created_at': iso,
          });
        }

        itemAttributesManifest.add({
          'item_id': id,
          'attribute_id': attrId,
          'value': attrValue,
        });

        if (categoryId != null && !categoryAttrIds.contains(attrId)) {
          categoryAttrIds.add(attrId);
        }
      }

      if (lowStockThreshold != null && lowStockThreshold >= 0) {
        itemAttributesManifest.add({
          'item_id': id,
          'attribute_id': '_low_stock_threshold',
          'value': lowStockThreshold.toString(),
        });
      }

      // 分类-属性绑定：服务端按复合主键幂等，已有绑定自动复用不会重复
      for (final attrId in categoryAttrIds) {
        categoryAttributesManifest.add({
          'category_id': categoryId,
          'attribute_id': attrId,
        });
      }
    }

    // ---- 组装 manifest，写临时 JSON，单事务提交 ----
    final manifest = {
      'schema_version': 1,
      'exported_at': iso,
      'tables': {
        'spaces': spacesManifest,
        'items': itemsManifest,
        'categories': categoriesManifest,
        'subcategories': subcategoriesManifest,
        'attributes': attributesManifest,
        'item_attributes': itemAttributesManifest,
        'category_attributes': categoryAttributesManifest,
      },
    };

    final dir = await getTemporaryDirectory();
    final tmp = File(p.join(dir.path, 'csv_import_${uuid.v4()}.json'));
    await tmp.writeAsString(jsonEncode(manifest));

    try {
      final report = await _exportApi.importFile(tmp, dryRun: false);
      final created = (report['created'] as Map?)?.cast<String, dynamic>() ?? {};
      final itemCount2 = (created['items'] as num?)?.toInt() ?? itemCount;
      final spaceCount = (created['spaces'] as num?)?.toInt() ?? 0;

      return ImportResult(
        success: true,
        houseId: houseId,
        houseName: '',
        itemCount: itemCount2,
        spaceCount: spaceCount,
        message: skippedCount > 0
            ? '成功导入 $itemCount2 个物品（新增空间 $spaceCount 个，跳过 $skippedCount 行空名称）'
            : '成功导入 $itemCount2 个物品（新增空间 $spaceCount 个）',
      );
    } finally {
      // 临时 manifest 清理（失败也要清）
      if (await tmp.exists()) {
        try {
          await tmp.delete();
        } catch (_) {}
      }
    }
  }

  /// 订单草稿批量入库（v1.7.15 订单导入批）：预览确认页的完整行组装
  /// 最小 manifest（items + 复用 pending 空间），走 /api/import 单事务。
  /// 不带分类/空间归属（与 CSV 导入同款：默认进 pending 空间，后续可编辑）；
  /// 购买日期有则随 purchase_date 入库。服务端按 id 幂等。
  Future<ImportResult> importOrderDrafts(
    List<OrderDraftItem> drafts, {
    required String houseId,
  }) async {
    if (drafts.isEmpty) throw Exception('没有可入库的条目');

    final spaces = await _spacesApi.list(houseId: houseId);
    final pendingSpace = spaces.firstWhere(
      (s) => s.type == 'pending',
      orElse: () => spaces.isNotEmpty ? spaces.first : Space(
        id: '', houseId: houseId, name: '', type: 'pending',
        createdAt: DateTime.now(), updatedAt: DateTime.now(),
      ),
    );

    final now = DateTime.now();
    final iso = now.toIso8601String();
    const uuid = Uuid();

    final itemsManifest = <Map<String, dynamic>>[];
    for (final d in drafts) {
      final qty = d.quantity;
      if (d.name.trim().isEmpty || qty == null || qty <= 0) continue;
      DateTime? purchaseDate;
      if (d.purchaseDate != null && d.purchaseDate!.isNotEmpty) {
        purchaseDate = DateTime.tryParse(d.purchaseDate!);
      }
      itemsManifest.add({
        'id': uuid.v4(),
        'house_id': houseId,
        'space_id': pendingSpace.id,
        'name': d.name.trim(),
        'quantity': qty,
        'unit': '件',
        'price': d.price,
        'purchase_date': purchaseDate?.toIso8601String(),
        'created_at': iso,
        'updated_at': iso,
      });
    }
    if (itemsManifest.isEmpty) throw Exception('没有可入库的条目');

    final manifest = {
      'schema_version': 1,
      'exported_at': iso,
      'tables': {
        'items': itemsManifest,
      },
    };

    final dir = await getTemporaryDirectory();
    final tmp = File(p.join(dir.path, 'order_import_${uuid.v4()}.json'));
    await tmp.writeAsString(jsonEncode(manifest));

    try {
      final report = await _exportApi.importFile(tmp, dryRun: false);
      final created = (report['created'] as Map?)?.cast<String, dynamic>() ?? {};
      final itemCount = (created['items'] as num?)?.toInt() ?? itemsManifest.length;
      return ImportResult(
        success: true,
        houseId: houseId,
        houseName: '',
        itemCount: itemCount,
        spaceCount: 0,
        message: '成功导入 $itemCount 个物品',
      );
    } finally {
      if (await tmp.exists()) {
        try {
          await tmp.delete();
        } catch (_) {}
      }
    }
  }

  int _findIndex(List<String> header, String name) {
    for (int i = 0; i < header.length; i++) {
      if (header[i].trim() == name) return i;
    }
    return -1;
  }

  String _getCellValue(List<dynamic> row, int index) {
    if (index == -1 || index >= row.length) return '';
    return row[index]?.toString() ?? '';
  }

  DateTime? _parseFlexibleDate(String value) {
    if (value.isEmpty) return null;
    final d = DateTime.tryParse(value);
    if (d != null) return d;
    final parts = value.split(RegExp(r'[/\-年月日]'));
    if (parts.length >= 3) {
      final year = int.tryParse(parts[0]);
      final month = int.tryParse(parts[1]);
      final day = int.tryParse(parts[2]);
      if (year != null && month != null && day != null) {
        return DateTime(year, month, day);
      }
    }
    return null;
  }

  String _formatDate(DateTime? dt) {
    if (dt == null) return '';
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }

  String _formatDateTime(DateTime? dt) {
    if (dt == null) return '';
    return dt.toIso8601String();
  }

  String _formatTimestamp(DateTime dt) {
    return '${dt.year}${dt.month.toString().padLeft(2, '0')}${dt.day.toString().padLeft(2, '0')}_${dt.hour.toString().padLeft(2, '0')}${dt.minute.toString().padLeft(2, '0')}${dt.second.toString().padLeft(2, '0')}';
  }

  String _inferAttributeType(String name) {
    final dateNames = {'生产日期', '过期日期', '开封日期', '购买日期', '过保日期'};
    final durationNames = {'保质期', '保修期'};
    final multiSelectNames = {'储存方式'};
    final linkNames = {'链接', '网址', '购买链接', '官网', '参考链接', 'URL'};
    if (dateNames.contains(name)) return 'date';
    if (durationNames.contains(name)) return 'duration';
    if (multiSelectNames.contains(name)) return 'multi_select';
    if (linkNames.contains(name)) return 'link';
    return 'text';
  }
}

class ImportResult {
  final bool success;
  final String houseId;
  final String houseName;
  final int itemCount;
  final int spaceCount;
  final String message;
  final Map<String, String> idMapping;

  ImportResult({
    required this.success,
    required this.houseId,
    required this.houseName,
    required this.itemCount,
    required this.spaceCount,
    required this.message,
    this.idMapping = const {},
  });
}
