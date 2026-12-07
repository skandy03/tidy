import 'package:flutter/foundation.dart';

/// 底部 Tab 切换请求通道（不改动 5 Tab 骨架 / IndexedStack 结构）。
///
/// 用于子页内的「去录入」等恢复动作：子页只发请求，由 [HomePage] 统一
/// setState 切换 selectedIndex，避免子页反向持有父页 State 或循环 import。
class AppNavigation {
  const AppNavigation._();

  /// -1 表示无待处理请求；0..4 对应首页/空间/录入/统计/我的。
  static final ValueNotifier<int> tabRequest = ValueNotifier<int>(-1);

  /// 待聚焦的空间 id（扫码 deep link 用）：SpaceTab 消费后复位为 null。
  static final ValueNotifier<String?> spaceFocusRequest =
      ValueNotifier<String?>(null);

  static void goToTab(int index) {
    if (index >= 0 && index <= 4) tabRequest.value = index;
  }

  /// 切到空间 Tab 并下钻到指定空间（由 SpaceTab 消费请求）。
  static void goToSpace(String spaceId) {
    spaceFocusRequest.value = spaceId;
    tabRequest.value = 1;
  }
}
