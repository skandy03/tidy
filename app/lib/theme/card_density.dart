import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../providers/settings_provider.dart';

/// v1.15.3 B4：物品卡片密度双档规格（默认舒适，沿用现值）。
///
/// 五参数口径：缩略图 / 卡片间距 / 列表行最小高度 / 网格文字内边距 / 网格列数。
/// 紧凑档禁缩略图单独点击（整卡进详情），舒适档缩略图命中扩至 48dp。
enum CardDensityMode { comfortable, compact }

class CardDensitySpec {
  final double thumbnailSize;
  final double cardSpacing;
  final double listMinHeight;
  final double gridTextPadding;
  final int gridColumns;

  const CardDensitySpec({
    required this.thumbnailSize,
    required this.cardSpacing,
    required this.listMinHeight,
    required this.gridTextPadding,
    required this.gridColumns,
  });

  static const comfortable = CardDensitySpec(
    thumbnailSize: 40,
    cardSpacing: 12,
    listMinHeight: 72,
    gridTextPadding: 12,
    gridColumns: 2,
  );

  static const compact = CardDensitySpec(
    thumbnailSize: 32,
    cardSpacing: 8,
    listMinHeight: 56,
    gridTextPadding: 8,
    gridColumns: 3,
  );

  static CardDensitySpec fromName(String name) =>
      name == 'compact' ? compact : comfortable;

  /// 读取当前密度档。在 Sliver itemBuilder 内调用，故用 Provider.of
  /// 而非 context.select（Flutter 3.50 禁止在 Sliver itemBuilder 内 select）。
  static CardDensitySpec of(BuildContext context) {
    final mode = Provider.of<SettingsProvider>(context).cardDensity;
    return fromName(mode);
  }
}
