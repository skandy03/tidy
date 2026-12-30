// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

/// v1.15.3 B5：录入四类表单目的地共享轴转场（fade + 0.06 横移）。
///
/// 自写 Route 工厂，不引 animations 包、不动全局 pageTransitionsTheme；
/// 扫码相机页保持默认转场。系统「减弱动态效果」开启时直接返回终态。
Route<T> formSharedAxisRoute<T>(Widget page) {
  return PageRouteBuilder<T>(
    pageBuilder: (_, _, _) => page,
    transitionDuration: const Duration(milliseconds: 300),
    reverseTransitionDuration: const Duration(milliseconds: 250),
    transitionsBuilder: (context, animation, _, child) {
      if (MediaQuery.disableAnimationsOf(context)) return child;
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0.06, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}
