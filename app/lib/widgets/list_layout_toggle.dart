import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/settings_provider.dart';

/// 列表 / 网格布局切换按钮。偏好全局单一键，首页与空间主页同步。
class ListLayoutToggle extends StatelessWidget {
  const ListLayoutToggle({super.key});

  @override
  Widget build(BuildContext context) {
    // G1：只订阅 isGridView，其它设置变化不再重建切换按钮
    final isGrid = context.select<SettingsProvider, bool>((s) => s.isGridView);
    return IconButton(
      icon: Icon(isGrid ? Icons.view_list_outlined : Icons.grid_view_outlined),
      tooltip: isGrid ? '切换为列表视图' : '切换为网格视图',
      onPressed: () =>
          context.read<SettingsProvider>().setListViewMode(isGrid ? 'list' : 'grid'),
    );
  }
}
