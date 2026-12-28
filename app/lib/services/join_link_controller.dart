import 'package:flutter/foundation.dart';

import '../pages/profile/invite_scanner_page.dart' show parseInviteCode;

/// 深链处理结果。
enum JoinLinkAction {
  /// 不是邀请链接 / 重复投递 / 加入页已在栈上：什么都不做。
  ignore,

  /// 是 `tidy://join` 但码格式不合法：给兜底提示。
  invalid,

  /// 尚未登录：邀请码已暂存，登录成功后消费。
  pending,

  /// 可以立即压栈进入加入页。
  navigate,
}

/// v1.13.12 第 9 项（M-17 切片）：`tidy://join?c=XXXXXX` 深链处理状态机。
///
/// 把「去重 / 未登录暂存 / 消费 / 导航复位」从 Widget 里抽出来：
/// - 根状态机（未登录也能收到链接）与加入页共用同一份状态；
/// - 重复投递同一链接不叠页，加入页退出后复位，同链接可再次进入；
/// - 未登录时暂存邀请码，登录成功后由 [consumePending] 取走。
class JoinLinkController extends ChangeNotifier {
  String? _pendingCode;
  String? _lastHandledLink;
  String? _lastCode;
  bool _navigating = false;

  /// 暂存中的邀请码（未登录收到链接时）。
  String? get pendingCode => _pendingCode;
  bool get hasPending => _pendingCode != null;

  /// 最近一次解析出的有效邀请码（[JoinLinkAction.navigate] 时使用）。
  String? get lastCode => _lastCode;

  /// 处理一条深链。[ready] 表示主界面/导航器是否就绪（已登录）。
  JoinLinkAction handleUri(Uri uri, {required bool ready}) {
    if (uri.scheme != 'tidy' || uri.host != 'join') return JoinLinkAction.ignore;
    final raw = uri.toString();
    // 重复投递（后台恢复 / 系统重发）与「加入页已在栈上」都忽略，避免叠页
    if (raw == _lastHandledLink || _navigating) return JoinLinkAction.ignore;
    final code = parseInviteCode(raw);
    if (code == null) return JoinLinkAction.invalid;
    _lastHandledLink = raw;
    _lastCode = code;
    if (!ready) {
      _pendingCode = code;
      notifyListeners();
      return JoinLinkAction.pending;
    }
    _navigating = true;
    return JoinLinkAction.navigate;
  }

  /// 取走暂存的邀请码（登录成功后调用），没有则返回 null。
  String? consumePending() {
    final code = _pendingCode;
    if (code == null) return null;
    _pendingCode = null;
    notifyListeners();
    return code;
  }

  /// 加入页退出（或压栈失败）后调用：复位去重状态，同链接可再次进入。
  void navigationFinished() {
    _navigating = false;
    _lastHandledLink = null;
  }
}
