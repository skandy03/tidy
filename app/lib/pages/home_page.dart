import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/house_provider.dart';
import '../providers/item_provider.dart';
import '../providers/space_provider.dart';
import '../providers/category_provider.dart';
import '../providers/tag_provider.dart';
import 'home/home_tab.dart';
import 'space/space_tab.dart';
import 'add/add_tab.dart';
import 'stats/stats_tab.dart';
import 'profile/profile_tab.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();

  static Future<void> initializeDataIfNeeded(BuildContext context) async {
    final houseProvider = context.read<HouseProvider>();
    final currentHouse = houseProvider.currentHouse;

    if (currentHouse == null) return;

    final itemProvider = context.read<ItemProvider>();
    final spaceProvider = context.read<SpaceProvider>();
    final categoryProvider = context.read<CategoryProvider>();
    final tagProvider = context.read<TagProvider>();

    // 并行加载，避免串行叠加等待；任一失败都要把错误抛给调用方，
    // 否则调用方的 loading 状态永远不复位（录入 Tab 永久转圈的根因）。
    await Future.wait([
      if (spaceProvider.spaces.isEmpty) spaceProvider.loadSpaces(currentHouse.id),
      if (itemProvider.items.isEmpty) itemProvider.loadItems(currentHouse.id),
      if (categoryProvider.categories.isEmpty) categoryProvider.loadCategories(),
      if (tagProvider.tags.isEmpty) tagProvider.loadTags(),
    ], eagerError: false);
  }
}

class _HomePageState extends State<HomePage> {
  int _currentIndex = 0;

  final List<Widget> _tabs = const [
    HomeTab(),
    SpaceTab(),
    AddTab(),
    StatsTab(),
    ProfileTab(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: _tabs,
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: (index) {
          setState(() {
            _currentIndex = index;
          });
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: '首页',
          ),
          NavigationDestination(
            icon: Icon(Icons.folder_outlined),
            selectedIcon: Icon(Icons.folder),
            label: '空间',
          ),
          NavigationDestination(
            icon: Icon(Icons.add_circle_outline),
            selectedIcon: Icon(Icons.add_circle),
            label: '录入',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart_outlined),
            selectedIcon: Icon(Icons.bar_chart),
            label: '统计',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: '我的',
          ),
        ],
      ),
    );
  }
}
