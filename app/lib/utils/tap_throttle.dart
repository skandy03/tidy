/// v1.13.12 第 9 项：500ms 防连点。
///
/// 同一入口在冷却窗口内的重复点击直接忽略（不重复提交、不重复压栈）。
/// 时钟可注入，便于单测。
class TapThrottle {
  TapThrottle({this.window = const Duration(milliseconds: 500), DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final Duration window;
  final DateTime Function() _now;
  DateTime? _lastAt;

  /// 允许本次点击则返回 true 并记时，冷却期内返回 false。
  bool allow() {
    final t = _now();
    final last = _lastAt;
    if (last != null && t.difference(last) < window) return false;
    _lastAt = t;
    return true;
  }

  /// 重置冷却（测试或需要立即再次放行时使用）。
  void reset() {
    _lastAt = null;
  }
}
