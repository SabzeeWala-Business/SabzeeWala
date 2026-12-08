import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../constants/colors.dart';
import '../models/models.dart';
import '../providers/app_state.dart';
import '../services/supabase_service.dart';
import '../utils/smooth_route.dart';
import '../widgets/cart_fly_overlay.dart';
import '../widgets/product_image.dart';
import '../widgets/quantity_selector_sheet.dart';
import 'cart_screen.dart';

class ProductDetailScreen extends StatefulWidget {
  final Product product;

  const ProductDetailScreen({super.key, required this.product});

  @override
  State<ProductDetailScreen> createState() => _ProductDetailScreenState();
}

class _ProductDetailScreenState extends State<ProductDetailScreen> {
  final GlobalKey _cartTargetKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    CartFlyOverlay.registerTarget(_cartTargetKey);
    SupabaseService().updateUserActivity('details', searchQuery: widget.product.name);
  }

  @override
  void dispose() {
    CartFlyOverlay.unregisterTarget(_cartTargetKey);
    super.dispose();
  }

  static List<Color> _stageGradientForCategory(String category) {
    final c = category.toLowerCase();
    if (c.contains('veg')) {
      return const [Color(0xFFEAF8EC), Color(0xFFF6FCF7)];
    } else if (c.contains('fruit')) {
      return const [Color(0xFFFFEFE3), Color(0xFFFFF8F2)];
    } else if (c.contains('dairy') || c.contains('milk')) {
      return const [Color(0xFFFFF4E6), Color(0xFFFFFBF5)];
    } else if (c.contains('bakery')) {
      return const [Color(0xFFF6ECE1), Color(0xFFFCF8F3)];
    } else if (c.contains('snack')) {
      return const [Color(0xFFF7FAE2), Color(0xFFFFF8EB)];
    } else if (c.contains('beverag') || c.contains('drink')) {
      return const [Color(0xFFE6F4FF), Color(0xFFF5FAFF)];
    }
    return const [Color(0xFFEBF7ED), Color(0xFFF8FCF9)];
  }

  @override
  Widget build(BuildContext context) {
    final appState = context.read<AppState>();
    final viewState = context.select<AppState, (String, int, bool, bool, int)>(
      (s) {
        final p = s.findProductById(widget.product.id) ?? widget.product;
        final unit = s.getProductSelectedUnit(p);
        return (
          unit,
          s.getProductQuantity(p.id, selectedUnit: unit),
          s.isProductInStock(p.id, selectedUnit: unit),
          s.isFavorite(p.id),
          s.cartCount,
        );
      },
    );

    final product = appState.findProductById(widget.product.id) ?? widget.product;
    final String activeUnit = viewState.$1;
    final int cartQty = viewState.$2;
    final bool inStock = viewState.$3;
    final bool isFav = viewState.$4;
    final int totalCartCount = viewState.$5;

    final prices = appState.getProductPriceForUnit(product, activeUnit);
    final double activePrice = prices['price'] ?? product.price;
    final double activeOriginalPrice = prices['originalPrice'] ?? product.originalPrice;

    int discountPercent = 0;
    if (activeOriginalPrice > 0 && activePrice < activeOriginalPrice) {
      discountPercent =
          (((activeOriginalPrice - activePrice) / activeOriginalPrice) * 100).round();
    }

    final List<String> unitOptions = appState.getProductUnitOptions(product);

    return Scaffold(
      backgroundColor: const Color(0xFFF7F8FA),
      body: SafeArea(
        child: Column(
          children: [
            _buildTopBar(context, appState, product, activePrice, activeUnit, isFav, totalCartCount),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final bool isWide = constraints.maxWidth >= 760;
                  if (isWide) {
                    return Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1120),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                flex: 5,
                                child: SingleChildScrollView(
                                  physics: const BouncingScrollPhysics(),
                                  child: _buildImageStage(
                                    product: product,
                                    inStock: inStock,
                                    discountPercent: discountPercent,
                                    height: 380,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 24),
                              Expanded(
                                flex: 6,
                                child: SingleChildScrollView(
                                  physics: const BouncingScrollPhysics(),
                                  child: _buildDetailsColumn(
                                    context: context,
                                    appState: appState,
                                    product: product,
                                    activeUnit: activeUnit,
                                    activePrice: activePrice,
                                    activeOriginalPrice: activeOriginalPrice,
                                    discountPercent: discountPercent,
                                    cartQty: cartQty,
                                    inStock: inStock,
                                    unitOptions: unitOptions,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }

                  return SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(14, 6, 14, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildImageStage(
                          product: product,
                          inStock: inStock,
                          discountPercent: discountPercent,
                          height: 270,
                        ),
                        const SizedBox(height: 14),
                        _buildDetailsColumn(
                          context: context,
                          appState: appState,
                          product: product,
                          activeUnit: activeUnit,
                          activePrice: activePrice,
                          activeOriginalPrice: activeOriginalPrice,
                          discountPercent: discountPercent,
                          cartQty: cartQty,
                          inStock: inStock,
                          unitOptions: unitOptions,
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            _buildBottomActionBar(
              context: context,
              appState: appState,
              product: product,
              activeUnit: activeUnit,
              activePrice: activePrice,
              activeOriginalPrice: activeOriginalPrice,
              cartQty: cartQty,
              inStock: inStock,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(
    BuildContext context,
    AppState appState,
    Product product,
    double activePrice,
    String activeUnit,
    bool isFav,
    int totalCartCount,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      color: const Color(0xFFF7F8FA),
      child: Row(
        children: [
          _CircleIconBtn(
            icon: Icons.arrow_back_ios_new_rounded,
            size: 18,
            onTap: () => Navigator.pop(context),
          ),
          const Spacer(),
          _CircleIconBtn(
            icon: isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            iconColor: isFav ? const Color(0xFFE53935) : AppColors.textDark,
            onTap: () => appState.toggleFavorite(product.id),
          ),
          const SizedBox(width: 8),
          _CircleIconBtn(
            icon: Icons.share_rounded,
            onTap: () => _showShareSheet(context, product, activePrice, activeUnit),
          ),
          const SizedBox(width: 8),
          Stack(
            key: _cartTargetKey,
            clipBehavior: Clip.none,
            children: [
              _CircleIconBtn(
                icon: Icons.shopping_cart_outlined,
                onTap: () {
                  Navigator.push(
                    context,
                    smoothRoute(const CartScreen(showBackButton: true)),
                  );
                },
              ),
              if (totalCartCount > 0)
                Positioned(
                  right: -2,
                  top: -2,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0C831F),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.white, width: 1.5),
                      ),
                      constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                      child: Text(
                        '$totalCartCount',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildImageStage({
    required Product product,
    required bool inStock,
    required int discountPercent,
    required double height,
  }) {
    final gradientColors = _stageGradientForCategory(product.category);

    return RepaintBoundary(
      child: Container(
        height: height,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: gradientColors,
          ),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.white, width: 2),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.05),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Stack(
          children: [
            // Soft radial accent behind product
            Positioned.fill(
              child: Center(
                child: Container(
                  width: height * 0.72,
                  height: height * 0.72,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withOpacity(0.65),
                  ),
                ),
              ),
            ),

            // Prominent Product Image
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Hero(
                  tag: 'product_image_${product.id}',
                  child: ProductImage(
                    imageUrl: product.imageUrl,
                    fit: BoxFit.contain,
                    width: height * 0.78,
                    height: height * 0.78,
                  ),
                ),
              ),
            ),

            // Top-left Badges (Organic + Discount)
            Positioned(
              top: 14,
              left: 14,
              child: Row(
                children: [
                  if (discountPercent > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0C831F),
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF0C831F).withOpacity(0.25),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Text(
                        '$discountPercent% OFF',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.3,
                        ),
                      ),
                    ),
                  if (discountPercent > 0 && product.isOrganic) const SizedBox(width: 6),
                  if (product.isOrganic)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0xFFA5D6A7)),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.eco_rounded, size: 13, color: Color(0xFF0C831F)),
                          SizedBox(width: 4),
                          Text(
                            'Organic',
                            style: TextStyle(
                              color: Color(0xFF1B5E20),
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),

            // Bottom-left 14 mins fast delivery chip
            Positioned(
              bottom: 14,
              left: 14,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.95),
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.06),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.bolt_rounded, size: 14, color: Color(0xFF0C831F)),
                    SizedBox(width: 3),
                    Text(
                      '14 MINS',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w900,
                        color: AppColors.textDark,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Out of Stock overlay
            if (!inStock)
              Positioned.fill(
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.65),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Text(
                        'CURRENTLY OUT OF STOCK',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildDetailsColumn({
    required BuildContext context,
    required AppState appState,
    required Product product,
    required String activeUnit,
    required double activePrice,
    required double activeOriginalPrice,
    required int discountPercent,
    required int cartQty,
    required bool inStock,
    required List<String> unitOptions,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Main Info & Price Card
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.grey.shade200),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.03),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Category + Rating Row
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  if (product.category.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F8E9),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        product.category.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0C831F),
                          letterSpacing: 0.6,
                        ),
                      ),
                    )
                  else
                    const SizedBox.shrink(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF8E1),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFFFE082)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.star_rounded, color: Color(0xFFFFA000), size: 15),
                        const SizedBox(width: 3),
                        Text(
                          '${product.rating}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 12,
                            color: AppColors.textDark,
                          ),
                        ),
                        Text(
                          ' (${product.ratingCount})',
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.grey.shade600,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // Product Name
              Text(
                product.name,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textDark,
                  letterSpacing: -0.3,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 14),

              // Price Row (Wrap prevents overflow on narrow mobile screens when cartQty > 1)
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 6,
                children: [
                  Text(
                    '₹${activePrice.toStringAsFixed(0)}',
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w900,
                      color: AppColors.textDark,
                      height: 1.0,
                    ),
                  ),
                  if (activeOriginalPrice > activePrice)
                    Text(
                      'MRP ₹${activeOriginalPrice.toStringAsFixed(0)}',
                      style: TextStyle(
                        fontSize: 13.5,
                        decoration: TextDecoration.lineThrough,
                        color: Colors.grey.shade500,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  if (discountPercent > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFF256FEF).withOpacity(0.1),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '$discountPercent% OFF',
                        style: const TextStyle(
                          color: Color(0xFF1A56DB),
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  if (cartQty > 1)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE8F5E9),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '$cartQty × ₹${activePrice.toStringAsFixed(0)} = ₹${(activePrice * cartQty).toStringAsFixed(0)}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0C831F),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Inclusive of all taxes • Pack: $activeUnit',
                style: TextStyle(
                  fontSize: 11.5,
                  color: Colors.grey.shade600,
                  fontWeight: FontWeight.w500,
                ),
              ),

              const SizedBox(height: 16),
              Divider(height: 1, color: Colors.grey.shade100),
              const SizedBox(height: 14),

              // Blinkit-Style Pack / Unit Selector Cards
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Select Unit',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textDark,
                    ),
                  ),
                  Text(
                    inStock ? 'In Stock' : 'Out of Stock',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: inStock ? const Color(0xFF0C831F) : const Color(0xFFD32F2F),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _buildPackSizeSelector(appState, product, activeUnit, unitOptions),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Blinkit-style 3-badge Trust & Freshness Strip
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.grey.shade200),
          ),
          child: const Row(
            children: [
              Expanded(
                child: _TrustBadge(
                  icon: Icons.verified_rounded,
                  iconColor: Color(0xFF0C831F),
                  bgColor: Color(0xFFEAF8EC),
                  label: 'Farm Fresh\nQuality',
                ),
              ),
              Expanded(
                child: _TrustBadge(
                  icon: Icons.bolt_rounded,
                  iconColor: Color(0xFFF57C00),
                  bgColor: Color(0xFFFFF3E0),
                  label: '14-Min\nDelivery',
                ),
              ),
              Expanded(
                child: _TrustBadge(
                  icon: Icons.currency_rupee_rounded,
                  iconColor: Color(0xFF1976D2),
                  bgColor: Color(0xFFE3F2FD),
                  label: 'Best Daily\nPrices',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Product Details / Description Card
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.grey.shade200),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.info_outline_rounded, size: 18, color: Color(0xFF0C831F)),
                  SizedBox(width: 8),
                  Text(
                    'Product Details',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textDark,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                product.description.isNotEmpty
                    ? product.description
                    : 'Freshly sourced and carefully packed to preserve natural taste and nutrition.',
                style: TextStyle(
                  fontSize: 13.5,
                  color: Colors.grey.shade700,
                  height: 1.55,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPackSizeSelector(
    AppState appState,
    Product product,
    String activeUnit,
    List<String> unitOptions,
  ) {
    if (unitOptions.length <= 1) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFFF1FAF2),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFF0C831F), width: 1.5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.inventory_2_outlined, size: 16, color: Color(0xFF0C831F)),
            const SizedBox(width: 8),
            Text(
              activeUnit,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.textDark,
              ),
            ),
          ],
        ),
      );
    }

    return SizedBox(
      height: 76,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: unitOptions.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          final unit = unitOptions[index];
          final bool isSelected =
              AppState.normalizeUnit(unit).toLowerCase() ==
              AppState.normalizeUnit(activeUnit).toLowerCase();
          final prices = appState.getProductPriceForUnit(product, unit);
          final double vPrice = prices['price'] ?? product.price;
          final double vMrp = prices['originalPrice'] ?? product.originalPrice;
          final bool vInStock = appState.isProductInStock(product.id, selectedUnit: unit);
          final int vDiscount = (vMrp > 0 && vPrice < vMrp)
              ? (((vMrp - vPrice) / vMrp) * 100).round()
              : 0;

          return Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => appState.setProductSelectedUnit(product.id, unit),
              borderRadius: BorderRadius.circular(14),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOut,
                constraints: const BoxConstraints(minWidth: 98),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: !vInStock
                      ? Colors.grey.shade100
                      : (isSelected ? const Color(0xFFF1FAF2) : Colors.white),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: !vInStock
                        ? Colors.grey.shade300
                        : (isSelected ? const Color(0xFF0C831F) : Colors.grey.shade300),
                    width: isSelected ? 1.8 : 1.0,
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          unit,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: !vInStock ? Colors.grey.shade500 : AppColors.textDark,
                          ),
                        ),
                        if (vDiscount > 0 && vInStock) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0C831F),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '$vDiscount% OFF',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 8.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 5),
                    if (!vInStock)
                      Text(
                        'Sold out',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Colors.grey.shade500,
                        ),
                      )
                    else
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '₹${vPrice.toStringAsFixed(0)}',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w900,
                              color: isSelected ? const Color(0xFF0C831F) : AppColors.textDark,
                            ),
                          ),
                          if (vMrp > vPrice) ...[
                            const SizedBox(width: 5),
                            Text(
                              '₹${vMrp.toStringAsFixed(0)}',
                              style: TextStyle(
                                fontSize: 11,
                                decoration: TextDecoration.lineThrough,
                                color: Colors.grey.shade500,
                              ),
                            ),
                          ],
                        ],
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildBottomActionBar({
    required BuildContext context,
    required AppState appState,
    required Product product,
    required String activeUnit,
    required double activePrice,
    required double activeOriginalPrice,
    required int cartQty,
    required bool inStock,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Colors.grey.shade200)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.06),
            blurRadius: 12,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: !inStock
              ? Container(
                  height: 50,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade200,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    'CURRENTLY OUT OF STOCK',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: Colors.grey.shade600,
                      letterSpacing: 0.5,
                    ),
                  ),
                )
              : Row(
                  children: [
                    if (cartQty == 0) ...[
                      // Compact unit + price readout
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 116),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              activeUnit,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.grey.shade600,
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '₹${activePrice.toStringAsFixed(0)}',
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w900,
                                    color: AppColors.textDark,
                                  ),
                                ),
                                if (activeOriginalPrice > activePrice) ...[
                                  const SizedBox(width: 5),
                                  Text(
                                    '₹${activeOriginalPrice.toStringAsFixed(0)}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      decoration: TextDecoration.lineThrough,
                                      color: Colors.grey.shade500,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Builder(
                          builder: (btnCtx) => ElevatedButton.icon(
                            onPressed: () {
                              final added = appState.addToCart(
                                product,
                                selectedUnit: activeUnit,
                                price: activePrice,
                                originalPrice: activeOriginalPrice,
                              );
                              if (added) {
                                CartFlyOverlay.fly(btnCtx, imageUrl: product.imageUrl);
                              }
                            },
                            icon: const Icon(Icons.shopping_bag_outlined, size: 19),
                            label: Text(
                              'Add to Cart • ₹${activePrice.toStringAsFixed(0)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF0C831F),
                              foregroundColor: Colors.white,
                              minimumSize: const Size.fromHeight(50),
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ] else ...[
                      // Compact Blinkit-style green quantity pill (- | qty v | +)
                      Container(
                        height: 50,
                        decoration: BoxDecoration(
                          color: const Color(0xFF0C831F),
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF0C831F).withOpacity(0.25),
                              blurRadius: 8,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Material(
                              color: Colors.transparent,
                              child: InkWell(
                                borderRadius: const BorderRadius.only(
                                  topLeft: Radius.circular(14),
                                  bottomLeft: Radius.circular(14),
                                ),
                                onTap: () => appState.removeFromCart(
                                  product,
                                  selectedUnit: activeUnit,
                                ),
                                child: const SizedBox(
                                  width: 44,
                                  height: 50,
                                  child: Icon(Icons.remove_rounded, color: Colors.white, size: 20),
                                ),
                              ),
                            ),
                            Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: () => showProductQuantitySelector(
                                  context,
                                  appState,
                                  product,
                                  cartQty,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      AnimatedSwitcher(
                                        duration: const Duration(milliseconds: 140),
                                        child: Text(
                                          '$cartQty',
                                          key: ValueKey<int>(cartQty),
                                          style: const TextStyle(
                                            fontSize: 17,
                                            fontWeight: FontWeight.w900,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 2),
                                      const Icon(
                                        Icons.keyboard_arrow_down_rounded,
                                        color: Colors.white,
                                        size: 18,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            Builder(
                              builder: (btnCtx) => Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  borderRadius: const BorderRadius.only(
                                    topRight: Radius.circular(14),
                                    bottomRight: Radius.circular(14),
                                  ),
                                  onTap: () {
                                    final added = appState.addToCart(
                                      product,
                                      selectedUnit: activeUnit,
                                      price: activePrice,
                                      originalPrice: activeOriginalPrice,
                                    );
                                    if (added) {
                                      CartFlyOverlay.fly(btnCtx, imageUrl: product.imageUrl);
                                    }
                                  },
                                  child: const SizedBox(
                                    width: 44,
                                    height: 50,
                                    child: Icon(Icons.add_rounded, color: Colors.white, size: 20),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: () {
                            Navigator.push(
                              context,
                              smoothRoute(const CartScreen(showBackButton: true)),
                            );
                          },
                          icon: const Icon(Icons.shopping_cart_checkout_rounded, size: 19),
                          label: Text(
                            'Go to Cart • ₹${(activePrice * cartQty).toStringAsFixed(0)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF142A18),
                            foregroundColor: Colors.white,
                            minimumSize: const Size.fromHeight(50),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
        ),
      ),
    );
  }

  void _showShareSheet(BuildContext context, Product product, double price, String unit) {
    final String shareText =
        "Check out fresh ${product.name} ($unit) on SabzeeWala for only ₹${price.toStringAsFixed(0)}! Order now: https://sabzeewala.com/p/${product.id}";
    final String encodedText = Uri.encodeComponent(shareText);

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(24),
              topRight: Radius.circular(24),
            ),
          ),
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    "Share Product",
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textDark,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                "${product.name} - ₹${price.toStringAsFixed(0)} ($unit)",
                style: const TextStyle(fontSize: 13, color: AppColors.textLight),
              ),
              const SizedBox(height: 20),
              ElevatedButton.icon(
                icon: const Icon(Icons.share_rounded, size: 18),
                label: const Text("Share on WhatsApp"),
                onPressed: () async {
                  Navigator.pop(ctx);
                  final Uri waUrl = Uri.parse("https://wa.me/?text=$encodedText");
                  try {
                    await launchUrl(waUrl, mode: LaunchMode.externalApplication);
                  } catch (_) {
                    final Uri waWeb = Uri.parse("https://api.whatsapp.com/send?text=$encodedText");
                    try {
                      await launchUrl(waWeb, mode: LaunchMode.externalApplication);
                    } catch (_) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text("Could not launch WhatsApp.")),
                        );
                      }
                    }
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF25D366),
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 12),
              ElevatedButton.icon(
                icon: const Icon(Icons.message_outlined, size: 18),
                label: const Text("Share via SMS"),
                onPressed: () async {
                  Navigator.pop(ctx);
                  final Uri smsUrl = Uri.parse("sms:?body=$encodedText");
                  try {
                    await launchUrl(smsUrl);
                  } catch (_) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text("Could not launch SMS app.")),
                      );
                    }
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2196F3),
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.copy_rounded, size: 18, color: AppColors.primary),
                label: const Text("Copy Product Details", style: TextStyle(color: AppColors.primary)),
                onPressed: () {
                  Navigator.pop(ctx);
                  Clipboard.setData(ClipboardData(text: shareText));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text("Product details copied to clipboard!"),
                      backgroundColor: AppColors.primary,
                    ),
                  );
                },
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: AppColors.primary),
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _CircleIconBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final Color iconColor;
  final double size;

  const _CircleIconBtn({
    required this.icon,
    required this.onTap,
    this.iconColor = AppColors.textDark,
    this.size = 20,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: const CircleBorder(),
      elevation: 0,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: Colors.grey.shade200),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.04),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Icon(icon, color: iconColor, size: size),
        ),
      ),
    );
  }
}

class _TrustBadge extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color bgColor;
  final String label;

  const _TrustBadge({
    required this.icon,
    required this.iconColor,
    required this.bgColor,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: bgColor,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, color: iconColor, size: 20),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: AppColors.textDark,
            height: 1.25,
          ),
        ),
      ],
    );
  }
}
