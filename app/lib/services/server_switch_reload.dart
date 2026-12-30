import 'dart:async';

import 'package:flutter/foundation.dart';

import '../providers/attribute_provider.dart';
import '../providers/category_provider.dart';
import '../providers/family_ai_provider.dart';
import '../providers/family_barcode_provider.dart';
import '../providers/house_provider.dart';
import '../providers/inventory_provider.dart';
import '../providers/item_provider.dart';
import '../providers/loan_provider.dart';
import '../providers/notification_provider.dart';
import '../providers/space_provider.dart';
import '../providers/tag_provider.dart';

/// v1.15.0 A3（G12）：切换服务器档案后的整组重载。
///
/// 旧服务器的家庭/空间/物品/借出/盘点缓存先清零，再按新服务器的当前家庭
/// 重新拉取；由 `ServerSettingsProvider.switchTo` 末尾显式 await。
/// 重载失败不回滚切档本身——凭证已换成新服务器，界面停在空态好过留在旧服务器。
Future<void> reloadAllAfterServerSwitch({
  required HouseProvider house,
  required SpaceProvider space,
  required ItemProvider item,
  required AttributeProvider attribute,
  required CategoryProvider category,
  required TagProvider tag,
  required NotificationProvider notification,
  required FamilyAiProvider familyAi,
  required FamilyBarcodeProvider familyBarcode,
  required LoanProvider loan,
  required InventoryProvider inventory,
}) async {
  // 1) 清旧服务器缓存（家庭/空间/物品/借出/盘点）
  house.resetForServerSwitch();
  space.resetForServerSwitch();
  item.resetForServerSwitch();
  loan.resetForServerSwitch();
  inventory.resetForServerSwitch();
  await familyAi.load(null);
  await familyBarcode.load(null);
  // 2) 按新服务器重拉家庭
  try {
    await house.init().timeout(const Duration(seconds: 15));
  } catch (e) {
    debugPrint('切换服务器后重载家庭失败: $e');
  }
  final current = house.currentHouse;
  if (current == null) return;
  // 3) 新家庭的从属数据
  await Future.wait([
    attribute.loadAttributes().timeout(const Duration(seconds: 15)),
    space.loadSpaces(current.id).timeout(const Duration(seconds: 15)),
    item.loadItems(current.id).timeout(const Duration(seconds: 15)),
    category.loadCategories().timeout(const Duration(seconds: 15)),
    tag.loadTags().timeout(const Duration(seconds: 15)),
    notification.loadNotifications().timeout(const Duration(seconds: 15)),
    familyAi.load(current.id).timeout(const Duration(seconds: 15)),
    familyBarcode.load(current.id).timeout(const Duration(seconds: 15)),
  ]);
  unawaited(loan.loadForHouse(current.id).catchError((e) {
    debugPrint('切换服务器后重载借出失败: $e');
  }));
  unawaited(inventory.loadForHouse(current.id).catchError((e) {
    debugPrint('切换服务器后重载盘点失败: $e');
  }));
}
