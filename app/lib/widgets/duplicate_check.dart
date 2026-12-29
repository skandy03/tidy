import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../providers/item_provider.dart';
import '../providers/space_provider.dart';
import '../pages/item/item_detail_page.dart';

/// 同空间同名 / 同条码查重（v1.7.7）。
///
/// 三处入口接入：手动表单新建、AI 对话录入、补货页新建。
/// 详情页「复制/拆分」不接（故意造重复是合法语义）。
/// 纯本地比对 ItemProvider.allItems，不发额外请求。

enum DuplicateDecision {
  /// 无命中或用户点了「仍要添加」——继续保存。
  proceed,

  /// 用户点了「查看已有」——已跳转详情页，调用方应中断本次保存。
  viewExisting,

  /// v1.13.15 M9：点遮罩 / 系统返回 / Esc —— 用户取消，调用方必须中断保存。
  cancel,
}

/// 在 [allItems] 里找冲突物品：
/// - 同 [spaceId] 且名称 trim 后精确相等；
/// - 或 [barcode] 非空且与已有物品条码相等（跨空间也算，口径更强）。
/// [excludeItemId] 用于补货页排除源物品本身（沿用原名补货不该弹窗）。
List<Item> findDuplicateItems({
  required List<Item> allItems,
  required String spaceId,
  required String name,
  String? barcode,
  String? excludeItemId,
}) {
  final n = name.trim();
  if (n.isEmpty) return const [];
  final bc = barcode?.trim();
  final hits = <Item>[];
  for (final it in allItems) {
    if (excludeItemId != null && it.id == excludeItemId) continue;
    if (it.spaceId == spaceId && it.name.trim() == n) {
      hits.add(it);
      continue;
    }
    if (bc != null && bc.isNotEmpty && (it.barcode?.trim() ?? '') == bc) {
      hits.add(it);
    }
  }
  return hits;
}

String _describeItem(Item it) {
  final price = it.price != null ? '，¥${it.price}' : '';
  return '「${it.name}」（×${it.quantity}${it.unit}$price）';
}

/// 保存前查重守卫。返回 [DuplicateDecision.proceed] 时调用方照常保存；
/// 返回 [DuplicateDecision.viewExisting] 时已跳转到已有物品详情，调用方中断保存；
/// 返回 [DuplicateDecision.cancel]（点遮罩/系统返回）时调用方同样中断保存。
Future<DuplicateDecision> guardDuplicateAdd(
  BuildContext context, {
  required String houseId,
  required String spaceId,
  required String name,
  String? barcode,
  String? excludeItemId,
}) async {
  final allItems = context.read<ItemProvider>().allItems;
  final hits = findDuplicateItems(
    allItems: allItems,
    spaceId: spaceId,
    name: name,
    barcode: barcode,
    excludeItemId: excludeItemId,
  );
  if (hits.isEmpty) return DuplicateDecision.proceed;

  final byBarcode = hits.any((it) =>
      barcode != null &&
      barcode.trim().isNotEmpty &&
      (it.barcode?.trim() ?? '') == barcode.trim() &&
      it.spaceId != spaceId);

  // 空间名展示用；SpaceProvider 未加载时静默省略。
  String spaceName = '';
  try {
    for (final s in context.read<SpaceProvider>().spaces) {
      if (s.id == hits.first.spaceId) {
        spaceName = s.name;
        break;
      }
    }
  } catch (_) {}

  final whereText = spaceName.isNotEmpty ? '同空间「$spaceName」' : '同一空间';
  final content = byBarcode
      ? '你的家庭里已有相同条码的物品：\n${hits.take(3).map(_describeItem).join('\n')}'
      : '$whereText已有同名物品：\n${hits.take(3).map(_describeItem).join('\n')}';
  final more = hits.length > 3 ? '\n…等 ${hits.length} 件' : '';

  final decision = await showDialog<DuplicateDecision>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(byBarcode ? '该条码已录过' : '可能重复录入'),
      content: Text('$content$more\n\n若想累计数量，请在列表左滑该物品点「+1」，或到详情页编辑数量后保存。'),
      actions: [
        TextButton(
          onPressed: () =>
              Navigator.pop(dialogContext, DuplicateDecision.proceed),
          child: const Text('仍要添加'),
        ),
        // P3-5：查重场景首选动作是「查看已有」（引导用户复用而非重复建档），
        // 默认焦点落在它上面（autofocus），键盘/遥控直接确认即可。
        // 因此升为主按钮（Filled），「仍要添加」降为次要出口。
        FilledButton(
          autofocus: true,
          onPressed: () =>
              Navigator.pop(dialogContext, DuplicateDecision.viewExisting),
          child: const Text('查看已有'),
        ),
      ],
    ),
  );

  if (decision == DuplicateDecision.viewExisting) {
    if (context.mounted) {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => ItemDetailPage(item: hits.first)),
      );
    }
    return DuplicateDecision.viewExisting;
  }
  // v1.13.15 M9：showDialog 点遮罩/系统返回返回 null，必须按取消处理，
  // 绝不落到 proceed（旧实现末尾无条件 return proceed，把取消当成了继续保存）。
  return decision ?? DuplicateDecision.cancel;
}
