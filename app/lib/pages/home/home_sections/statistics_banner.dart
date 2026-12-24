// v1.9.12 P1-b：统计横幅
// part of pages/home/home_tab.dart（同一 library）；方法体逐行原样搬移，逻辑零变化。
part of '../home_tab.dart';

mixin HomeStatisticsBanner on State<HomeTab> {
  // ==== 跨分节 / 宿主方法（ignore unused）====
  // ignore: unused_element, unused_element_parameter
  double _calculateUniformFontSize(List<String> values, double maxWidth, {double baseFontSize = 32});
  // ignore: unused_element
  double _quantizeToStatLadder(double size);
  // ignore: unused_element — 由 HomeTodaySummary 混合同库调用
  Widget _buildPriceStatCards(BuildContext context, List<dynamic> items) {
    final totalPrice = items.fold(0.0, (sum, item) => sum + (item.price ?? 0) * item.quantity);
    return FutureBuilder<double>(
      future: _calculateTotalDailyCost(items),
      builder: (context, snapshot) {
        final dailyCost = snapshot.data ?? 0.0;
        final value1 = '¥${totalPrice >= 10000 ? totalPrice.toInt() : totalPrice.toStringAsFixed(2)}';
        final value2 = dailyCost > 0 ? '¥${dailyCost.toStringAsFixed(2)}' : '¥--';
        final screenWidth = MediaQuery.of(context).size.width;
        final cardWidth = (screenWidth - 32 - 12) / 2 - 32;
        // 基准与 headlineMedium 一致（28sp），只向下收缩防溢出，不放大；
        // 收缩结果量化到字阶（P2-8），不产生 27.3 这类非字阶值
        final fontSize = _quantizeToStatLadder(
          _calculateUniformFontSize(
            [value1, value2],
            cardWidth,
            baseFontSize: 28,
          ),
        );
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Row(
            children: [
              Expanded(
                child: _buildStatCard(
                  context,
                  label: '物品总价',
                  value: value1,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const TotalValueItemsPage(),
                    ),
                  ),
                  semanticsLabel: '物品总价 $value1，点击查看列表',
                  fontSize: fontSize,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: _buildStatCard(
                  context,
                  label: '日均成本',
                  value: value2,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const TotalValueItemsPage(),
                    ),
                  ),
                  semanticsLabel: '日均成本 $value2，点击查看明细',
                  fontSize: fontSize,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<double> _calculateTotalDailyCost(List<dynamic> items) async {
    final attributeProvider = context.read<AttributeProvider>();
    final itemProvider = context.read<ItemProvider>();

    if (attributeProvider.attributes.isEmpty) {
      await attributeProvider.loadAttributes();
    }

    final purchaseDateAttr = attributeProvider.attributes.firstWhere(
      (a) => a.name == '购买日期',
      orElse: () => Attribute(
        id: '',
        houseId: '',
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

    if (purchaseDateAttr.id.isEmpty) return 0.0;

    double totalDailyCost = 0.0;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    for (final item in items) {
      final itemTotalPrice = (item.price ?? 0) * item.quantity;
      if (itemTotalPrice <= 0) continue;

      final attrs = await itemProvider.getItemAttributes(item.id);
      final dateStr = attrs[purchaseDateAttr.id];
      if (dateStr == null || dateStr.isEmpty) continue;

      try {
        final purchaseDate = DateTime.parse(dateStr);
        final purchaseDay = DateTime(purchaseDate.year, purchaseDate.month, purchaseDate.day);
        final daysOwned = today.difference(purchaseDay).inDays;
        if (daysOwned >= 0) {
          totalDailyCost += itemTotalPrice / (daysOwned == 0 ? 1 : daysOwned);
        }
      } catch (_) {
        continue;
      }
    }

    return totalDailyCost;
  }

  // ignore: unused_element — 被其它分节 mixin/shell 调用
  Widget _buildStatCard(
    BuildContext context, {
    required String label,
    required String value,
    required VoidCallback onTap,
    required String semanticsLabel,
    bool valueIsError = false,
    double? fontSize,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final valueColor = valueIsError ? colorScheme.error : colorScheme.onPrimaryContainer;
    return Semantics(
      button: true,
      label: semanticsLabel,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 72),
        child: InkWell(
          onTap: onTap,
          customBorder: AppShape.card(BorderRadius.circular(AppRadius.lg)),
          child: Container(
            // 真机反馈：统计卡与购物清单卡（ListTile 两行 72dp）等高；
            // 只压内边距不动字号，minHeight 72 收口。
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
            decoration: ShapeDecoration(
              color: colorScheme.primaryContainer,
              shape: AppShape.card(BorderRadius.circular(AppRadius.lg)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  label,
                  style: AppText.bodySmall(context).copyWith(
                        color: colorScheme.onPrimaryContainer,
                      ),
                ),
                const SizedBox(height: AppSpacing.xs),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    value,
                    maxLines: 1,
                    // V5：与 _calculateUniformFontSize 的测量字重（bold）一致，
                    // 不再用默认 w400 渲染导致数值偏细、测量失真。
                    style: AppText.headlineMedium(context).copyWith(
                          color: valueColor,
                          fontSize: fontSize,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
