import 'package:flutter/material.dart';

/// Lightweight fade + slight horizontal slide transition.
/// Use this everywhere instead of raw MaterialPageRoute to eliminate
/// the heavy default page-flip latency (~100 ms of jank on mid-range phones).
Route<T> smoothRoute<T>(Widget page, {Duration duration = const Duration(milliseconds: 220)}) {
  return PageRouteBuilder<T>(
    pageBuilder: (context, animation, secondaryAnimation) => page,
    transitionDuration: duration,
    reverseTransitionDuration: const Duration(milliseconds: 180),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final slide = Tween<Offset>(
        begin: const Offset(0.05, 0),
        end: Offset.zero,
      ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOut));
      final fade = CurvedAnimation(parent: animation, curve: Curves.easeIn);
      return SlideTransition(
        position: slide,
        child: FadeTransition(opacity: fade, child: child),
      );
    },
  );
}
