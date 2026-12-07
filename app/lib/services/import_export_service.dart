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

/// 导入预检结果（JSON/ZIP 来自服务端 dry_run，CSV 由客户端按行统计）。
class ImportPreview {
  final int createdItems;
  final int reusedItems;
  final int skippedItems;
  final int images;

  const ImportPreview({
    required this.createdItems,
    required this.reusedItems,
    required this.skippedItems,
    required this.images,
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
  Future<String> exportToCsv(String houseId) async {
    final items = await _itemsApi.list(houseId: houseId);
    final spaces = await _spacesApi.list(houseId: houseId);
    final categories = await _metaApi.listCategories();
    final attributes = await _metaApi.listAttributes();
    final subcategories = await _metaApi.listSubcategories();

    final spaceMap = {for (var s in spaces) s.id: s};
    final categoryMap = {for (var c in categories) c.id: c};
    final subcategoryMap = {for (var sc in subcategories) sc.id: sc};
    final attrMap = {for (var a in attributes) a.id: a};

    final itemAttrValues = <String, Map<String, String>>{};
    final lowStockThresholds = <String, String>{};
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

    String getSpacePath(String? spaceId) {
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
      '名称', '数量', '单位', '单价', '总价', '分类', '二级分类', '位置', '标签', '最低库存阈值',
    ];
    final extendedHeaders = csvAttrNames;
    final systemHeaders = ['备注', '创建时间', '更新时间'];
    final allHeaders = [...baseHeaders, ...extendedHeaders, ...systemHeaders];

    final rows = <List<String>>[];
    rows.add(allHeaders);

    for (final item in items) {
      final categoryName = item.category ??
          (item.categoryId != null
              ? categoryMap[item.categoryId]?.name ?? ''
              : '');
      final subcategoryName =
          item.subcategoryId != null ? subcategoryMap[item.subcategoryId]?.name ?? '' : '';
      final attrs = itemAttrValues[item.id] ?? {};
      final isWarranty = item.customAttributes == 'warranty';

      final baseRow = [
        item.name,
        item.quantity.toString(),
        item.unit,
        item.price?.toStringAsFixed(2) ?? '',
        item.price != null ? (item.price! * item.quantity).toStringAsFixed(2) : '',
        categoryName,
        subcategoryName,
        getSpacePath(item.spaceId),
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

    final csvString = const ListToCsvConverter().convert(rows);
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
    final rows = const CsvToListConverter().convert(content);
    if (rows.isEmpty) throw Exception('CSV文件为空');
    final header = rows.first.map((e) => e.toString()).toList();
    final nameIdx = _findIndex(header, '名称');
    if (nameIdx == -1) throw Exception('CSV缺少"名称"列');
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
    }
    return ImportPreview(
      createdItems: created,
      reusedItems: 0,
      skippedItems: skipped,
      images: 0,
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

  /// CSV 导入：逐行通过 REST API 创建（物品 + 扩展属性）。
  Future<ImportResult> _importCsvViaApi(String filePath, String houseId) async {
    final file = File(filePath);
    if (!await file.exists()) throw Exception('文件不存在');

    var bytes = await file.readAsBytes();
    var content = utf8.decode(bytes);
    if (content.startsWith('\ufeff')) {
      content = content.substring(1);
    }

    final rows = const CsvToListConverter().convert(content);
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

    final existingSubcategories = await _metaApi.listSubcategories();
    final subcategoryNameMap = <String, Map<String, Subcategory>>{};
    for (final sc in existingSubcategories) {
      subcategoryNameMap.putIfAbsent(sc.categoryId, () => {});
      subcategoryNameMap[sc.categoryId]![sc.name] = sc;
    }

    final existingAttributes = await _metaApi.listAttributes();
    final attrNameToId = {for (var a in existingAttributes) a.name: a.id};

    final baseHeaderNames = {
      '名称', '数量', '单位', '单价', '总价', '分类', '二级分类', '位置', '标签', '最低库存阈值',
      '备注', '创建时间', '更新时间',
    };

    final extendedAttrNames = <String>[];
    for (final h in header) {
      final trimmed = h.trim();
      if (!baseHeaderNames.contains(trimmed) && trimmed.isNotEmpty) {
        extendedAttrNames.add(trimmed);
      }
    }

    int itemCount = 0;
    final now = DateTime.now();

    for (int i = 1; i < rows.length; i++) {
      final row = rows[i];
      final name = _getCellValue(row, nameIdx).trim();
      if (name.isEmpty) continue;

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
            final newSpace = await _spacesApi.create(
              houseId: houseId,
              name: partName,
              parentId: parentId,
              type: parentId == null ? 'room' : 'container',
            );
            spaces.add(newSpace);
            spaceId = newSpace.id;
            parentId = newSpace.id;
          }
        }
      }

      String? categoryId;
      if (categoryName.isNotEmpty) {
        final existingCategory = categoryNameMap[categoryName];
        if (existingCategory != null) {
          categoryId = existingCategory.id;
        } else {
          final created = await _metaApi.createCategory(name: categoryName);
          categoryId = created.id;
          categoryNameMap[categoryName] = created;
        }
      }

      final subcategoryName = _getCellValue(row, subcategoryIdx).trim();
      String? subcategoryId;
      if (subcategoryName.isNotEmpty && categoryId != null) {
        final catSubcats = subcategoryNameMap[categoryId] ?? {};
        final existingSubcat = catSubcats[subcategoryName];
        if (existingSubcat != null) {
          subcategoryId = existingSubcat.id;
        } else {
          final created = await _metaApi.createSubcategory(
            categoryId: categoryId,
            name: subcategoryName,
          );
          subcategoryId = created.id;
          subcategoryNameMap.putIfAbsent(categoryId, () => {});
          subcategoryNameMap[categoryId]![subcategoryName] = created;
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

      final id = const Uuid().v4();
      final newItem = Item(
        id: id,
        houseId: houseId,
        spaceId: spaceId,
        name: name,
        quantity: quantity,
        unit: unit.isEmpty ? '件' : unit,
        price: price,
        productionDate: productionDate,
        shelfLife: shelfLife,
        expireDate: finalExpireDate,
        category: categoryName.isNotEmpty ? categoryName : null,
        categoryId: categoryId,
        subcategoryId: subcategoryId,
        tags: tagsStr.isNotEmpty ? tagsStr : null,
        note: note.isNotEmpty ? note : null,
        customAttributes: expireDateSource,
        creatorId: 'user',
        modifierId: 'user',
        createdAt: now,
        updatedAt: now,
      );
      await _itemsApi.create(newItem);
      itemCount++;

      final itemAttrs = <ItemAttribute>[];
      final categoryAttrIds = <String>[];

      for (final entry in extendedValues.entries) {
        final csvAttrName = entry.key;
        final attrValue = entry.value;

        if (csvAttrName == '过期日期' || csvAttrName == '过保日期') continue;

        var attrId = attrNameToId[csvAttrName];
        if (attrId == null) {
          final created = await _metaApi.createAttribute(
            name: csvAttrName,
            type: _inferAttributeType(csvAttrName),
          );
          attrId = created.id;
          attrNameToId[csvAttrName] = attrId;
        }

        itemAttrs.add(ItemAttribute(
          itemId: id,
          attributeId: attrId,
          value: attrValue,
        ));

        if (categoryId != null && !categoryAttrIds.contains(attrId)) {
          categoryAttrIds.add(attrId);
        }
      }

      if (lowStockThreshold != null && lowStockThreshold >= 0) {
        itemAttrs.add(ItemAttribute(
          itemId: id,
          attributeId: '_low_stock_threshold',
          value: lowStockThreshold.toString(),
        ));
      }

      if (itemAttrs.isNotEmpty) {
        await _itemsApi.replaceAttributes(id, itemAttrs);
      }

      // 把新属性绑定到分类（整体替换，先查后并）
      if (categoryId != null && categoryAttrIds.isNotEmpty) {
        final bound = await _metaApi.listBoundAttributes(categoryId);
        final ids = bound.map((b) => b.id).toList();
        var changed = false;
        for (final attrId in categoryAttrIds) {
          if (!ids.contains(attrId)) {
            ids.add(attrId);
            changed = true;
          }
        }
        if (changed) {
          await _metaApi.bindAttributes(categoryId, ids);
        }
      }
    }

    return ImportResult(
      success: true,
      houseId: houseId,
      houseName: '',
      itemCount: itemCount,
      spaceCount: 0,
      message: '成功导入 $itemCount 个物品',
    );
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
