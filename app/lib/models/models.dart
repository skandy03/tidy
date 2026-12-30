// 纯 Dart 数据模型（替代原 Drift 生成数据类）。
// 字段名保持与原 Drift 生成类一致（camelCase），UI 层无需改动。
// fromJson 做服务端 snake_case -> camelCase 映射；toJson 输出服务端 snake_case。
// 图片字段：JSON 的 image_file 映射到 imagePath（值为服务端文件名，如 "uuid.jpg"）。
//
// 时间口径：v1.10.0 起服务端时间点输出 ISO8601 UTC Z、日历日期输出 YYYY-MM-DD。
// v1.11.0 新增的盘点/借出模型一律走 [parseServerTime] / [parseServerDate]
// （不重复 v1.8.4 的 UTC+8 老坑），CAS 链路的 `_parseDate` 保持不变。

import 'dart:convert';

import '../utils/server_time.dart';

DateTime _parseDate(dynamic v) {
  if (v == null) return DateTime.now();
  if (v is DateTime) return v;
  return DateTime.parse(v.toString());
}

DateTime? _parseDateOrNull(dynamic v) {
  if (v == null) return null;
  if (v is DateTime) return v;
  return DateTime.tryParse(v.toString());
}

String _parseString(dynamic v, [String fallback = '']) =>
    v == null ? fallback : v.toString();

String? _parseStringOrNull(dynamic v) => v?.toString();

int _parseInt(dynamic v, [int fallback = 0]) =>
    v == null ? fallback : (v is num ? v.toInt() : int.tryParse(v.toString()) ?? fallback);

int? _parseIntOrNull(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toInt();
  return int.tryParse(v.toString());
}

double? _parseDoubleOrNull(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString());
}

bool _parseBool(dynamic v, [bool fallback = false]) {
  if (v == null) return fallback;
  if (v is bool) return v;
  if (v is num) return v != 0;
  final s = v.toString().toLowerCase();
  if (s == 'true' || s == '1') return true;
  if (s == 'false' || s == '0') return false;
  return fallback;
}

String? _dateToJson(DateTime? v) => v?.toIso8601String();

class House {
  final String id;
  final String name;
  final bool isDefault;
  final DateTime createdAt;
  final DateTime updatedAt;
  // v6 家庭共享：我的角色 / 成员数 / 成员首字头像（服务端 HouseOut 下发）
  final String? myRole;
  final int memberCount;
  final List<String> memberAvatars;
  // v7 服务端头像：与 memberAvatars 同序的 avatar_file（空串=回退首字母）
  final List<String> memberAvatarFiles;

  const House({
    required this.id,
    required this.name,
    required this.isDefault,
    required this.createdAt,
    required this.updatedAt,
    this.myRole,
    this.memberCount = 0,
    this.memberAvatars = const [],
    this.memberAvatarFiles = const [],
  });

  factory House.fromJson(Map<String, dynamic> json) => House(
        id: _parseString(json['id']),
        name: _parseString(json['name']),
        isDefault: _parseBool(json['is_default']),
        createdAt: _parseDate(json['created_at']),
        updatedAt: _parseDate(json['updated_at']),
        myRole: _parseStringOrNull(json['my_role']),
        memberCount: (json['member_count'] as num?)?.toInt() ?? 0,
        memberAvatars: (json['member_avatars'] as List?)
                ?.map((e) => e.toString())
                .toList() ??
            const [],
        memberAvatarFiles: (json['member_avatar_files'] as List?)
                ?.map((e) => e.toString())
                .toList() ??
            const [],
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'is_default': isDefault,
        'created_at': _dateToJson(createdAt),
        'updated_at': _dateToJson(updatedAt),
        'my_role': myRole,
        'member_count': memberCount,
        'member_avatars': memberAvatars,
        'member_avatar_files': memberAvatarFiles,
      };

  House copyWith({
    String? id,
    String? name,
    bool? isDefault,
    DateTime? createdAt,
    DateTime? updatedAt,
    String? myRole,
    int? memberCount,
    List<String>? memberAvatars,
    List<String>? memberAvatarFiles,
  }) =>
      House(
        id: id ?? this.id,
        name: name ?? this.name,
        isDefault: isDefault ?? this.isDefault,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        myRole: myRole ?? this.myRole,
        memberCount: memberCount ?? this.memberCount,
        memberAvatars: memberAvatars ?? this.memberAvatars,
        memberAvatarFiles: memberAvatarFiles ?? this.memberAvatarFiles,
      );

  /// 角色中文显示
  String get roleLabel {
    switch (myRole) {
      case 'owner':
        return '屋主';
      case 'editor':
        return '成员';
      case 'viewer':
        return '查看';
      default:
        return '';
    }
  }

  /// 是否可以写（editor / owner）
  bool get canEdit => myRole == 'owner' || myRole == 'editor';

  /// 是否屋主
  bool get isOwner => myRole == 'owner';
}

class Space {
  final String id;
  final String houseId;
  final String name;
  final String? icon;
  final String? imagePath;
  final String? parentId;
  final String type;
  final String? position;
  final String? defaultCategoryId;
  final String? shortCode; // v5 扫码短码（服务端 bind-code 管理，客户端只读）
  final bool isBox; // v1.12.0 D：搬家箱标记
  final String? boxNo; // v1.12.0 D：搬家箱号 BX-XXXX（独立命名空间，可空）
  final DateTime createdAt;
  final DateTime updatedAt;

  const Space({
    required this.id,
    required this.houseId,
    required this.name,
    this.icon,
    this.imagePath,
    this.parentId,
    required this.type,
    this.position,
    this.defaultCategoryId,
    this.shortCode,
    this.isBox = false,
    this.boxNo,
    required this.createdAt,
    required this.updatedAt,
  });

  factory Space.fromJson(Map<String, dynamic> json) => Space(
        id: _parseString(json['id']),
        houseId: _parseString(json['house_id']),
        name: _parseString(json['name']),
        icon: _parseStringOrNull(json['icon']),
        imagePath: _parseStringOrNull(json['image_file']),
        parentId: _parseStringOrNull(json['parent_id']),
        type: _parseString(json['type']),
        position: _parseStringOrNull(json['position']),
        defaultCategoryId: _parseStringOrNull(json['default_category_id']),
        shortCode: _parseStringOrNull(json['short_code']),
        isBox: json['is_box'] == true,
        boxNo: _parseStringOrNull(json['box_no']),
        createdAt: _parseDate(json['created_at']),
        updatedAt: _parseDate(json['updated_at']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'house_id': houseId,
        'name': name,
        'icon': icon,
        'image_file': imagePath,
        'parent_id': parentId,
        'type': type,
        'position': position,
        'default_category_id': defaultCategoryId,
        'short_code': shortCode,
        'is_box': isBox,
        'box_no': boxNo,
        'created_at': _dateToJson(createdAt),
        'updated_at': _dateToJson(updatedAt),
      };

  Space copyWith({
    String? id,
    String? houseId,
    String? name,
    String? icon,
    String? imagePath,
    String? parentId,
    String? type,
    String? position,
    String? defaultCategoryId,
    String? shortCode,
    bool? isBox,
    String? boxNo,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) =>
      Space(
        id: id ?? this.id,
        houseId: houseId ?? this.houseId,
        name: name ?? this.name,
        icon: icon ?? this.icon,
        imagePath: imagePath ?? this.imagePath,
        parentId: parentId ?? this.parentId,
        type: type ?? this.type,
        position: position ?? this.position,
        defaultCategoryId: defaultCategoryId ?? this.defaultCategoryId,
        shortCode: shortCode ?? this.shortCode,
        isBox: isBox ?? this.isBox,
        boxNo: boxNo ?? this.boxNo,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );
}

class Item {
  final String id;
  final String houseId;
  final String spaceId;
  // v3 回收站原位置记忆（服务端管理，客户端只读）
  final String? originalSpaceId;
  final String? originalHouseId;
  final String name;
  final int quantity;
  final String unit;
  final double? price;
  final DateTime? productionDate;
  final int? shelfLife;
  final DateTime? expireDate;
  final String? category;
  final String? categoryId;
  final String? subcategoryId;
  final String? tags;
  final String? imagePath;
  final String? note;
  final String? customAttributes;
  final String? barcode;
  final String? brand;
  final String? color;
  final int? minStock;
  final String? storageMethod;
  final DateTime? openedDate;
  final DateTime? purchaseDate;
  final int? warrantyMonths;
  // v1.11.0：计数方式——qty（数量）/ serial（逐件）；默认 qty，老数据回填 qty。
  final String trackingMode;
  final String? shortCode; // v5 扫码短码（服务端 bind-code 管理，客户端只读）
  final String creatorId;
  final String modifierId;
  final DateTime createdAt;
  final DateTime updatedAt;

  const Item({
    required this.id,
    required this.houseId,
    required this.spaceId,
    this.originalSpaceId,
    this.originalHouseId,
    required this.name,
    required this.quantity,
    required this.unit,
    this.price,
    this.productionDate,
    this.shelfLife,
    this.expireDate,
    this.category,
    this.categoryId,
    this.subcategoryId,
    this.tags,
    this.imagePath,
    this.note,
    this.customAttributes,
    this.barcode,
    this.brand,
    this.color,
    this.minStock,
    this.storageMethod,
    this.openedDate,
    this.purchaseDate,
    this.warrantyMonths,
    this.trackingMode = 'qty',
    this.shortCode,
    required this.creatorId,
    required this.modifierId,
    required this.createdAt,
    required this.updatedAt,
  });

  factory Item.fromJson(Map<String, dynamic> json) => Item(
        id: _parseString(json['id']),
        houseId: _parseString(json['house_id']),
        spaceId: _parseString(json['space_id']),
        originalSpaceId: _parseStringOrNull(json['original_space_id']),
        originalHouseId: _parseStringOrNull(json['original_house_id']),
        name: _parseString(json['name']),
        quantity: _parseInt(json['quantity'], 1),
        unit: _parseString(json['unit'], '个'),
        price: _parseDoubleOrNull(json['price']),
        productionDate: _parseDateOrNull(json['production_date']),
        shelfLife: _parseIntOrNull(json['shelf_life']),
        expireDate: _parseDateOrNull(json['expire_date']),
        category: _parseStringOrNull(json['category']),
        categoryId: _parseStringOrNull(json['category_id']),
        subcategoryId: _parseStringOrNull(json['subcategory_id']),
        tags: _parseStringOrNull(json['tags']),
        imagePath: _parseStringOrNull(json['image_file']),
        note: _parseStringOrNull(json['note']),
        customAttributes: _parseStringOrNull(json['custom_attributes']),
        barcode: _parseStringOrNull(json['barcode']),
        brand: _parseStringOrNull(json['brand']),
        color: _parseStringOrNull(json['color']),
        minStock: _parseIntOrNull(json['min_stock']),
        storageMethod: _parseStringOrNull(json['storage_method']),
        openedDate: _parseDateOrNull(json['opened_date']),
        purchaseDate: _parseDateOrNull(json['purchase_date']),
        warrantyMonths: _parseIntOrNull(json['warranty_months']),
        trackingMode: _parseString(json['tracking_mode'], 'qty'),
        shortCode: _parseStringOrNull(json['short_code']),
        creatorId: _parseString(json['creator_id']),
        modifierId: _parseString(json['modifier_id']),
        createdAt: _parseDate(json['created_at']),
        updatedAt: _parseDate(json['updated_at']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'house_id': houseId,
        'space_id': spaceId,
        'original_space_id': originalSpaceId,
        'original_house_id': originalHouseId,
        'name': name,
        'quantity': quantity,
        'unit': unit,
        'price': price,
        'production_date': _dateToJson(productionDate),
        'shelf_life': shelfLife,
        'expire_date': _dateToJson(expireDate),
        'category': category,
        'category_id': categoryId,
        'subcategory_id': subcategoryId,
        'tags': tags,
        'image_file': imagePath,
        'note': note,
        'custom_attributes': customAttributes,
        'barcode': barcode,
        'brand': brand,
        'color': color,
        'min_stock': minStock,
        'storage_method': storageMethod,
        'opened_date': _dateToJson(openedDate),
        'purchase_date': _dateToJson(purchaseDate),
        'warranty_months': warrantyMonths,
        'tracking_mode': trackingMode,
        'creator_id': creatorId,
        'modifier_id': modifierId,
        'created_at': _dateToJson(createdAt),
        'updated_at': _dateToJson(updatedAt),
      };

  Item copyWith({
    String? id,
    String? houseId,
    String? spaceId,
    String? originalSpaceId,
    String? originalHouseId,
    String? name,
    int? quantity,
    String? unit,
    double? price,
    DateTime? productionDate,
    int? shelfLife,
    DateTime? expireDate,
    String? category,
    String? categoryId,
    String? subcategoryId,
    String? tags,
    String? imagePath,
    String? note,
    String? customAttributes,
    String? barcode,
    String? brand,
    String? color,
    int? minStock,
    String? storageMethod,
    DateTime? openedDate,
    DateTime? purchaseDate,
    int? warrantyMonths,
    String? trackingMode,
    String? shortCode,
    String? creatorId,
    String? modifierId,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) =>
      Item(
        id: id ?? this.id,
        houseId: houseId ?? this.houseId,
        spaceId: spaceId ?? this.spaceId,
        originalSpaceId: originalSpaceId ?? this.originalSpaceId,
        originalHouseId: originalHouseId ?? this.originalHouseId,
        name: name ?? this.name,
        quantity: quantity ?? this.quantity,
        unit: unit ?? this.unit,
        price: price ?? this.price,
        productionDate: productionDate ?? this.productionDate,
        shelfLife: shelfLife ?? this.shelfLife,
        expireDate: expireDate ?? this.expireDate,
        category: category ?? this.category,
        categoryId: categoryId ?? this.categoryId,
        subcategoryId: subcategoryId ?? this.subcategoryId,
        tags: tags ?? this.tags,
        imagePath: imagePath ?? this.imagePath,
        note: note ?? this.note,
        customAttributes: customAttributes ?? this.customAttributes,
        barcode: barcode ?? this.barcode,
        brand: brand ?? this.brand,
        color: color ?? this.color,
        minStock: minStock ?? this.minStock,
        storageMethod: storageMethod ?? this.storageMethod,
        openedDate: openedDate ?? this.openedDate,
        purchaseDate: purchaseDate ?? this.purchaseDate,
        warrantyMonths: warrantyMonths ?? this.warrantyMonths,
        trackingMode: trackingMode ?? this.trackingMode,
        shortCode: shortCode ?? this.shortCode,
        creatorId: creatorId ?? this.creatorId,
        modifierId: modifierId ?? this.modifierId,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );
}

class Category {
  final String id;
  final String houseId;
  final String name;
  final String? icon;
  final String? description;
  final int sortOrder;
  final DateTime createdAt;

  const Category({
    required this.id,
    required this.houseId,
    required this.name,
    this.icon,
    this.description,
    required this.sortOrder,
    required this.createdAt,
  });

  factory Category.fromJson(Map<String, dynamic> json) => Category(
        id: _parseString(json['id']),
        houseId: _parseString(json['house_id']),
        name: _parseString(json['name']),
        icon: _parseStringOrNull(json['icon']),
        description: _parseStringOrNull(json['description']),
        sortOrder: _parseInt(json['sort_order']),
        createdAt: _parseDate(json['created_at']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'house_id': houseId,
        'name': name,
        'icon': icon,
        'description': description,
        'sort_order': sortOrder,
        'created_at': _dateToJson(createdAt),
      };

  Category copyWith({
    String? id,
    String? houseId,
    String? name,
    String? icon,
    String? description,
    int? sortOrder,
    DateTime? createdAt,
  }) =>
      Category(
        id: id ?? this.id,
        houseId: houseId ?? this.houseId,
        name: name ?? this.name,
        icon: icon ?? this.icon,
        description: description ?? this.description,
        sortOrder: sortOrder ?? this.sortOrder,
        createdAt: createdAt ?? this.createdAt,
      );
}

class Subcategory {
  final String id;
  final String categoryId;
  final String name;
  final int sortOrder;
  final DateTime createdAt;

  const Subcategory({
    required this.id,
    required this.categoryId,
    required this.name,
    required this.sortOrder,
    required this.createdAt,
  });

  factory Subcategory.fromJson(Map<String, dynamic> json) => Subcategory(
        id: _parseString(json['id']),
        categoryId: _parseString(json['category_id']),
        name: _parseString(json['name']),
        sortOrder: _parseInt(json['sort_order']),
        createdAt: _parseDate(json['created_at']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'category_id': categoryId,
        'name': name,
        'sort_order': sortOrder,
        'created_at': _dateToJson(createdAt),
      };

  Subcategory copyWith({
    String? id,
    String? categoryId,
    String? name,
    int? sortOrder,
    DateTime? createdAt,
  }) =>
      Subcategory(
        id: id ?? this.id,
        categoryId: categoryId ?? this.categoryId,
        name: name ?? this.name,
        sortOrder: sortOrder ?? this.sortOrder,
        createdAt: createdAt ?? this.createdAt,
      );
}

class Tag {
  final String id;
  final String houseId;
  final String name;
  final int sortOrder;
  final DateTime createdAt;

  const Tag({
    required this.id,
    required this.houseId,
    required this.name,
    required this.sortOrder,
    required this.createdAt,
  });

  factory Tag.fromJson(Map<String, dynamic> json) => Tag(
        id: _parseString(json['id']),
        houseId: _parseString(json['house_id']),
        name: _parseString(json['name']),
        sortOrder: _parseInt(json['sort_order']),
        createdAt: _parseDate(json['created_at']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'house_id': houseId,
        'name': name,
        'sort_order': sortOrder,
        'created_at': _dateToJson(createdAt),
      };

  Tag copyWith({
    String? id,
    String? houseId,
    String? name,
    int? sortOrder,
    DateTime? createdAt,
  }) =>
      Tag(
        id: id ?? this.id,
        houseId: houseId ?? this.houseId,
        name: name ?? this.name,
        sortOrder: sortOrder ?? this.sortOrder,
        createdAt: createdAt ?? this.createdAt,
      );
}

class Attribute {
  final String id;
  final String houseId;
  final String name;
  final String type;
  final String? hint;
  final String? options;
  final bool required;
  final int sortOrder;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int usedCount;

  const Attribute({
    required this.id,
    required this.houseId,
    required this.name,
    required this.type,
    this.hint,
    this.options,
    required this.required,
    required this.sortOrder,
    required this.createdAt,
    required this.updatedAt,
    this.usedCount = 0,
  });

  factory Attribute.fromJson(Map<String, dynamic> json) => Attribute(
        id: _parseString(json['id']),
        houseId: _parseString(json['house_id']),
        name: _parseString(json['name']),
        type: _parseString(json['type']),
        hint: _parseStringOrNull(json['hint']),
        options: _parseStringOrNull(json['options']),
        required: _parseBool(json['required']),
        sortOrder: _parseInt(json['sort_order']),
        createdAt: _parseDate(json['created_at']),
        updatedAt: _parseDate(json['updated_at']),
        usedCount: _parseInt(json['used_count']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'house_id': houseId,
        'name': name,
        'type': type,
        'hint': hint,
        'options': options,
        'required': required,
        'sort_order': sortOrder,
        'created_at': _dateToJson(createdAt),
        'updated_at': _dateToJson(updatedAt),
        'used_count': usedCount,
      };

  Attribute copyWith({
    String? id,
    String? houseId,
    String? name,
    String? type,
    String? hint,
    String? options,
    bool? required,
    int? sortOrder,
    DateTime? createdAt,
    DateTime? updatedAt,
    int? usedCount,
  }) =>
      Attribute(
        id: id ?? this.id,
        houseId: houseId ?? this.houseId,
        name: name ?? this.name,
        type: type ?? this.type,
        hint: hint ?? this.hint,
        options: options ?? this.options,
        required: required ?? this.required,
        sortOrder: sortOrder ?? this.sortOrder,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        usedCount: usedCount ?? this.usedCount,
      );
}

class CategoryAttribute {
  final String categoryId;
  final String attributeId;
  final int sortOrder;

  const CategoryAttribute({
    required this.categoryId,
    required this.attributeId,
    required this.sortOrder,
  });

  factory CategoryAttribute.fromJson(Map<String, dynamic> json) =>
      CategoryAttribute(
        categoryId: _parseString(json['category_id']),
        attributeId: _parseString(json['attribute_id']),
        sortOrder: _parseInt(json['sort_order']),
      );

  Map<String, dynamic> toJson() => {
        'category_id': categoryId,
        'attribute_id': attributeId,
        'sort_order': sortOrder,
      };

  CategoryAttribute copyWith({
    String? categoryId,
    String? attributeId,
    int? sortOrder,
  }) =>
      CategoryAttribute(
        categoryId: categoryId ?? this.categoryId,
        attributeId: attributeId ?? this.attributeId,
        sortOrder: sortOrder ?? this.sortOrder,
      );
}

class ItemAttribute {
  final String itemId;
  final String attributeId;
  final String? value;

  const ItemAttribute({
    required this.itemId,
    required this.attributeId,
    this.value,
  });

  factory ItemAttribute.fromJson(Map<String, dynamic> json) => ItemAttribute(
        itemId: _parseString(json['item_id']),
        attributeId: _parseString(json['attribute_id']),
        value: _parseStringOrNull(json['value']),
      );

  Map<String, dynamic> toJson() => {
        'item_id': itemId,
        'attribute_id': attributeId,
        'value': value,
      };

  ItemAttribute copyWith({
    String? itemId,
    String? attributeId,
    String? value,
  }) =>
      ItemAttribute(
        itemId: itemId ?? this.itemId,
        attributeId: attributeId ?? this.attributeId,
        value: value ?? this.value,
      );
}

class AiProvider {
  final String id;
  final String name;
  final String apiBaseUrl;
  final String apiPath;
  final String apiKey;
  final String builtInApiKey;
  final String customHeaders;
  final bool isBuiltIn;
  final bool isEnabled;
  final String? rateLimit;
  final String? registerUrl;
  final String? freeQuota;
  final int sortOrder;
  final DateTime createdAt;
  final DateTime updatedAt;

  const AiProvider({
    required this.id,
    required this.name,
    required this.apiBaseUrl,
    required this.apiPath,
    required this.apiKey,
    required this.builtInApiKey,
    required this.customHeaders,
    required this.isBuiltIn,
    required this.isEnabled,
    this.rateLimit,
    this.registerUrl,
    this.freeQuota,
    required this.sortOrder,
    required this.createdAt,
    required this.updatedAt,
  });

  factory AiProvider.fromJson(Map<String, dynamic> json) => AiProvider(
        id: _parseString(json['id']),
        name: _parseString(json['name']),
        apiBaseUrl: _parseString(json['api_base_url']),
        apiPath: _parseString(json['api_path'], '/chat/completions'),
        apiKey: _parseString(json['api_key']),
        builtInApiKey: _parseString(json['built_in_api_key']),
        customHeaders: _parseString(json['custom_headers'], '{}'),
        isBuiltIn: _parseBool(json['is_built_in']),
        isEnabled: _parseBool(json['is_enabled'], true),
        rateLimit: _parseStringOrNull(json['rate_limit']),
        registerUrl: _parseStringOrNull(json['register_url']),
        freeQuota: _parseStringOrNull(json['free_quota']),
        sortOrder: _parseInt(json['sort_order']),
        createdAt: _parseDate(json['created_at']),
        updatedAt: _parseDate(json['updated_at']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'api_base_url': apiBaseUrl,
        'api_path': apiPath,
        'api_key': apiKey,
        'built_in_api_key': builtInApiKey,
        'custom_headers': customHeaders,
        'is_built_in': isBuiltIn,
        'is_enabled': isEnabled,
        'rate_limit': rateLimit,
        'register_url': registerUrl,
        'free_quota': freeQuota,
        'sort_order': sortOrder,
        'created_at': _dateToJson(createdAt),
        'updated_at': _dateToJson(updatedAt),
      };

  AiProvider copyWith({
    String? id,
    String? name,
    String? apiBaseUrl,
    String? apiPath,
    String? apiKey,
    String? builtInApiKey,
    String? customHeaders,
    bool? isBuiltIn,
    bool? isEnabled,
    String? rateLimit,
    String? registerUrl,
    String? freeQuota,
    int? sortOrder,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) =>
      AiProvider(
        id: id ?? this.id,
        name: name ?? this.name,
        apiBaseUrl: apiBaseUrl ?? this.apiBaseUrl,
        apiPath: apiPath ?? this.apiPath,
        apiKey: apiKey ?? this.apiKey,
        builtInApiKey: builtInApiKey ?? this.builtInApiKey,
        customHeaders: customHeaders ?? this.customHeaders,
        isBuiltIn: isBuiltIn ?? this.isBuiltIn,
        isEnabled: isEnabled ?? this.isEnabled,
        rateLimit: rateLimit ?? this.rateLimit,
        registerUrl: registerUrl ?? this.registerUrl,
        freeQuota: freeQuota ?? this.freeQuota,
        sortOrder: sortOrder ?? this.sortOrder,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );
}

class AiModel {
  final String id;
  final String providerId;
  final String modelId;
  final String name;
  final String type;
  final bool isBuiltIn;
  final bool isEnabled;
  final int sortOrder;
  final DateTime createdAt;
  final DateTime updatedAt;

  const AiModel({
    required this.id,
    required this.providerId,
    required this.modelId,
    required this.name,
    required this.type,
    required this.isBuiltIn,
    required this.isEnabled,
    required this.sortOrder,
    required this.createdAt,
    required this.updatedAt,
  });

  factory AiModel.fromJson(Map<String, dynamic> json) => AiModel(
        id: _parseString(json['id']),
        providerId: _parseString(json['provider_id']),
        modelId: _parseString(json['model_id']),
        name: _parseString(json['name']),
        type: _parseString(json['type'], 'chat'),
        isBuiltIn: _parseBool(json['is_built_in']),
        isEnabled: _parseBool(json['is_enabled'], true),
        sortOrder: _parseInt(json['sort_order']),
        createdAt: _parseDate(json['created_at']),
        updatedAt: _parseDate(json['updated_at']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'provider_id': providerId,
        'model_id': modelId,
        'name': name,
        'type': type,
        'is_built_in': isBuiltIn,
        'is_enabled': isEnabled,
        'sort_order': sortOrder,
        'created_at': _dateToJson(createdAt),
        'updated_at': _dateToJson(updatedAt),
      };

  AiModel copyWith({
    String? id,
    String? providerId,
    String? modelId,
    String? name,
    String? type,
    bool? isBuiltIn,
    bool? isEnabled,
    int? sortOrder,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) =>
      AiModel(
        id: id ?? this.id,
        providerId: providerId ?? this.providerId,
        modelId: modelId ?? this.modelId,
        name: name ?? this.name,
        type: type ?? this.type,
        isBuiltIn: isBuiltIn ?? this.isBuiltIn,
        isEnabled: isEnabled ?? this.isEnabled,
        sortOrder: sortOrder ?? this.sortOrder,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );
}

class AppNotification {
  final String id;
  final String title;
  final String body;
  final String type;
  final String? itemId;
  final bool isRead;
  final DateTime createdAt;

  const AppNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.type,
    this.itemId,
    required this.isRead,
    required this.createdAt,
  });

  factory AppNotification.fromJson(Map<String, dynamic> json) =>
      AppNotification(
        id: _parseString(json['id']),
        title: _parseString(json['title']),
        body: _parseString(json['body']),
        type: _parseString(json['type'], 'expire'),
        itemId: _parseStringOrNull(json['item_id']),
        isRead: _parseBool(json['is_read']),
        createdAt: _parseDate(json['created_at']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'body': body,
        'type': type,
        'item_id': itemId,
        'is_read': isRead,
        'created_at': _dateToJson(createdAt),
      };

  AppNotification copyWith({
    String? id,
    String? title,
    String? body,
    String? type,
    String? itemId,
    bool? isRead,
    DateTime? createdAt,
  }) =>
      AppNotification(
        id: id ?? this.id,
        title: title ?? this.title,
        body: body ?? this.body,
        type: type ?? this.type,
        itemId: itemId ?? this.itemId,
        isRead: isRead ?? this.isRead,
        createdAt: createdAt ?? this.createdAt,
      );
}

/// 数量变更流水（服务端 quantity_logs，只追加）。
class QuantityLog {
  final String id;
  final String itemId;
  final int delta;
  final int before;
  final int after;
  final String source;
  final DateTime createdAt;

  const QuantityLog({
    required this.id,
    required this.itemId,
    required this.delta,
    required this.before,
    required this.after,
    required this.source,
    required this.createdAt,
  });

  factory QuantityLog.fromJson(Map<String, dynamic> json) => QuantityLog(
        id: _parseString(json['id']),
        itemId: _parseString(json['item_id']),
        delta: _parseIntOrNull(json['delta']) ?? 0,
        before: _parseIntOrNull(json['before']) ?? 0,
        after: _parseIntOrNull(json['after']) ?? 0,
        source: _parseString(json['source'], 'manual'),
        createdAt: _parseDate(json['created_at']),
      );
}

/// v1.9.4 I10：一条已保存的服务器连接档案（内网 / 公网等多地址）。
/// 地址与登录凭证（token/username）绑定存储——不同服务器账号体系独立，
/// 切换时必须整套换，否则会拿 A 的 token 请求 B 导致 401 反复掉登录。
class ServerProfile {
  final String label;
  final String url;
  final String username;
  final String token;
  final DateTime lastUsed;

  const ServerProfile({
    required this.label,
    required this.url,
    required this.username,
    required this.token,
    required this.lastUsed,
  });

  /// 地址 + 账号规范化比较键：去首尾空格、去尾部斜杠（与 ApiClient._normalize 对齐）。
  /// v1.13.11 第 10 项（F7）：带上账号——同服务器双账号各自一条档案，
  /// 不再以地址为唯一键互相覆盖；未登录的占位档案（无账号）退化为仅地址键。
  String get key {
    var u = url.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    final base = u.toLowerCase();
    final acct = username.trim().toLowerCase();
    return acct.isEmpty ? base : '$base|$acct';
  }

  ServerProfile copyWith({
    String? label,
    String? url,
    String? username,
    String? token,
    DateTime? lastUsed,
  }) =>
      ServerProfile(
        label: label ?? this.label,
        url: url ?? this.url,
        username: username ?? this.username,
        token: token ?? this.token,
        lastUsed: lastUsed ?? this.lastUsed,
      );

  Map<String, dynamic> toJson() => {
        'label': label,
        'url': url,
        'username': username,
        'token': token,
        'last_used': lastUsed.toIso8601String(),
      };

  factory ServerProfile.fromJson(Map<String, dynamic> json) => ServerProfile(
        label: (json['label'] ?? '').toString(),
        url: (json['url'] ?? '').toString(),
        username: (json['username'] ?? '').toString(),
        token: (json['token'] ?? '').toString(),
        lastUsed: DateTime.tryParse((json['last_used'] ?? '').toString()) ??
            DateTime.fromMillisecondsSinceEpoch(0),
      );
}

/// 解析服务端「JSON 数组字符串」为 id 列表（如 inventory_assignments.expected_item_ids）。
/// 兼容已是 List 的输入；解析失败/为空返回空列表。
List<String> _parseIdList(dynamic v) {
  if (v == null) return const [];
  if (v is List) return v.map((e) => e.toString()).toList();
  if (v is String) {
    final t = v.trim();
    if (t.isEmpty) return const [];
    try {
      final d = jsonDecode(t);
      if (d is List) return d.map((e) => e.toString()).toList();
    } catch (_) {
      return const [];
    }
  }
  return const [];
}

/// v1.11.0 S2：轻盘点任务（服务端 inventory_sessions）。
/// 一个 session = 一次对一个空间的清点（v7 C2，sessions 带 space_id）。
class InventorySession {
  final String id;
  final String houseId;
  final String spaceId;
  final String title;
  final String status; // active / closed
  final DateTime? dueDate; // 日历日期 YYYY-MM-DD（不做时区换算）
  final String createdBy;
  final DateTime createdAt;
  final String? closedBy;
  final DateTime? closedAt;
  final String? note;
  // 列表端点内嵌的进度汇总（单个任务端点不返回，故为可空）
  final int? progressTotal;
  final int? progressFound;
  final int? progressMissing;
  final int? progressSkipped;
  final int? progressDone;
  final int? progressAssignees;

  const InventorySession({
    required this.id,
    required this.houseId,
    required this.spaceId,
    required this.title,
    required this.status,
    this.dueDate,
    required this.createdBy,
    required this.createdAt,
    this.closedBy,
    this.closedAt,
    this.note,
    this.progressTotal,
    this.progressFound,
    this.progressMissing,
    this.progressSkipped,
    this.progressDone,
    this.progressAssignees,
  });

  bool get isActive => status == 'active';
  bool get isClosed => status == 'closed';

  factory InventorySession.fromJson(Map<String, dynamic> json) {
    final p = json['progress'];
    final pm = p is Map ? p : null;
    return InventorySession(
      id: _parseString(json['id']),
      houseId: _parseString(json['house_id']),
      spaceId: _parseString(json['space_id']),
      title: _parseString(json['title']),
      status: _parseString(json['status'], 'active'),
      dueDate: parseServerDate(json['due_date']?.toString()),
      createdBy: _parseString(json['created_by']),
      createdAt: parseServerTime(json['created_at']?.toString()) ??
          DateTime.fromMillisecondsSinceEpoch(0),
      closedBy: _parseStringOrNull(json['closed_by']),
      closedAt: parseServerTime(json['closed_at']?.toString()),
      note: _parseStringOrNull(json['note']),
      progressTotal: pm == null ? null : _parseIntOrNull(pm['total']),
      progressFound: pm == null ? null : _parseIntOrNull(pm['found']),
      progressMissing: pm == null ? null : _parseIntOrNull(pm['missing']),
      progressSkipped: pm == null ? null : _parseIntOrNull(pm['skipped']),
      progressDone: pm == null ? null : _parseIntOrNull(pm['done']),
      progressAssignees: pm == null ? null : _parseIntOrNull(pm['assignees']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'house_id': houseId,
        'space_id': spaceId,
        'title': title,
        'status': status,
        'due_date': dueDate == null
            ? null
            : '${dueDate!.year.toString().padLeft(4, '0')}-'
                '${dueDate!.month.toString().padLeft(2, '0')}-'
                '${dueDate!.day.toString().padLeft(2, '0')}',
        'created_by': createdBy,
        'created_at': createdAt.toIso8601String(),
        'closed_by': closedBy,
        'closed_at': closedAt?.toIso8601String(),
        'note': note,
      };
}

/// v1.11.0 S2：盘点分派（服务端 inventory_assignments）。
/// expectedItemIds 为创建时冻结的快照（v7 快照机制），客户端只读。
class InventoryAssignment {
  final String id;
  final String sessionId;
  final String houseId;
  final String assigneeUserId;
  final String spaceId;
  final List<String> expectedItemIds; // 快照（JSON 数组字符串 → List）
  final int totalCount;
  final int foundCount;
  final int missingCount;
  final int skippedCount;
  final String status; // pending / in_progress / done
  final DateTime? startedAt;
  final DateTime? completedAt;

  const InventoryAssignment({
    required this.id,
    required this.sessionId,
    required this.houseId,
    required this.assigneeUserId,
    required this.spaceId,
    required this.expectedItemIds,
    required this.totalCount,
    required this.foundCount,
    required this.missingCount,
    required this.skippedCount,
    required this.status,
    this.startedAt,
    this.completedAt,
  });

  bool get isDone => status == 'done';

  factory InventoryAssignment.fromJson(Map<String, dynamic> json) =>
      InventoryAssignment(
        id: _parseString(json['id']),
        sessionId: _parseString(json['session_id']),
        houseId: _parseString(json['house_id']),
        assigneeUserId: _parseString(json['assignee_user_id']),
        spaceId: _parseString(json['space_id']),
        expectedItemIds: _parseIdList(json['expected_item_ids']),
        totalCount: _parseIntOrNull(json['total_count']) ?? 0,
        foundCount: _parseIntOrNull(json['found_count']) ?? 0,
        missingCount: _parseIntOrNull(json['missing_count']) ?? 0,
        skippedCount: _parseIntOrNull(json['skipped_count']) ?? 0,
        status: _parseString(json['status'], 'pending'),
        startedAt: parseServerTime(json['started_at']?.toString()),
        completedAt: parseServerTime(json['completed_at']?.toString()),
      );
}

/// v1.11.0 S2：盘点勾选结果（服务端 inventory_checks，按 (assignment_id,item_id) 唯一）。
class InventoryCheck {
  final String id;
  final String assignmentId;
  final String sessionId;
  final String itemId;
  final String result; // present / missing / skipped
  final String checkedBy;
  final DateTime checkedAt;
  final String? note;

  const InventoryCheck({
    required this.id,
    required this.assignmentId,
    required this.sessionId,
    required this.itemId,
    required this.result,
    required this.checkedBy,
    required this.checkedAt,
    this.note,
  });

  factory InventoryCheck.fromJson(Map<String, dynamic> json) => InventoryCheck(
        id: _parseString(json['id']),
        assignmentId: _parseString(json['assignment_id']),
        sessionId: _parseString(json['session_id']),
        itemId: _parseString(json['item_id']),
        result: _parseString(json['result'], 'present'),
        checkedBy: _parseString(json['checked_by']),
        checkedAt: parseServerTime(json['checked_at']?.toString()) ??
            DateTime.fromMillisecondsSinceEpoch(0),
        note: _parseStringOrNull(json['note']),
      );
}

/// v1.11.0 S2：借出主单（服务端 item_loans）。
class ItemLoan {
  final String id;
  final String houseId;
  final String itemId;
  final String? itemName; // 服务端 join 填充
  final String? borrowerUserId; // 家庭成员；外部借用人无账号为 null
  final String borrowerNameSnapshot;
  final int quantity;
  final int returnedQuantity;
  final DateTime loanedAt;
  final DateTime? dueDate; // 日历日期 YYYY-MM-DD
  final DateTime? returnedAt;
  final String loanedBy;
  final String status; // active / returned / cancelled
  final String? note;

  const ItemLoan({
    required this.id,
    required this.houseId,
    required this.itemId,
    this.itemName,
    this.borrowerUserId,
    required this.borrowerNameSnapshot,
    required this.quantity,
    required this.returnedQuantity,
    required this.loanedAt,
    this.dueDate,
    this.returnedAt,
    required this.loanedBy,
    required this.status,
    this.note,
  });

  int get remaining => quantity - returnedQuantity;
  bool get isActive => status == 'active';
  bool get isReturned => status == 'returned';
  bool get isCancelled => status == 'cancelled';

  factory ItemLoan.fromJson(Map<String, dynamic> json) => ItemLoan(
        id: _parseString(json['id']),
        houseId: _parseString(json['house_id']),
        itemId: _parseString(json['item_id']),
        itemName: _parseStringOrNull(json['item_name']),
        borrowerUserId: _parseStringOrNull(json['borrower_user_id']),
        borrowerNameSnapshot: _parseString(json['borrower_name_snapshot']),
        quantity: _parseIntOrNull(json['quantity']) ?? 1,
        returnedQuantity: _parseIntOrNull(json['returned_quantity']) ?? 0,
        loanedAt: parseServerTime(json['loaned_at']?.toString()) ??
            DateTime.fromMillisecondsSinceEpoch(0),
        dueDate: parseServerDate(json['due_date']?.toString()),
        returnedAt: parseServerTime(json['returned_at']?.toString()),
        loanedBy: _parseString(json['loaned_by']),
        status: _parseString(json['status'], 'active'),
        note: _parseStringOrNull(json['note']),
      );
}

/// v1.11.0 S2：借出逐行（服务端 loan_lines，最小归还单位）。
class LoanLine {
  final String id;
  final String loanId;
  final String itemId;
  final int quantity;
  final int returnedQuantity;
  final String status; // active / returned / damaged / lost
  final DateTime? returnedAt;
  final String? returnedBy;
  final String? note;

  const LoanLine({
    required this.id,
    required this.loanId,
    required this.itemId,
    required this.quantity,
    required this.returnedQuantity,
    required this.status,
    this.returnedAt,
    this.returnedBy,
    this.note,
  });

  int get remaining => quantity - returnedQuantity;
  bool get isActive => status == 'active';

  factory LoanLine.fromJson(Map<String, dynamic> json) => LoanLine(
        id: _parseString(json['id']),
        loanId: _parseString(json['loan_id']),
        itemId: _parseString(json['item_id']),
        quantity: _parseIntOrNull(json['quantity']) ?? 1,
        returnedQuantity: _parseIntOrNull(json['returned_quantity']) ?? 0,
        status: _parseString(json['status'], 'active'),
        returnedAt: parseServerTime(json['returned_at']?.toString()),
        returnedBy: _parseStringOrNull(json['returned_by']),
        note: _parseStringOrNull(json['note']),
      );
}

/// v1.11.0 S2：借出事件流水（服务端 loan_events，只追加审计）。
class LoanEvent {
  final String id;
  final String loanId;
  final String? lineId;
  final String eventType; // loan / return / extend / cancel ...
  final String actorUserId;
  final int quantity;
  final String? note;
  final DateTime createdAt;

  const LoanEvent({
    required this.id,
    required this.loanId,
    this.lineId,
    required this.eventType,
    required this.actorUserId,
    required this.quantity,
    this.note,
    required this.createdAt,
  });

  factory LoanEvent.fromJson(Map<String, dynamic> json) => LoanEvent(
        id: _parseString(json['id']),
        loanId: _parseString(json['loan_id']),
        lineId: _parseStringOrNull(json['line_id']),
        eventType: _parseString(json['event_type'], 'loan'),
        actorUserId: _parseString(json['actor_user_id']),
        quantity: _parseIntOrNull(json['quantity']) ?? 0,
        note: _parseStringOrNull(json['note']),
        createdAt: parseServerTime(json['created_at']?.toString()) ??
            DateTime.fromMillisecondsSinceEpoch(0),
      );
}

// ============ v1.11.0 C2：复合响应建模（diff / 分派详情 / 借出详情） ============

/// 盘点分派详情——快照清单单项（服务端 InventorySnapshotItemOut）。
class InventorySnapshotItem {
  final String itemId;
  final String name;
  final int quantity;
  final String unit;
  final String? result; // present / missing / skipped；未检查 null
  final bool onLoan;
  final String? borrowerName;
  final bool deleted; // 物理删除 → 只可选「跳过」（v7 C7）
  final String? checkedNote;
  final String? checkedByName; // v1.13.13 第 8 项：核验人显示名（未检查为 null）

  const InventorySnapshotItem({
    required this.itemId,
    required this.name,
    required this.quantity,
    required this.unit,
    this.result,
    required this.onLoan,
    this.borrowerName,
    required this.deleted,
    this.checkedNote,
    this.checkedByName,
  });

  bool get isPresent => result == 'present';
  bool get isMissing => result == 'missing';
  bool get isSkipped => result == 'skipped';

  factory InventorySnapshotItem.fromJson(Map<String, dynamic> json) =>
      InventorySnapshotItem(
        itemId: _parseString(json['item_id']),
        name: _parseString(json['name']),
        quantity: _parseIntOrNull(json['quantity']) ?? 0,
        unit: _parseString(json['unit'], ''),
        result: _parseStringOrNull(json['result']),
        onLoan: _parseBool(json['on_loan']),
        borrowerName: _parseStringOrNull(json['borrower_name']),
        deleted: _parseBool(json['deleted']),
        checkedNote: _parseStringOrNull(json['checked_note']),
        checkedByName: _parseStringOrNull(json['checked_by_name']),
      );
}

/// 盘点分派详情（服务端 InventoryAssignmentDetailOut）。
class InventoryAssignmentDetail {
  final InventoryAssignment assignment;
  final List<InventorySnapshotItem> items;

  const InventoryAssignmentDetail({required this.assignment, required this.items});

  factory InventoryAssignmentDetail.fromJson(Map<String, dynamic> json) =>
      InventoryAssignmentDetail(
        assignment: InventoryAssignment.fromJson(
            Map<String, dynamic>.from(json['assignment'] as Map? ?? {})),
        items: (json['items'] as List? ?? [])
            .map((e) => InventorySnapshotItem.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

/// 盘点差异行（服务端 session_diff rows）。
class InventoryDiffRow {
  final String itemId;
  final String name;
  final bool deleted;
  final String? result; // present / missing / skipped；未检查 null
  final bool onLoan;
  final String? borrowerName;
  final String? lastSeenResult; // 上次盘点该件结果
  final DateTime? lastSeenAt; // 上次盘点 closed_at
  final String? checkedByName; // v1.13.13 第 8 项：本次核验人显示名

  const InventoryDiffRow({
    required this.itemId,
    required this.name,
    required this.deleted,
    this.result,
    required this.onLoan,
    this.borrowerName,
    this.lastSeenResult,
    this.lastSeenAt,
    this.checkedByName,
  });

  factory InventoryDiffRow.fromJson(Map<String, dynamic> json) {
    final last = json['last_seen'];
    return InventoryDiffRow(
      itemId: _parseString(json['item_id']),
      name: _parseString(json['name']),
      deleted: _parseBool(json['deleted']),
      result: _parseStringOrNull(json['result']),
      onLoan: _parseBool(json['on_loan']),
      borrowerName: _parseStringOrNull(json['borrower_name']),
      lastSeenResult: (last is Map) ? _parseStringOrNull(last['result']) : null,
      lastSeenAt: (last is Map)
          ? parseServerTime(last['closed_at']?.toString())
          : null,
      checkedByName: _parseStringOrNull(json['checked_by_name']),
    );
  }
}

/// 盘点差异报告（服务端 InventorySessionDiffOut）。
class InventorySessionDiff {
  final InventorySession session;
  final bool firstInventory;
  final String? previousSessionTitle;
  final DateTime? previousClosedAt;
  final List<InventoryDiffRow> rows;
  final int total;
  final int found;
  final int missing;
  final int skipped;

  const InventorySessionDiff({
    required this.session,
    required this.firstInventory,
    this.previousSessionTitle,
    this.previousClosedAt,
    required this.rows,
    required this.total,
    required this.found,
    required this.missing,
    required this.skipped,
  });

  factory InventorySessionDiff.fromJson(Map<String, dynamic> json) {
    final prev = json['previous_session'];
    final summary = json['summary'] as Map? ?? {};
    return InventorySessionDiff(
      session: InventorySession.fromJson(
          Map<String, dynamic>.from(json['session'] as Map? ?? {})),
      firstInventory: _parseBool(json['first_inventory']),
      previousSessionTitle:
          (prev is Map) ? _parseStringOrNull(prev['title']) : null,
      previousClosedAt: (prev is Map)
          ? parseServerTime(prev['closed_at']?.toString())
          : null,
      rows: (json['rows'] as List? ?? [])
          .map((e) => InventoryDiffRow.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      total: _parseIntOrNull(summary['total']) ?? 0,
      found: _parseIntOrNull(summary['found']) ?? 0,
      missing: _parseIntOrNull(summary['missing']) ?? 0,
      skipped: _parseIntOrNull(summary['skipped']) ?? 0,
    );
  }
}

/// 借出详情（服务端 LoanDetailOut）：主单 + 逐行 + 事件流水。
class LoanDetail {
  final ItemLoan loan;
  final List<LoanLine> lines;
  final List<LoanEvent> events;

  const LoanDetail({required this.loan, required this.lines, required this.events});

  factory LoanDetail.fromJson(Map<String, dynamic> json) => LoanDetail(
        loan: ItemLoan.fromJson(
            Map<String, dynamic>.from(json['loan'] as Map? ?? {})),
        lines: (json['lines'] as List? ?? [])
            .map((e) => LoanLine.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        events: (json['events'] as List? ?? [])
            .map((e) => LoanEvent.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

/// v1.12.0 物品文档附件（服务端 DocumentOut）：展示名可自定义，NULL 回落 originalName。
class ItemDocument {
  final String id;
  final String itemId;
  final String originalName;
  final String? displayName;
  final String mime;
  final int size;
  final String uploadedBy;
  final DateTime? createdAt;

  const ItemDocument({
    required this.id,
    required this.itemId,
    required this.originalName,
    this.displayName,
    required this.mime,
    required this.size,
    required this.uploadedBy,
    this.createdAt,
  });

  factory ItemDocument.fromJson(Map<String, dynamic> json) => ItemDocument(
        id: _parseString(json['id']),
        itemId: _parseString(json['item_id']),
        originalName: _parseString(json['original_name'], '未命名'),
        displayName: _parseStringOrNull(json['display_name']),
        mime: _parseString(json['mime'], 'application/octet-stream'),
        size: _parseInt(json['size']),
        uploadedBy: _parseString(json['uploaded_by']),
        createdAt: parseServerTime(_parseStringOrNull(json['created_at'])),
      );

  /// 展示/下载名：自定义名优先，空或 NULL 时回落原始文件名。
  String get shownName =>
      (displayName != null && displayName!.trim().isNotEmpty)
          ? displayName!.trim()
          : originalName;

  /// 人类可读大小（KB/MB，保留 1 位）。
  String get sizeLabel {
    if (size < 1024) return '$size B';
    if (size < 1024 * 1024) return '${(size / 1024).toStringAsFixed(1)} KB';
    return '${(size / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}
