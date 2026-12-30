// v1.15.0 A2（G11 + R24②③）：未保存修改离开保护（单一实现）。
//
// 两类宿主共用一套判定：
// 1. 页面级 —— [UnsavedGuard]：拦系统返回 / AppBar 返回，脏态弹确认框；
// 2. 区块级 —— [UnsavedGuardContributor]：嵌在页面里的可编辑区块（周期维护、
//    家庭扫码源）把自己的脏状态登记到页面，由页面统一拦截。
//
// 用法（页面）：
//   class _FooState extends State<Foo> with UnsavedGuard<Foo> {
//     @override
//     String unsavedSignature() => '...';   // 当前可编辑状态的快照
//     // 装载完成 / 保存成功后：captureUnsavedBaseline();
//     // build：return guardPop(child: Scaffold(...));
//     // 程序化离开（保存/删除成功）：leavePage();
//   }
//
// 用法（区块）：
//   class _BarState extends State<Bar> with UnsavedGuardContributor<Bar> {
//     @override
//     String unsavedSignature() => '...';
//     // 装载完成 / 保存成功后：captureContributorBaseline();
//   }
import 'package:flutter/material.dart';

/// 区块向宿主页面登记未保存状态用的契约。
abstract class UnsavedGuardParticipant {
  bool get hasUnsavedChanges;
}

/// 页面级未保存保护混入。
mixin UnsavedGuard<T extends StatefulWidget> on State<T> {
  String? _unsavedBaseline;
  bool _unsavedHandled = false;
  final List<UnsavedGuardParticipant> _participants = [];

  /// 当前可编辑状态的快照（子类实现）。任何字段变化都必须体现在返回值里。
  String unsavedSignature();

  /// 快照基线（表单装载完成 / 保存成功后调用）。
  void captureUnsavedBaseline() {
    _unsavedBaseline = unsavedSignature();
    _unsavedHandled = false;
  }

  /// 本次离开不再拦截（程序化离开前自动调用，也可手动调用）。
  void markUnsavedHandled() {
    _unsavedHandled = true;
  }

  /// 登记区块级参与者（由 [UnsavedGuardContributor] 自动调用）。
  void registerParticipant(UnsavedGuardParticipant p) {
    if (!_participants.contains(p)) _participants.add(p);
  }

  /// 注销区块级参与者。
  void unregisterParticipant(UnsavedGuardParticipant p) {
    _participants.remove(p);
  }

  /// 是否有未保存修改：自身快照变了，或有区块参与者是脏的。
  bool get hasUnsavedChanges {
    if (_unsavedHandled) return false;
    if (_unsavedBaseline != null && unsavedSignature() != _unsavedBaseline) {
      return true;
    }
    for (final p in _participants) {
      if (p.hasUnsavedChanges) return true;
    }
    return false;
  }

  /// 统一确认框：取消默认焦点，主按钮用 error 色（不可恢复）。
  Future<bool> confirmDiscardUnsaved() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('放弃修改？'),
        content: const Text('有未保存的修改，确定离开吗？'),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('继续编辑'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('放弃修改'),
          ),
        ],
      ),
    );
    return result == true;
  }

  /// 程序化离开：标记本次离开不再拦截后 pop。
  void leavePage([Object? result]) {
    markUnsavedHandled();
    Navigator.of(context).pop(result);
  }

  /// 包一层 PopScope：脏态返回先弹确认，确认后放行。
  Widget guardPop({required Widget child}) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (!hasUnsavedChanges) {
          Navigator.of(context).pop();
          return;
        }
        final discard = await confirmDiscardUnsaved();
        if (discard && mounted) {
          markUnsavedHandled();
          Navigator.of(context).pop();
        }
      },
      child: _UnsavedGuardScope(guard: this, child: child),
    );
  }
}

/// 区块级未保存保护混入：把自己的脏状态登记给宿主页面。
mixin UnsavedGuardContributor<T extends StatefulWidget> on State<T>
    implements UnsavedGuardParticipant {
  UnsavedGuard? _guardHost;
  String? _contributorBaseline;

  /// 当前区块可编辑状态的快照（子类实现）。
  String unsavedSignature();

  /// 快照基线（数据装载完成 / 保存成功后调用）。
  void captureContributorBaseline() {
    _contributorBaseline = unsavedSignature();
  }

  /// 本次编辑已提交（保存成功后调用，等价于清脏）。
  void clearContributorDirty() {
    _contributorBaseline = unsavedSignature();
  }

  @override
  bool get hasUnsavedChanges {
    if (_contributorBaseline == null) return false;
    return unsavedSignature() != _contributorBaseline;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final host = context
        .getInheritedWidgetOfExactType<_UnsavedGuardScope>()
        ?.guard;
    if (identical(host, _guardHost)) return;
    _guardHost?.unregisterParticipant(this);
    _guardHost = host;
    host?.registerParticipant(this);
  }

  @override
  void dispose() {
    _guardHost?.unregisterParticipant(this);
    _guardHost = null;
    super.dispose();
  }
}

/// 把宿主 [UnsavedGuard] 暴露给子树里的 [UnsavedGuardContributor]。
class _UnsavedGuardScope extends InheritedWidget {
  const _UnsavedGuardScope({required this.guard, required super.child});

  final UnsavedGuard guard;

  @override
  bool updateShouldNotify(_UnsavedGuardScope oldWidget) =>
      !identical(guard, oldWidget.guard);
}
