import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../constants/colors.dart';
import 'product_image.dart';

/// Global fly-to-cart animation overlay.
/// Call [CartFlyOverlay.fly] right when adding an item to the cart from any screen.
class CartFlyOverlay {
  CartFlyOverlay._();

  /// Active cart icon target keys (most recently mounted visible one wins).
  static final List<GlobalKey> _targetKeys = [];

  /// Incremented when a flying item lands in the cart so target icons can bounce.
  static final ValueNotifier<int> cartBounceTick = ValueNotifier<int>(0);

  /// Register a cart icon [GlobalKey] as a landing target for the fly animation.
  static void registerTarget(GlobalKey key) {
    if (!_targetKeys.contains(key)) {
      _targetKeys.add(key);
    }
  }

  /// Unregister a cart icon [GlobalKey] when its widget is disposed.
  static void unregisterTarget(GlobalKey key) {
    _targetKeys.remove(key);
  }

  static Offset? _resolveTargetCenter() {
    for (int i = _targetKeys.length - 1; i >= 0; i--) {
      final ctx = _targetKeys[i].currentContext;
      if (ctx == null || !ctx.mounted) continue;
      final box = ctx.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize && box.attached) {
        final topLeft = box.localToGlobal(Offset.zero);
        // Only use targets that are currently inside the visible viewport
        if (topLeft.dx >= 0 && topLeft.dy >= 0) {
          return topLeft + Offset(box.size.width / 2, box.size.height / 2);
        }
      }
    }
    return null;
  }

  /// Launches a curved swipe-and-fly animation from [sourceContext] (the tapped
  /// button or card) to the active cart icon target.
  static void fly(
    BuildContext sourceContext, {
    required String imageUrl,
  }) {
    if (!sourceContext.mounted) return;
    final overlay = Overlay.maybeOf(sourceContext, rootOverlay: true);
    if (overlay == null) return;

    final screenSize = MediaQuery.sizeOf(sourceContext);
    Offset start = Offset(screenSize.width / 2, screenSize.height / 2);

    final sourceBox = sourceContext.findRenderObject() as RenderBox?;
    if (sourceBox != null && sourceBox.hasSize && sourceBox.attached) {
      final pos = sourceBox.localToGlobal(Offset.zero);
      start = pos + Offset(sourceBox.size.width / 2, sourceBox.size.height / 2);
    }

    final Offset end = _resolveTargetCenter() ??
        Offset(screenSize.width * 0.62, screenSize.height - 44);

    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _FlyToCartItem(
        start: start,
        end: end,
        imageUrl: imageUrl,
        onComplete: () {
          cartBounceTick.value++;
          entry.remove();
        },
      ),
    );

    overlay.insert(entry);
  }
}

class _FlyToCartItem extends StatefulWidget {
  final Offset start;
  final Offset end;
  final String imageUrl;
  final VoidCallback onComplete;

  const _FlyToCartItem({
    required this.start,
    required this.end,
    required this.imageUrl,
    required this.onComplete,
  });

  @override
  State<_FlyToCartItem> createState() => _FlyToCartItemState();
}

class _FlyToCartItemState extends State<_FlyToCartItem>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _progress;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
    _progress = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOutCubic,
    );
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        widget.onComplete();
      }
    });
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const double itemSize = 52.0;

    // Quadratic Bezier control point: arcs upward above both start and end
    final double midX = widget.start.dx + (widget.end.dx - widget.start.dx) * 0.38;
    final double arcPeakY = math.min(widget.start.dy, widget.end.dy) - 96.0;
    final Offset control = Offset(midX, arcPeakY.clamp(24.0, double.infinity));

    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _progress,
        builder: (context, child) {
          final t = _progress.value;
          final invT = 1.0 - t;

          // Quadratic Bezier: B(t) = (1-t)^2 * P0 + 2(1-t)t * P1 + t^2 * P2
          final double x = invT * invT * widget.start.dx +
              2 * invT * t * control.dx +
              t * t * widget.end.dx;
          final double y = invT * invT * widget.start.dy +
              2 * invT * t * control.dy +
              t * t * widget.end.dy;

          final double scale = 1.05 - (0.78 * t); // 1.05 -> 0.27
          final double opacity = t < 0.82 ? 1.0 : (1.0 - ((t - 0.82) / 0.18)).clamp(0.0, 1.0);
          final double rotation = 0.25 * math.sin(t * math.pi);

          return Stack(
            children: [
              Positioned(
                left: x - (itemSize / 2),
                top: y - (itemSize / 2),
                child: Opacity(
                  opacity: opacity,
                  child: Transform.rotate(
                    angle: rotation,
                    child: Transform.scale(
                      scale: scale,
                      child: child,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
        child: Container(
          width: itemSize,
          height: itemSize,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.primary, width: 2),
            boxShadow: [
              BoxShadow(
                color: AppColors.primary.withValues(alpha: 0.35),
                blurRadius: 12,
                spreadRadius: 2,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: ClipOval(
            child: ProductImage(
              imageUrl: widget.imageUrl,
              width: itemSize - 8,
              height: itemSize - 8,
              fit: BoxFit.cover,
            ),
          ),
        ),
      ),
    );
  }
}
