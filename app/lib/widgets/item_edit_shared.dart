import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart' as models;
import '../pages/profile/category_edit_page.dart';
import '../providers/attribute_provider.dart';
import '../providers/category_provider.dart';
import '../providers/house_provider.dart';
import '../providers/space_provider.dart';
import '../providers/tag_provider.dart';
import '../theme/app_text.dart';
import 'error_state_view.dart';
import '../theme/app_spacing.dart';
import '../theme/app_icon_size.dart';
import 'filter_chip.dart';

/// G3 表单↔详情共享区块：标签/备注/价格/扩展属性（含字段编辑器级联）/
/// 位置选择弹层——item_form_page 与 item_detail_page 的双份实现收口。
///
/// 纯搬移契约：
/// - 方法体以 item_form_page 版本为准逐行搬移，仅做两类参数化：
///   ① 宿主私有字段改由抽象成员暴露（getter/setter，映射到各自字段）；
///   ② 两页仅有漂移以钩子保留各自行为（详情页的移动确认、打开链接、
///      目标日期计算差异、字段 key 差异），互不吞并。
/// - 扩展属性缓存字段（extAttributesFuture/CategoryId）仅服务共享区块，
///   随方法一起上移。
mixin ItemEditShared<T extends StatefulWidget> on State<T> {
  // ==== 宿主 State 暴露的字段 ====
  TextEditingController get noteController;
  TextEditingController get priceController;
  TextEditingController get quantityController;
  TextEditingController get totalPriceController;
  bool get isCalculating;
  set isCalculating(bool v);
  Map<String, String> get customAttributes;
  String? get selectedCategory;
  String? get selectedCategoryId;
  List<String> get selectedTags;
  String? get selectedSpaceId;

  // ==== 行为钩子（两页仅有漂移处）====
  /// 表单页字段带 ValueKey(true)，详情页无(false)
  bool get attributeFieldHasKey;
  /// 详情页 link 字段的「打开链接」；表单页传 null
  Future<void> Function(String url)? get onOpenTextLink;
  /// 时长字段构造器（两页目标日期换算存在语义差异，保留各自实现）
  Widget Function(models.Attribute attribute, String currentValue, List<String> options,
      String targetDateField, String sourceDateField) get durationFieldBuilder;
  /// 选择生产/购买日期后重算目标日期（同上，保留各自实现）
  void Function(String sourceDateName) get targetDateHook;
  /// 位置选中处理：表单 = 联动+清错+撤固定条；详情 = 移动确认
  Future<void> Function(models.Space space) get onSpacePicked;

  /// H1 跨家庭转移：位置弹层是否允许切换家庭并选其他家庭的空间。
  /// 详情页 override 为 true；录入页默认 false（家庭条只读展示当前家庭名）。
  bool get allowCrossHousePick => false;

  /// H1 跨家庭转移确认后的宿主处理（详情页：moveItem(targetHouseId) 后退出）。
  /// null 时弹层禁用跨家庭选择（录入页新建物品无归属争议）。
  Future<void> Function(models.Space space, models.House targetHouse)?
      get onCrossHouseSpacePicked => null;

  // ==== 扩展属性加载缓存（仅共享区块使用）====
  Future<List<models.Attribute>>? extAttributesFuture;
  String? extAttributesCategoryId;

  Widget buildTagSection() {
    return Consumer2<TagProvider, HouseProvider>(
      builder: (context, tagProvider, houseProvider, _) {
        final currentHouse = houseProvider.currentHouse;
        if (currentHouse != null && tagProvider.tags.isEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            tagProvider.loadTags();
          });
        }

        final tags = tagProvider.tags;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('标签（选填）', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                const Spacer(),
                TextButton.icon(
                  onPressed: () => showAddTagDialog(tagProvider, currentHouse),
                  icon: const Icon(Icons.add_outlined, size: AppIconSize.xs),
                  label: const Text('添加'),
                  // v1.16 V1-1c：compact 扣 8px，写 44 实际落 36。
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, 44),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: tags.map((tag) {
                final isSelected = selectedTags.contains(tag.name);
                return AppFilterChip(
                  label: tag.name,
                  selected: isSelected,
                  onTap: () {
                    setState(() {
                      if (!isSelected) {
                        if (!selectedTags.contains(tag.name)) {
                          selectedTags.add(tag.name);
                        }
                      } else {
                        selectedTags.remove(tag.name);
                      }
                    });
                  },
                );
              }).toList(),
            ),
          ],
        );
      },
    );
  }

  Future<void> showAddTagDialog(TagProvider tagProvider, models.House? currentHouse) async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('添加新标签'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            hintText: '请输入标签名称',
          ),
          autofocus: true,
          onSubmitted: (value) {
            if (value.trim().isNotEmpty) {
              Navigator.pop(context, value.trim());
            }
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (controller.text.trim().isNotEmpty) {
                Navigator.pop(context, controller.text.trim());
              }
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );

    if (result != null && result.isNotEmpty && currentHouse != null) {
      setState(() {
        if (!selectedTags.contains(result)) {
          selectedTags.add(result);
        }
      });
      await tagProvider.addTag(houseId: currentHouse.id, name: result);
    }
  }

  Widget buildNoteField() {
    // v1.13.3：hintText 有输入后消失，改用常驻浮动 labelText（与「维护周期」一致）；
    // 去 prefixIcon 释放约 48dp 行宽并避免图标把输入框撑高。
    return TextFormField(
      controller: noteController,
      decoration: InputDecoration(
        labelText: '备注',
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ),
      maxLines: 2,
    );
  }

  Widget buildPriceSection() {
    return Column(
      children: [
        TextFormField(
          controller: priceController,
          decoration: InputDecoration(
            hintText: '单价',
            helperText: '选填，不填则归入等待估值',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            prefixIcon: const Icon(Icons.money_outlined),
            prefixText: '¥ ',
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (value) {
            if (isCalculating) return;
            isCalculating = true;
            setState(() {
              final price = double.tryParse(value);
              final quantity = int.tryParse(quantityController.text) ?? 1;
              if (price != null) {
                totalPriceController.text = (price * quantity).toStringAsFixed(2);
              } else {
                totalPriceController.clear();
              }
            });
            isCalculating = false;
          },
        ),
        const SizedBox(height: AppSpacing.md),
        TextFormField(
          controller: totalPriceController,
          decoration: InputDecoration(
            hintText: '总价（选填）',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            prefixIcon: const Icon(Icons.money_outlined),
            prefixText: '¥ ',
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (value) {
            if (isCalculating) return;
            isCalculating = true;
            setState(() {
              final total = double.tryParse(value);
              final quantity = int.tryParse(quantityController.text) ?? 1;
              if (total != null && quantity > 0) {
                priceController.text = (total / quantity).toStringAsFixed(2);
              } else {
                priceController.clear();
              }
            });
            isCalculating = false;
          },
        ),
      ],
    );
  }

  Widget buildExtendedInfoSection() {
    return Consumer3<AttributeProvider, CategoryProvider, HouseProvider>(
      builder: (context, attributeProvider, categoryProvider, houseProvider, _) {
        final currentHouse = houseProvider.currentHouse;
        if (currentHouse == null) return const SizedBox();

        final category = categoryProvider.categories.firstWhere(
          (c) => c.name == selectedCategory,
          orElse: () => models.Category(id: '', houseId: currentHouse.id, name: '其他', icon: null, sortOrder: 0, createdAt: DateTime.now()),
        );

        return FutureBuilder<List<models.Attribute>>(
          future: extAttributes(attributeProvider, category.id),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: ErrorStateView(
                  compact: true,
                  expand: false,
                  message: '未能加载扩展属性',
                  detail: snapshot.error.toString(),
                  onRetry: () => setState(() {
                    extAttributesFuture = null;
                    extAttributesCategoryId = null;
                  }),
                ),
              );
            }
            if (!snapshot.hasData) {
              return const Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: EdgeInsets.all(AppSpacing.lg),
                  child: Center(child: CircularProgressIndicator()),
                ),
              );
            }

            final attributes = snapshot.data!;
            
            if (attributes.isEmpty) {
              return const SizedBox();
            }

            return Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '扩展信息',
                          style: AppText.titleMedium(context),
                        ),
                        IconButton(
                          icon: const Icon(Icons.edit_outlined, size: AppIconSize.sm),
                          tooltip: '编辑分类',
                          onPressed: () {
                            final categoryProvider = context.read<CategoryProvider>();
                            final category = categoryProvider.categories.firstWhereOrNull(
                              (c) => c.id == selectedCategoryId,
                            );
                            if (category != null) {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => CategoryEditPage(category: category),
                                ),
                              );
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    ...attributes.map((attr) => buildAttributeField(attr)),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<List<models.Attribute>> extAttributes(
      AttributeProvider provider, String categoryId) {
    if (extAttributesFuture == null || extAttributesCategoryId != categoryId) {
      extAttributesCategoryId = categoryId;
      extAttributesFuture = provider.getAttributesForCategory(categoryId);
    }
    return extAttributesFuture!;
  }

  Widget buildAttributeField(models.Attribute attribute) {
    final options = attribute.options?.split(';') ?? [];
    final currentValue = customAttributes[attribute.id] ?? '';

    return Padding(
      key: attributeFieldHasKey ? ValueKey('attr_${attribute.id}_$currentValue') : null,
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(attribute.name),
          if (attribute.hint != null)
            Text(attribute.hint!, style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: AppSpacing.sm),
          buildAttributeInput(attribute, currentValue, options),
        ],
      ),
    );
  }

  Widget buildAttributeInput(models.Attribute attribute, String currentValue, List<String> options) {
    switch (attribute.type) {
      case 'number':
        return TextFormField(
          initialValue: currentValue,
          decoration: InputDecoration(
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (value) => customAttributes[attribute.id] = value,
        );
      case 'duration':
        if (attribute.name == '保质期') {
          return durationFieldBuilder(attribute, currentValue, options, '过期日期', '生产日期');
        } else if (attribute.name == '保修期') {
          return durationFieldBuilder(attribute, currentValue, options, '过保日期', '购买日期');
        }
        return durationFieldBuilder(attribute, currentValue, options, '', '');
      case 'date':
        return InkWell(
          onTap: () async {
            final date = await showDatePicker(
              context: context,
              initialDate: currentValue.isNotEmpty
                  ? DateTime.parse(currentValue)
                  : DateTime.now(),
              firstDate: DateTime.now().subtract(const Duration(days: 365 * 10)),
              lastDate: DateTime.now().add(const Duration(days: 365 * 10)),
            );
            if (date != null) {
              setState(() {
                customAttributes[attribute.id] = formatDate(date);
                targetDateHook(attribute.name);
              });
            }
          },
          child: InputDecorator(
            decoration: InputDecoration(
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  currentValue.isNotEmpty ? currentValue : '请选择',
                  style: AppText.bodyMedium(context).copyWith(color: currentValue.isNotEmpty ? null : Theme.of(context).colorScheme.onSurfaceVariant),
                ),
                const Icon(Icons.calendar_today_outlined),
              ],
            ),
          ),
        );
      case 'select':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: options.map((opt) {
                final isSelected = currentValue == opt;
                return AppFilterChip(
                  label: opt,
                  selected: isSelected,
                  onTap: () {
                    setState(() {
                      if (!isSelected) {
                        customAttributes[attribute.id] = opt;
                      } else {
                        customAttributes.remove(attribute.id);
                      }
                    });
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: AppSpacing.xs),
            TextButton.icon(
              onPressed: () => showAddAttributeOptionDialog(attribute),
              icon: const Icon(Icons.add_outlined, size: AppIconSize.xs),
              label: const Text('添加选项'),
              // v1.16 V1-1c：compact 扣 8px，写 44 实际落 36。
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(0, 44),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
              ),
            ),
          ],
        );
      case 'multi_select':
        final selectedValues = currentValue.isNotEmpty ? currentValue.split(';') : <String>[];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: options.map((opt) {
                final isSelected = selectedValues.contains(opt);
                return AppFilterChip(
                  label: opt,
                  selected: isSelected,
                  onTap: () {
                    setState(() {
                      if (!isSelected) {
                        selectedValues.add(opt);
                      } else {
                        selectedValues.remove(opt);
                      }
                      if (selectedValues.isNotEmpty) {
                        customAttributes[attribute.id] = selectedValues.join(';');
                      } else {
                        customAttributes.remove(attribute.id);
                      }
                    });
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: AppSpacing.xs),
            TextButton.icon(
              onPressed: () => showAddAttributeOptionDialog(attribute),
              icon: const Icon(Icons.add_outlined, size: AppIconSize.xs),
              label: const Text('添加选项'),
              // v1.16 V1-1c：compact 扣 8px，写 44 实际落 36。
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(0, 44),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
              ),
            ),
          ],
        );
      case 'link':
        return TextFormField(
          initialValue: currentValue,
          decoration: InputDecoration(
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            prefixIcon: const Icon(Icons.link_outlined),
            hintText: '请输入链接地址',
            // G3：详情页有「打开链接」入口；表单页传 null 保持原样（maxLines: 1）
            suffixIcon: onOpenTextLink != null && currentValue.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.open_in_new_outlined),
                    tooltip: '打开链接',
                    onPressed: () => onOpenTextLink!(currentValue),
                  )
                : null,
          ),
          keyboardType: TextInputType.url,
          maxLines: onOpenTextLink == null ? 1 : null,
          onChanged: (value) => customAttributes[attribute.id] = value,
        );
      case 'text':
        return TextFormField(
          initialValue: currentValue,
          decoration: InputDecoration(
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
          ),
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          // v1.13.2 批次 2：默认单行紧凑，长文本可自动增高至 3 行
          minLines: 1,
          maxLines: 3,
          onChanged: (value) => customAttributes[attribute.id] = value,
        );
      default:
        return TextFormField(
          initialValue: currentValue,
          decoration: InputDecoration(
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
          ),
          maxLines: 1,
          onChanged: (value) => customAttributes[attribute.id] = value,
        );
    }
  }

  Future<void> showAddAttributeOptionDialog(models.Attribute attribute) async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('添加${attribute.name}选项'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            hintText: '请输入选项名称',
          ),
          autofocus: true,
          onSubmitted: (value) {
            if (value.trim().isNotEmpty) {
              Navigator.pop(context, value.trim());
            }
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (controller.text.trim().isNotEmpty) {
                Navigator.pop(context, controller.text.trim());
              }
            },
            child: const Text('添加'),
          ),
        ],
      ),
    );

    if (result != null && result.isNotEmpty) {
      if (!mounted) return;
      final attributeProvider = context.read<AttributeProvider>();
      final currentOptions = attribute.options ?? '';
      final newOptions = currentOptions.isEmpty ? result : '$currentOptions;$result';
      await attributeProvider.updateAttributeOptions(attribute.id, newOptions);
      setState(() {});
    }
  }

  models.Attribute? findAttributeByName(String name) {
    final attributeProvider = Provider.of<AttributeProvider>(context, listen: false);
    final houseProvider = Provider.of<HouseProvider>(context, listen: false);

    if (houseProvider.currentHouse == null) return null;

    return attributeProvider.attributes.firstWhere(
      (a) => a.name == name,
      orElse: () => models.Attribute(
        id: '',
        houseId: houseProvider.currentHouse!.id,
        name: '',
        type: '',
        hint: null,
        options: null,
        required: false,
        sortOrder: 0,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    );
  }

  String formatDate(DateTime date) {
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }

  void showSpacePickerBottomSheet(SpaceProvider spaceProvider, String houseId) {
    // H1 跨家庭转移：详情页（allowCrossHousePick=true）可切换家庭选空间，
    // 选其他家庭空间后底部出确认条防误触，确认走 onCrossHouseSpacePicked；
    // 录入页默认 false——家庭条只读展示当前家庭名，行为与原版完全一致。
    final houseProvider = context.read<HouseProvider>();
    final allHouses = houseProvider.houses;
    final currentHouseName = allHouses
            .firstWhereOrNull((h) => h.id == houseId)
            ?.name ??
        '当前家庭';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (dialogContext) {
        String browseHouseId = houseId;
        models.Space? crossPickSpace;
        models.House? crossPickHouse;
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            final browseSpaces =
                spaceProvider.getAllSpacesExceptSpecial(browseHouseId);
            final pendingSpace = browseHouseId == houseId
                ? spaceProvider.getPendingSpace(houseId)
                : null;
            return DraggableScrollableSheet(
              initialChildSize: 0.5,
              minChildSize: 0.3,
              maxChildSize: 0.8,
              expand: false,
              builder: (innerContext, scrollController) => Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Row(
                      children: [
                        Text('选择位置', style: AppText.titleLarge(sheetContext)),
                        const Spacer(),
                        IconButton(
                          tooltip: '关闭',
                          icon: const Icon(Icons.close_outlined),
                          onPressed: () => Navigator.pop(sheetContext),
                        ),
                      ],
                    ),
                  ),
                  if (allowCrossHousePick && allHouses.length > 1)
                    // H1 家庭切换条：当前家庭 + 其他家庭横滑 chips
                    SizedBox(
                      height: 40,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                        children: [
                          for (final h in allHouses)
                            Padding(
                              padding: const EdgeInsets.only(right: AppSpacing.sm),
                              child: AppFilterChip(
                                label: h.name,
                                selected: browseHouseId == h.id,
                                onTap: () => setSheetState(() {
                                  browseHouseId = h.id;
                                  crossPickSpace = null;
                                  crossPickHouse = null;
                                }),
                              ),
                            ),
                        ],
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Row(
                        children: [
                          Icon(Icons.home_outlined,
                              size: AppIconSize.xs,
                              color:
                                  Theme.of(sheetContext).colorScheme.outline),
                          const SizedBox(width: AppSpacing.xs),
                          Text(
                            currentHouseName,
                            style: AppText.bodySmall(sheetContext).copyWith(
                              color: Theme.of(sheetContext)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  const Divider(height: 1),
                  Expanded(
                    child: ListView(
                      controller: scrollController,
                      padding: const EdgeInsets.all(AppSpacing.sm),
                      children: [
                        if (pendingSpace != null)
                          ListTile(
                            dense: true,
                            contentPadding:
                                const EdgeInsets.only(left: AppSpacing.lg, right: AppSpacing.lg),
                            leading: Icon(
                              selectedSpaceId == pendingSpace.id
                                  ? Icons.radio_button_checked
                                  : Icons.radio_button_unchecked,
                              color: selectedSpaceId == pendingSpace.id
                                  ? Theme.of(sheetContext).colorScheme.primary
                                  : Theme.of(sheetContext).colorScheme.outline,
                            ),
                            title: Text(
                              '待整理',
                              style: AppText.bodyLarge(sheetContext).copyWith(fontWeight: selectedSpaceId == pendingSpace.id ? FontWeight.w600 : FontWeight.normal),
                            ),
                            trailing: Icon(Icons.inbox_outlined,
                                size: AppIconSize.sm,
                                color:
                                    Theme.of(context).colorScheme.outline),
                            onTap: () async {
                              // G3：选择处理（含各页确认/清错/联动）由宿主 onSpacePicked 承担
                              await onSpacePicked(pendingSpace);
                              if (sheetContext.mounted) {
                                Navigator.pop(sheetContext);
                              }
                            },
                          ),
                        ...buildSpaceTreeItems(
                          browseSpaces,
                          null,
                          spaceProvider,
                          0,
                          sheetContext,
                          browseHouseId: browseHouseId,
                          currentHouseId: houseId,
                          onCrossHouseTap: (space) => setSheetState(() {
                            crossPickSpace = space;
                            crossPickHouse = allHouses.firstWhereOrNull(
                                (h) => h.id == browseHouseId);
                          }),
                        ),
                      ],
                    ),
                  ),
                  // H1 跨家庭确认条：选中其他家庭空间后出现（防误触，一眼看到是跨家庭）
                  if (crossPickSpace != null && crossPickHouse != null)
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                      decoration: BoxDecoration(
                        color: Theme.of(sheetContext)
                            .colorScheme
                            .surfaceContainerHighest,
                        border: Border(
                          top: BorderSide(
                              color: Theme.of(sheetContext).dividerColor),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '将移至「${crossPickHouse!.name}」· '
                              '${spaceProvider.getSpacePath(crossPickSpace!, includeSelf: true)}',
                              style: AppText.bodySmall(sheetContext),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          FilledButton(
                            onPressed: () async {
                              final space = crossPickSpace!;
                              final house = crossPickHouse!;
                              Navigator.pop(sheetContext);
                              await onCrossHouseSpacePicked
                                  ?.call(space, house);
                            },
                            child: const Text('确认转移'),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  List<Widget> buildSpaceTreeItems(
    List<models.Space> allSpaces,
    String? parentId,
    SpaceProvider spaceProvider,
    int level,
    BuildContext sheetContext, {
    String? browseHouseId,
    String currentHouseId = '',
    void Function(models.Space space)? onCrossHouseTap,
  }) {
    final children = allSpaces.where((s) => s.parentId == parentId).toList();
    return children.map((space) {
      final subChildren = allSpaces.where((s) => s.parentId == space.id).toList();
      final isSelected = selectedSpaceId == space.id;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.only(left: 16.0 * level + 16, right: AppSpacing.lg),
            leading: Icon(
              isSelected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
              color: isSelected ? Theme.of(sheetContext).colorScheme.primary : Theme.of(sheetContext).colorScheme.outline,
            ),
            title: Text(
              space.name,
              style: AppText.bodyLarge(sheetContext).copyWith(fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal),
            ),
            trailing: subChildren.isNotEmpty
                ? Icon(Icons.folder_outlined, size: AppIconSize.sm, color: Theme.of(sheetContext).colorScheme.outline)
                : null,
            onTap: () async {
              // H1：浏览其他家庭时不直接落位，置入底部确认条等用户确认
              if (onCrossHouseTap != null && browseHouseId != currentHouseId) {
                onCrossHouseTap(space);
                return;
              }
              await onSpacePicked(space);
              if (sheetContext.mounted) Navigator.pop(sheetContext);
            },
          ),
          ...buildSpaceTreeItems(
            allSpaces,
            space.id,
            spaceProvider,
            level + 1,
            sheetContext,
            browseHouseId: browseHouseId,
            currentHouseId: currentHouseId,
            onCrossHouseTap: onCrossHouseTap,
          ),
        ],
      );
    }).toList();
  }
}
