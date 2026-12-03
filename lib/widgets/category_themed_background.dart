import 'dart:math' as math;
import 'package:flutter/material.dart';

enum _CategoryThemeType {
  vegetables,
  fruits,
  dairy,
  bakery,
  snacks,
  beverages,
  other,
}

/// Decorative colorful themed background with scattered category-specific
/// miniature vector illustrations placed behind existing product lists/grids.
class CategoryThemedBackground extends StatelessWidget {
  final String categoryName;
  final Widget child;

  const CategoryThemedBackground({
    super.key,
    required this.categoryName,
    required this.child,
  });

  static _CategoryThemeType _resolveTheme(String raw) {
    final s = raw.trim().toLowerCase();
    if (s.contains('veg')) return _CategoryThemeType.vegetables;
    if (s.contains('fruit')) return _CategoryThemeType.fruits;
    if (s.contains('dairy') || s.contains('milk')) return _CategoryThemeType.dairy;
    if (s.contains('bakery') || s.contains('bread') || s.contains('cake')) {
      return _CategoryThemeType.bakery;
    }
    if (s.contains('snack') || s.contains('chip') || s.contains('biscuit')) {
      return _CategoryThemeType.snacks;
    }
    if (s.contains('beverage') || s.contains('drink') || s.contains('juice')) {
      return _CategoryThemeType.beverages;
    }
    return _CategoryThemeType.other;
  }

  static _CategoryPalette _paletteFor(_CategoryThemeType type) {
    switch (type) {
      case _CategoryThemeType.vegetables:
        return const _CategoryPalette(
          gradientColors: [
            Color(0xFFEDF9EE),
            Color(0xFFDDF4DF),
            Color(0xFFEAF7EB),
          ],
          blobA: Color(0xFFBFEBC2),
          blobB: Color(0xFFCDEFD0),
        );
      case _CategoryThemeType.fruits:
        return const _CategoryPalette(
          gradientColors: [
            Color(0xFFFFF2E6),
            Color(0xFFFFDFCA),
            Color(0xFFFFECE0),
          ],
          blobA: Color(0xFFFFCBA8),
          blobB: Color(0xFFFFD8A8),
        );
      case _CategoryThemeType.dairy:
        return const _CategoryPalette(
          gradientColors: [
            Color(0xFFFFF8F0),
            Color(0xFFFFEBD8),
            Color(0xFFFFF4E8),
          ],
          blobA: Color(0xFFFFDDBA),
          blobB: Color(0xFFFFE5CA),
        );
      case _CategoryThemeType.bakery:
        return const _CategoryPalette(
          gradientColors: [
            Color(0xFFF7EDE2),
            Color(0xFFEBDBC8),
            Color(0xFFF3E6D6),
          ],
          blobA: Color(0xFFDCC3A6),
          blobB: Color(0xFFE5CEB4),
        );
      case _CategoryThemeType.snacks:
        return const _CategoryPalette(
          gradientColors: [
            Color(0xFFF5FBE0),
            Color(0xFFFFF1CE),
            Color(0xFFFFE7C4),
          ],
          blobA: Color(0xFFE9F2A8),
          blobB: Color(0xFFFFD39B),
        );
      case _CategoryThemeType.beverages:
        return const _CategoryPalette(
          gradientColors: [
            Color(0xFFE9F6FF),
            Color(0xFFD3ECFF),
            Color(0xFFE3F3FF),
          ],
          blobA: Color(0xFFB3DEFF),
          blobB: Color(0xFFC6E7FF),
        );
      case _CategoryThemeType.other:
        return const _CategoryPalette(
          gradientColors: [
            Color(0xFFF4F9F4),
            Color(0xFFE8F4E9),
            Color(0xFFF2F8F2),
          ],
          blobA: Color(0xFFCFEAD1),
          blobB: Color(0xFFDCF0DD),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeType = _resolveTheme(categoryName);
    final palette = _paletteFor(themeType);

    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: palette.gradientColors,
                  ),
                ),
                child: CustomPaint(
                  painter: _CategoryPatternPainter(
                    themeType: themeType,
                    palette: palette,
                  ),
                ),
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

class _CategoryPalette {
  final List<Color> gradientColors;
  final Color blobA;
  final Color blobB;

  const _CategoryPalette({
    required this.gradientColors,
    required this.blobA,
    required this.blobB,
  });
}

class _CategoryPatternPainter extends CustomPainter {
  final _CategoryThemeType themeType;
  final _CategoryPalette palette;

  const _CategoryPatternPainter({
    required this.themeType,
    required this.palette,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    // 1. Soft organic background blobs for visual warmth & depth
    final blobPaintA = Paint()
      ..color = palette.blobA.withOpacity(0.28)
      ..style = PaintingStyle.fill;
    final blobPaintB = Paint()
      ..color = palette.blobB.withOpacity(0.24)
      ..style = PaintingStyle.fill;

    canvas.drawCircle(
      Offset(size.width * 0.14, size.height * 0.12),
      math.min(size.width, size.height) * 0.24,
      blobPaintA,
    );
    canvas.drawCircle(
      Offset(size.width * 0.88, size.height * 0.34),
      math.min(size.width, size.height) * 0.28,
      blobPaintB,
    );
    canvas.drawCircle(
      Offset(size.width * 0.22, size.height * 0.72),
      math.min(size.width, size.height) * 0.26,
      blobPaintB,
    );
    canvas.drawCircle(
      Offset(size.width * 0.82, size.height * 0.88),
      math.min(size.width, size.height) * 0.22,
      blobPaintA,
    );

    // 2. Scattered category-specific miniature illustrations
    // Wrap all icons in a single saveLayer so each multi-part illustration
    // composites cleanly without internal overlap artifacts or per-icon layer overhead.
    canvas.saveLayer(
      Offset.zero & size,
      Paint()..color = const Color.fromRGBO(255, 255, 255, 0.38),
    );

    const double cellW = 58.0;
    const double cellH = 60.0;
    final int cols = (size.width / cellW).ceil() + 1;
    final int rows = (size.height / cellH).ceil() + 1;
    final rng = math.Random(themeType.index * 997 + 42);

    const int variantCount = 6;
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        // Stagger odd rows for natural scattered flow
        final double staggerX = (r % 2 == 1) ? cellW * 0.45 : 0.0;
        final double jx = (rng.nextDouble() - 0.5) * 20.0;
        final double jy = (rng.nextDouble() - 0.5) * 20.0;
        final double cx = c * cellW + staggerX + jx + 18;
        final double cy = r * cellH + jy + 20;

        if (cx < -20 || cx > size.width + 20 || cy < -20 || cy > size.height + 20) {
          rng.nextDouble();
          rng.nextDouble();
          continue;
        }

        final double angle = (rng.nextDouble() - 0.5) * 0.72;
        final double scale = 0.82 + rng.nextDouble() * 0.36;
        final int iconIdx = (r * 3 + c * 5 + rng.nextInt(variantCount)) % variantCount;

        canvas.save();
        canvas.translate(cx, cy);
        canvas.rotate(angle);
        canvas.scale(scale);
        _drawIllustration(canvas, themeType, iconIdx);
        canvas.restore();
      }
    }

    canvas.restore();
  }

  void _drawIllustration(Canvas canvas, _CategoryThemeType type, int index) {
    switch (type) {
      case _CategoryThemeType.vegetables:
        _drawVegetable(canvas, index);
        break;
      case _CategoryThemeType.fruits:
        _drawFruit(canvas, index);
        break;
      case _CategoryThemeType.dairy:
        _drawDairy(canvas, index);
        break;
      case _CategoryThemeType.bakery:
        _drawBakery(canvas, index);
        break;
      case _CategoryThemeType.snacks:
        _drawSnack(canvas, index);
        break;
      case _CategoryThemeType.beverages:
        _drawBeverage(canvas, index);
        break;
      case _CategoryThemeType.other:
        _drawLeaf(canvas);
        break;
    }
  }

  // ---------------------------------------------------------------------------
  // 1. VEGETABLES: Carrot, Tomato, Broccoli, Capsicum, Cucumber, Leaf
  // ---------------------------------------------------------------------------
  void _drawVegetable(Canvas canvas, int index) {
    switch (index % 6) {
      case 0: // Carrot
        final body = Path()
          ..moveTo(-5, -6)
          ..lineTo(5, -6)
          ..quadraticBezierTo(4, 3, 0, 12)
          ..quadraticBezierTo(-4, 3, -5, -6)
          ..close();
        canvas.drawPath(body, Paint()..color = const Color(0xFFFF7043));
        final leaf = Paint()
          ..color = const Color(0xFF2E7D32)
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;
        canvas.drawLine(const Offset(0, -6), const Offset(-4, -12), leaf);
        canvas.drawLine(const Offset(0, -6), const Offset(0, -13), leaf);
        canvas.drawLine(const Offset(0, -6), const Offset(4, -12), leaf);
        break;
      case 1: // Tomato
        canvas.drawCircle(const Offset(0, 1), 8.5, Paint()..color = const Color(0xFFE53935));
        canvas.drawCircle(const Offset(-2.5, -1.5), 2.0, Paint()..color = const Color(0xFFFFCDD2));
        final stem = Paint()
          ..color = const Color(0xFF2E7D32)
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(const Offset(0, -7), const Offset(-4, -9), stem);
        canvas.drawLine(const Offset(0, -7), const Offset(4, -9), stem);
        canvas.drawLine(const Offset(0, -7), const Offset(0, -11), stem);
        break;
      case 2: // Broccoli
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-2.8, 1, 5.6, 9), const Radius.circular(2.5)),
          Paint()..color = const Color(0xFF66BB6A),
        );
        final floret = Paint()..color = const Color(0xFF2E7D32);
        canvas.drawCircle(const Offset(-5, -2), 4.8, floret);
        canvas.drawCircle(const Offset(5, -2), 4.8, floret);
        canvas.drawCircle(const Offset(0, -6), 5.4, floret);
        break;
      case 3: // Capsicum (Bell Pepper)
        final pepperPaint = Paint()..color = const Color(0xFF43A047);
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-8, -5, 16, 15), const Radius.circular(6)),
          pepperPaint,
        );
        canvas.drawLine(
          const Offset(0, -5),
          const Offset(1.5, -10),
          Paint()
            ..color = const Color(0xFF1B5E20)
            ..strokeWidth = 2.2
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawLine(
          const Offset(-2, -1),
          const Offset(-2, 6),
          Paint()
            ..color = const Color(0xFFA5D6A7)
            ..strokeWidth = 1.6
            ..strokeCap = StrokeCap.round,
        );
        break;
      case 4: // Cucumber
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-4.5, -11, 9, 22), const Radius.circular(4.5)),
          Paint()..color = const Color(0xFF388E3C),
        );
        final dot = Paint()..color = const Color(0xFF1B5E20);
        canvas.drawCircle(const Offset(-1.2, -5), 0.9, dot);
        canvas.drawCircle(const Offset(1.5, 0), 0.9, dot);
        canvas.drawCircle(const Offset(-1.0, 5), 0.9, dot);
        break;
      default: // Leafy green
        _drawLeaf(canvas);
        break;
    }
  }

  void _drawLeaf(Canvas canvas) {
    final path = Path()
      ..moveTo(0, -11)
      ..quadraticBezierTo(10, -2, 0, 10)
      ..quadraticBezierTo(-10, -2, 0, -11)
      ..close();
    canvas.drawPath(path, Paint()..color = const Color(0xFF4CAF50));
    canvas.drawLine(
      const Offset(0, -8),
      const Offset(0, 11),
      Paint()
        ..color = const Color(0xFF1B5E20)
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round,
    );
  }

  // ---------------------------------------------------------------------------
  // 2. FRUITS: Apple, Banana, Grapes, Orange, Strawberry, Mango
  // ---------------------------------------------------------------------------
  void _drawFruit(Canvas canvas, int index) {
    switch (index % 6) {
      case 0: // Apple
        canvas.drawCircle(const Offset(-2.5, 1), 6.8, Paint()..color = const Color(0xFFE53935));
        canvas.drawCircle(const Offset(2.5, 1), 6.8, Paint()..color = const Color(0xFFE53935));
        canvas.drawLine(
          const Offset(0, -5),
          const Offset(1, -10),
          Paint()
            ..color = const Color(0xFF5D4037)
            ..strokeWidth = 1.8
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawOval(const Rect.fromLTWH(1, -11, 6, 3.5), Paint()..color = const Color(0xFF43A047));
        break;
      case 1: // Banana
        final path = Path()
          ..moveTo(-9, -4)
          ..quadraticBezierTo(0, 10, 10, -3)
          ..quadraticBezierTo(1, 3, -9, -4)
          ..close();
        canvas.drawPath(path, Paint()..color = const Color(0xFFFBC02D));
        break;
      case 2: // Grapes
        final gPaint = Paint()..color = const Color(0xFF8E24AA);
        for (final pos in const [
          Offset(-4.5, -3),
          Offset(0, -3),
          Offset(4.5, -3),
          Offset(-2.3, 1.5),
          Offset(2.3, 1.5),
          Offset(0, 6),
        ]) {
          canvas.drawCircle(pos, 3.0, gPaint);
        }
        canvas.drawLine(
          const Offset(0, -5),
          const Offset(0, -10),
          Paint()
            ..color = const Color(0xFF2E7D32)
            ..strokeWidth = 1.8,
        );
        break;
      case 3: // Orange
        canvas.drawCircle(const Offset(0, 1), 8.5, Paint()..color = const Color(0xFFFB8C00));
        canvas.drawOval(const Rect.fromLTWH(0, -10.5, 6.5, 3.5), Paint()..color = const Color(0xFF43A047));
        canvas.drawCircle(const Offset(-3, -2), 1.6, Paint()..color = const Color(0xFFFFE0B2));
        break;
      case 4: // Strawberry
        final berry = Path()
          ..moveTo(-7, -4)
          ..quadraticBezierTo(0, -7, 7, -4)
          ..quadraticBezierTo(6, 6, 0, 11)
          ..quadraticBezierTo(-6, 6, -7, -4)
          ..close();
        canvas.drawPath(berry, Paint()..color = const Color(0xFFD81B60));
        canvas.drawOval(const Rect.fromLTWH(-5, -8, 10, 4), Paint()..color = const Color(0xFF43A047));
        final seed = Paint()..color = const Color(0xFFFFF59D);
        canvas.drawCircle(const Offset(-2.5, 0), 0.8, seed);
        canvas.drawCircle(const Offset(2.5, 0), 0.8, seed);
        canvas.drawCircle(const Offset(0, 4), 0.8, seed);
        break;
      default: // Mango
        final mango = Path()
          ..moveTo(-2, -9)
          ..quadraticBezierTo(9, -8, 8, 2)
          ..quadraticBezierTo(5, 11, -4, 9)
          ..quadraticBezierTo(-9, 3, -2, -9)
          ..close();
        canvas.drawPath(mango, Paint()..color = const Color(0xFFFFB300));
        canvas.drawOval(const Rect.fromLTWH(-1, -12, 6, 3), Paint()..color = const Color(0xFF43A047));
        break;
    }
  }

  // ---------------------------------------------------------------------------
  // 3. DAIRY: Milk Bottle, Cheese Wedge, Butter, Yogurt Cup, Milk Carton
  // ---------------------------------------------------------------------------
  void _drawDairy(Canvas canvas, int index) {
    switch (index % 5) {
      case 0: // Milk bottle
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-5.5, -3, 11, 14), const Radius.circular(3.5)),
          Paint()..color = Colors.white,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-3, -10, 6, 8), const Radius.circular(2)),
          Paint()..color = Colors.white,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-3.5, -11.5, 7, 2.5), const Radius.circular(1)),
          Paint()..color = const Color(0xFF42A5F5),
        );
        canvas.drawRect(const Rect.fromLTWH(-5.5, 2, 11, 4), Paint()..color = const Color(0xFF90CAF9));
        break;
      case 1: // Cheese wedge
        final cheese = Path()
          ..moveTo(-9, 6)
          ..lineTo(9, 6)
          ..lineTo(4, -7)
          ..close();
        canvas.drawPath(cheese, Paint()..color = const Color(0xFFFFCA28));
        final hole = Paint()..color = const Color(0xFFF57F17);
        canvas.drawCircle(const Offset(-1, 2.5), 1.6, hole);
        canvas.drawCircle(const Offset(3.5, 3), 1.2, hole);
        canvas.drawCircle(const Offset(2.5, -1.5), 1.1, hole);
        break;
      case 2: // Butter block
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-10, -2, 20, 7), const Radius.circular(2)),
          Paint()..color = const Color(0xFFFFF9C4),
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-7, -7, 14, 6), const Radius.circular(2)),
          Paint()..color = const Color(0xFFFFD54F),
        );
        break;
      case 3: // Yogurt cup
        final cup = Path()
          ..moveTo(-7.5, -4)
          ..lineTo(7.5, -4)
          ..lineTo(5.5, 9)
          ..lineTo(-5.5, 9)
          ..close();
        canvas.drawPath(cup, Paint()..color = Colors.white);
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-8.5, -7, 17, 3.5), const Radius.circular(1.5)),
          Paint()..color = const Color(0xFFFF8A65),
        );
        canvas.drawRect(const Rect.fromLTWH(-6, 1, 12, 3), Paint()..color = const Color(0xFFFFCCBC));
        break;
      default: // Milk carton
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-6, -4, 12, 14), const Radius.circular(1.5)),
          Paint()..color = Colors.white,
        );
        final top = Path()
          ..moveTo(-6, -4)
          ..lineTo(0, -10)
          ..lineTo(6, -4)
          ..close();
        canvas.drawPath(top, Paint()..color = const Color(0xFF64B5F6));
        canvas.drawCircle(const Offset(0, 3), 2.5, Paint()..color = const Color(0xFF90CAF9));
        break;
    }
  }

  // ---------------------------------------------------------------------------
  // 4. BAKERY: Bread, Croissant, Cupcake, Muffin, Cookie
  // ---------------------------------------------------------------------------
  void _drawBakery(Canvas canvas, int index) {
    switch (index % 5) {
      case 0: // Bread loaf
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-9, -4, 18, 12), const Radius.circular(6)),
          Paint()..color = const Color(0xFFD7A86E),
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-9, -6, 18, 6), const Radius.circular(5)),
          Paint()..color = const Color(0xFFA66E38),
        );
        final slash = Paint()
          ..color = const Color(0xFFF3D5B5)
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(const Offset(-4, -4), const Offset(-2, -1), slash);
        canvas.drawLine(const Offset(0, -4), const Offset(2, -1), slash);
        canvas.drawLine(const Offset(4, -4), const Offset(6, -1), slash);
        break;
      case 1: // Croissant
        final body = Path()
          ..moveTo(-10, 3)
          ..quadraticBezierTo(0, -9, 10, 3)
          ..quadraticBezierTo(0, 0, -10, 3)
          ..close();
        canvas.drawPath(body, Paint()..color = const Color(0xFFD49B54));
        canvas.drawOval(const Rect.fromLTWH(-5, -4.5, 10, 5.5), Paint()..color = const Color(0xFFB87A3D));
        break;
      case 2: // Cupcake
        final liner = Path()
          ..moveTo(-7, 0)
          ..lineTo(7, 0)
          ..lineTo(5, 9)
          ..lineTo(-5, 9)
          ..close();
        canvas.drawPath(liner, Paint()..color = const Color(0xFF8D6E63));
        canvas.drawOval(const Rect.fromLTWH(-8, -6, 16, 7), Paint()..color = const Color(0xFFF48FB1));
        canvas.drawCircle(const Offset(0, -7.5), 2.0, Paint()..color = const Color(0xFFD81B60));
        break;
      case 3: // Muffin
        final cup = Path()
          ..moveTo(-6.5, 1)
          ..lineTo(6.5, 1)
          ..lineTo(4.8, 9)
          ..lineTo(-4.8, 9)
          ..close();
        canvas.drawPath(cup, Paint()..color = const Color(0xFFBCAAA4));
        canvas.drawOval(const Rect.fromLTWH(-8, -7, 16, 10), Paint()..color = const Color(0xFFA16B47));
        final chip = Paint()..color = const Color(0xFF4E342E);
        canvas.drawCircle(const Offset(-2.5, -3), 1.2, chip);
        canvas.drawCircle(const Offset(2.5, -2), 1.2, chip);
        canvas.drawCircle(const Offset(0, -4.5), 1.1, chip);
        break;
      default: // Cookie
        canvas.drawCircle(Offset.zero, 8.5, Paint()..color = const Color(0xFFD7A86E));
        final chip = Paint()..color = const Color(0xFF5D4037);
        canvas.drawCircle(const Offset(-3, -2.5), 1.4, chip);
        canvas.drawCircle(const Offset(3, -1.5), 1.4, chip);
        canvas.drawCircle(const Offset(-1.5, 3.5), 1.4, chip);
        canvas.drawCircle(const Offset(3, 3), 1.1, chip);
        break;
    }
  }

  // ---------------------------------------------------------------------------
  // 5. SNACKS: Chips, Popcorn, Biscuits, Cookies, Crackers
  // ---------------------------------------------------------------------------
  void _drawSnack(Canvas canvas, int index) {
    switch (index % 5) {
      case 0: // Chips (wavy crisps)
        canvas.drawOval(const Rect.fromLTWH(-8, -5, 16, 10), Paint()..color = const Color(0xFFFFCA28));
        canvas.drawOval(const Rect.fromLTWH(-5, -2, 10, 4), Paint()..color = const Color(0xFFF57C00));
        break;
      case 1: // Popcorn bucket
        final bucket = Path()
          ..moveTo(-7, -2)
          ..lineTo(7, -2)
          ..lineTo(5, 10)
          ..lineTo(-5, 10)
          ..close();
        canvas.drawPath(bucket, Paint()..color = const Color(0xFFEF5350));
        canvas.drawRect(const Rect.fromLTWH(-2, -2, 4, 12), Paint()..color = Colors.white);
        final pop = Paint()..color = const Color(0xFFFFF59D);
        canvas.drawCircle(const Offset(-4, -4), 3.2, pop);
        canvas.drawCircle(const Offset(0, -5.5), 3.5, pop);
        canvas.drawCircle(const Offset(4, -4), 3.2, pop);
        break;
      case 2: // Biscuit
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-9, -6, 18, 12), const Radius.circular(3)),
          Paint()..color = const Color(0xFFE6A756),
        );
        final hole = Paint()..color = const Color(0xFFA66E2E);
        canvas.drawCircle(const Offset(-4, -2), 0.9, hole);
        canvas.drawCircle(const Offset(0, -2), 0.9, hole);
        canvas.drawCircle(const Offset(4, -2), 0.9, hole);
        canvas.drawCircle(const Offset(-4, 2), 0.9, hole);
        canvas.drawCircle(const Offset(0, 2), 0.9, hole);
        canvas.drawCircle(const Offset(4, 2), 0.9, hole);
        break;
      case 3: // Cookie
        canvas.drawCircle(Offset.zero, 8, Paint()..color = const Color(0xFFD79B4E));
        final chip = Paint()..color = const Color(0xFF4E342E);
        canvas.drawCircle(const Offset(-3, -2), 1.4, chip);
        canvas.drawCircle(const Offset(2.5, -2.5), 1.3, chip);
        canvas.drawCircle(const Offset(0, 3), 1.4, chip);
        break;
      default: // Cracker
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-7.5, -7.5, 15, 15), const Radius.circular(2.5)),
          Paint()..color = const Color(0xFFAED581),
        );
        final dot = Paint()..color = const Color(0xFF558B2F);
        canvas.drawCircle(const Offset(-2.5, -2.5), 1.0, dot);
        canvas.drawCircle(const Offset(2.5, -2.5), 1.0, dot);
        canvas.drawCircle(const Offset(-2.5, 2.5), 1.0, dot);
        canvas.drawCircle(const Offset(2.5, 2.5), 1.0, dot);
        break;
    }
  }

  // ---------------------------------------------------------------------------
  // 6. BEVERAGES: Juice Bottle, Water Bottle, Soft Drink Bottle, Drink Carton
  // ---------------------------------------------------------------------------
  void _drawBeverage(Canvas canvas, int index) {
    switch (index % 4) {
      case 0: // Juice bottle
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-5.5, -4, 11, 15), const Radius.circular(3.5)),
          Paint()..color = const Color(0xFFFFA726),
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-2.5, -9.5, 5, 6), const Radius.circular(1.5)),
          Paint()..color = const Color(0xFFFFCC80),
        );
        canvas.drawRect(const Rect.fromLTWH(-3, -11, 6, 2.5), Paint()..color = const Color(0xFFE65100));
        canvas.drawRect(const Rect.fromLTWH(-5.5, 1, 11, 4.5), Paint()..color = Colors.white);
        break;
      case 1: // Water bottle
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-5, -4, 10, 15), const Radius.circular(3.5)),
          Paint()..color = const Color(0xFF81D4FA),
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-2.5, -9, 5, 6), const Radius.circular(1.5)),
          Paint()..color = const Color(0xFFB3E5FC),
        );
        canvas.drawRect(const Rect.fromLTWH(-3, -11, 6, 2.5), Paint()..color = const Color(0xFF0288D1));
        canvas.drawRect(const Rect.fromLTWH(-5, 1, 10, 4), Paint()..color = const Color(0xFF039BE5));
        break;
      case 2: // Soft drink bottle
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-5, -3, 10, 14), const Radius.circular(4)),
          Paint()..color = const Color(0xFF29B6F6),
        );
        canvas.drawRect(const Rect.fromLTWH(-2.2, -9.5, 4.4, 7), Paint()..color = const Color(0xFF29B6F6));
        canvas.drawRect(const Rect.fromLTWH(-2.8, -11, 5.6, 2.2), Paint()..color = const Color(0xFFE53935));
        canvas.drawRect(const Rect.fromLTWH(-5, 1.5, 10, 3.5), Paint()..color = const Color(0xFFE53935));
        break;
      default: // Drink carton with straw
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(-6.5, -4, 13, 14), const Radius.circular(2)),
          Paint()..color = const Color(0xFF4FC3F7),
        );
        canvas.drawRect(const Rect.fromLTWH(-6.5, 1, 13, 4), Paint()..color = const Color(0xFFFFEE58));
        final straw = Paint()
          ..color = const Color(0xFFEC407A)
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;
        canvas.drawLine(const Offset(2, -4), const Offset(2, -9.5), straw);
        canvas.drawLine(const Offset(2, -9.5), const Offset(6, -11), straw);
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _CategoryPatternPainter oldDelegate) {
    return oldDelegate.themeType != themeType;
  }
}
