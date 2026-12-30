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
import 'profile/backup_transfer_page.dart';
import '../services/backup_reminder_service.dart';
import '../utils/app_navigation.dart';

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

  // v1.13.14 第 6 项：五个 Tab 按需构建（此前 IndexedStack 启动即构建全部 5 页）。
  // 访问过才建；建过就留在树里（IndexedStack 保状态），未访问的用占位。
  final List<bool> _tabBuilt = <bool>[true, false, false, false, false];

  void _selectTab(int index) {
    if (index < 0 || index >= _tabs.length) return;
    setState(() {
      _currentIndex = index;
      _tabBuilt[index] = true;
    });
  }

  @override
  void initState() {
    super.initState();
    // 首帧后再弹备份提醒，避免与启动流程/其他弹窗抢 navigator。
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShowBackupReminder());
    AppNavigation.tabRequest.addListener(_onTabRequest);
  }

  @override
  void dispose() {
    AppNavigation.tabRequest.removeListener(_onTabRequest);
    super.dispose();
  }

  void _onTabRequest() {
    final index = AppNavigation.tabRequest.value;
    if (index >= 0 && index < _tabs.length && mounted) {
      _selectTab(index);
      // 复位，避免同值二次请求被 ValueNotifier 去重吞掉
      AppNavigation.tabRequest.value = -1;
    }
  }

  Future<void> _maybeShowBackupReminder() async {
    if (!mounted) return;
    if (context.read<ItemProvider>().items.isEmpty) return;
    final service = BackupReminderService();
    if (!await service.shouldRemind() || !mounted) return;
    final last = await service.lastBackupAt();
    final days = last == null
        ? null
        : DateTime.now().difference(last).inDays;
    final detail = days == null
        ? '你还没有做过完整备份。建议导出一份 JSON 存到 NAS 以外的位置（图片由服务器自身备份）。'
        : '距上次完整备份已 $days 天。建议导出一份 JSON 存到 NAS 以外的位置（图片由服务器自身备份）。';
    if (!mounted) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('备份提醒'),
        content: Text(detail),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'later'),
            child: const Text('7 天后再提醒'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'done'),
            child: const Text('我已备份'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'backup'),
            child: const Text('去备份'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case 'backup':
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const BackupTransferPage()),
        );
        break;
      case 'done':
        await service.markBackedUp();
        break;
      case 'later':
      default:
        await service.snooze(7);
    }
  }

  @override
  Widget build(BuildContext context) {
    // v1.13.14 第 6 项：根页返回拦截——不在首页 Tab 时按返回先回首页，
    // 不再直接退出 App（表单页自身的未保存保护见 item_form_page 的 PopScope）。
    return PopScope(
      canPop: _currentIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _currentIndex != 0) _selectTab(0);
      },
      child: Scaffold(
        body: IndexedStack(
          index: _currentIndex,
          children: [
            for (var i = 0; i < _tabs.length; i++)
              _tabBuilt[i] ? _tabs[i] : const SizedBox.shrink(),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _currentIndex,
          onDestinationSelected: _selectTab,
          // 图标族统一 outlined（P2-5 / redesign-vision.md §3.3）的唯一例外：
          // bottom-nav selectedIcon 保留 filled，用「线稿→实心」表达选中态。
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
      ),
    );
  }
}
