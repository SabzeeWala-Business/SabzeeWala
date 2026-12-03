import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:SabzeeWala/models/models.dart';
import 'package:SabzeeWala/providers/app_state.dart';
import 'package:SabzeeWala/screens/cart_screen.dart';
import 'package:SabzeeWala/screens/category_screen.dart';
import 'package:SabzeeWala/screens/checkout_screen.dart';
import 'package:SabzeeWala/screens/favorites_screen.dart';
import 'package:SabzeeWala/screens/home_screen.dart';
import 'package:SabzeeWala/screens/product_detail_screen.dart';
import 'package:SabzeeWala/screens/product_list_screen.dart';
import 'package:SabzeeWala/screens/search_screen.dart';
import 'package:SabzeeWala/widgets/invoice_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (MethodCall methodCall) async {
        return Directory.systemTemp.path;
      },
    );
    FlutterError.demangleStackTrace = (StackTrace stack) => stack;
    final originalOnError = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      final msg = details.exceptionAsString();
      if (msg.contains('HttpException') ||
          msg.contains('statusCode: 400') ||
          msg.contains('CachedNetworkImage') ||
          msg.contains('Invalid image data')) {
        return;
      }
      originalOnError?.call(details);
    };
  });

  late AppState appState;
  late Product onionKg;
  late Product chiliGram;
  late Product papayaPiece;
  late Product pavPack;
  late Product waterBottle;
  late Product outOfStockProd;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    appState = AppState();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    appState.products.clear();
    appState.coupons.clear();

    onionKg = Product(
      id: 'veg_onion_1kg',
      productId: 'veg_onion',
      name: 'Onion (Pyaz)',
      unit: '1 kg',
      price: 39,
      originalPrice: 45,
      imageUrl: '',
      rating: 4.5,
      ratingCount: 50,
      category: 'Vegetables',
      description: 'Fresh onions',
      stock: 20,
      variants: const [
        ProductVariantOption(id: 'veg_onion_1kg', unit: '1 kg', price: 39, originalPrice: 45, stock: 20),
        ProductVariantOption(id: 'veg_onion_2kg', unit: '2 kg', price: 75, originalPrice: 85, stock: 10),
        ProductVariantOption(id: 'veg_onion_5kg', unit: '5 kg', price: 179, originalPrice: 200, stock: 2),
      ],
    );

    chiliGram = Product(
      id: 'veg_chili_100g',
      productId: 'veg_chili',
      name: 'Green Chili',
      unit: '100 g',
      price: 15,
      originalPrice: 20,
      imageUrl: '',
      rating: 4.5,
      ratingCount: 50,
      category: 'Vegetables',
      description: 'Fresh green chili',
      stock: 30,
      variants: const [
        ProductVariantOption(id: 'veg_chili_100g', unit: '100 g', price: 15, originalPrice: 20, stock: 30),
        ProductVariantOption(id: 'veg_chili_250g', unit: '250 g', price: 32, originalPrice: 40, stock: 0),
      ],
    );

    papayaPiece = Product(
      id: 'fr_papaya_1pcs',
      productId: 'fr_papaya',
      name: 'Papaya (Papita)',
      unit: '1 pcs (~1 kg)',
      price: 55,
      originalPrice: 65,
      imageUrl: '',
      rating: 4.5,
      ratingCount: 50,
      category: 'Fruits',
      description: 'Fresh papaya',
      stock: 15,
      variants: const [
        ProductVariantOption(id: 'fr_papaya_1pcs', unit: '1 pcs (~1 kg)', price: 55, originalPrice: 65, stock: 15),
        ProductVariantOption(id: 'fr_papaya_2pcs', unit: '2 pcs (~2 kg)', price: 99, originalPrice: 125, stock: 8),
      ],
    );

    pavPack = Product(
      id: 'bk_pav_6',
      productId: 'bk_pav_buns',
      name: 'Fresh Pav Buns',
      unit: '6 pcs (Pack of 6)',
      price: 25,
      originalPrice: 28,
      imageUrl: '',
      rating: 4.5,
      ratingCount: 50,
      category: 'Bakery',
      description: 'Soft pav buns',
      stock: 12,
      variants: const [
        ProductVariantOption(id: 'bk_pav_6', unit: '6 pcs (Pack of 6)', price: 25, originalPrice: 28, stock: 12),
        ProductVariantOption(id: 'bk_pav_12', unit: '12 pcs (Pack of 12)', price: 45, originalPrice: 50, stock: 4),
      ],
    );

    waterBottle = Product(
      id: 'bv_water_500ml',
      productId: 'bv_water',
      name: 'Bisleri Water',
      unit: '500 ml',
      price: 10,
      originalPrice: 10,
      imageUrl: '',
      rating: 4.5,
      ratingCount: 50,
      category: 'Beverages',
      description: 'Drinking water',
      stock: 50,
      variants: const [
        ProductVariantOption(id: 'bv_water_500ml', unit: '500 ml', price: 10, originalPrice: 10, stock: 50),
        ProductVariantOption(id: 'bv_water_1L', unit: '1 L', price: 20, originalPrice: 20, stock: 50),
      ],
    );

    outOfStockProd = Product(
      id: 'oos_item',
      productId: 'oos_item',
      name: 'Sold Out Item',
      unit: '1 kg',
      price: 50,
      originalPrice: 60,
      imageUrl: '',
      rating: 4.0,
      ratingCount: 10,
      category: 'Vegetables',
      description: 'Unavailable',
      stock: 0,
      status: 'sold_out',
      variants: const [
        ProductVariantOption(id: 'oos_item', unit: '1 kg', price: 50, originalPrice: 60, stock: 0),
      ],
    );

    appState.products.addAll([onionKg, chiliGram, papayaPiece, pavPack, waterBottle, outOfStockProd]);
  });

  tearDown(() {
    appState.dispose();
  });

  test('Unit options preserve exact DB variants without synthetic conversion', () {
    expect(appState.getProductUnitOptions(onionKg), ['1 kg', '2 kg', '5 kg']);
    expect(appState.getProductUnitOptions(chiliGram), ['100 g', '250 g']);
    expect(appState.getProductUnitOptions(papayaPiece), ['1 pcs (~1 kg)', '2 pcs (~2 kg)']);
    expect(appState.getProductUnitOptions(pavPack), ['6 pcs (Pack of 6)', '12 pcs (Pack of 12)']);
    expect(appState.getProductUnitOptions(waterBottle), ['500 ml', '1 L']);
  });

  test('Adding same product multiple times increments quantity without creating duplicates', () {
    expect(appState.addToCart(onionKg), isTrue);
    expect(appState.addToCart(onionKg), isTrue);
    expect(appState.addToCart(onionKg), isTrue);

    expect(appState.cartItems.length, 1);
    expect(appState.cartCount, 3);
    expect(appState.cartItems.first.quantity, 3);
    expect(appState.cartItems.first.price, 39);
    expect(appState.cartItems.first.totalProductPrice, 117);
  });

  test('Switching selected unit migrates item, updates variantId, price, and prevents duplicates', () {
    expect(appState.addToCart(onionKg), isTrue);
    expect(appState.cartItems.first.variantId, 'veg_onion_1kg');
    expect(appState.cartItems.first.price, 39);

    appState.setProductSelectedUnit(onionKg.id, '2 kg');
    expect(appState.cartItems.length, 1);
    expect(appState.cartItems.first.selectedUnit, '2 kg');
    expect(appState.cartItems.first.variantId, 'veg_onion_2kg');
    expect(appState.cartItems.first.price, 75);
    expect(appState.cartSubtotal, 75);
  });

  test('Multi-category cart calculations, delivery threshold, handling charge, and savings match exactly', () {
    // 2 x Onion (1 kg @ ₹39, MRP ₹45) = ₹78 (MRP ₹90)
    appState.addToCart(onionKg);
    appState.addToCart(onionKg);
    // 1 x Pav Buns (6 pcs @ ₹25, MRP ₹28) = ₹25 (MRP ₹28)
    appState.addToCart(pavPack);
    // Subtotal = ₹103 (< ₹139 => Delivery fee ₹30 + Handling ₹2)
    expect(appState.cartCount, 3);
    expect(appState.cartSubtotal, 103);
    expect(appState.cartSubtotalOriginal, 118);
    expect(appState.mrpDiscount, 15);
    expect(appState.isDeliveryFree, isFalse);
    expect(appState.activeDeliveryFee, 30);
    expect(appState.handlingCharge, 2);
    expect(appState.cartTotal, 135); // 103 + 30 + 2

    // Add 1 x Papaya (1 pcs @ ₹55, MRP ₹65) => Subtotal ₹158 (>= ₹139 => FREE delivery!)
    appState.addToCart(papayaPiece);
    expect(appState.cartCount, 4);
    expect(appState.cartSubtotal, 158);
    expect(appState.cartSubtotalOriginal, 183);
    expect(appState.mrpDiscount, 25);
    expect(appState.isDeliveryFree, isTrue);
    expect(appState.activeDeliveryFee, 0);
    expect(appState.handlingCharge, 2);
    expect(appState.cartTotal, 160); // 158 + 0 + 2
  });

  test('Coupon and wallet deductions apply accurately and never produce negative total', () {
    appState.coupons.add(const CouponOffer(
      code: 'SAVE30',
      title: 'Flat ₹30 Off',
      desc: 'Min ₹150',
      minAmount: 150,
      discountAmount: 30,
      imageUrl: '',
    ));
    appState.setProductQuantity(onionKg, 4); // 4 * 39 = 156 (>= 139 free delivery, >= 150 coupon)
    appState.applyCoupon('SAVE30');
    expect(appState.cartSubtotal, 156);
    expect(appState.couponDiscount, 30);
    // 156 + 2 handling - 30 coupon = 128
    expect(appState.cartTotal, 128);

    // Removing coupon manually updates total accurately
    appState.removeCoupon();
    expect(appState.couponDiscount, 0);
    expect(appState.cartTotal, 158);

    // Re-apply coupon and use wallet
    appState.applyCoupon('SAVE30');
    expect(appState.cartTotal, 128);

    // Add ₹200 to wallet and enable wallet usage
    appState.addWalletCash(200);
    appState.toggleUseWallet();
    expect(appState.walletDeduction, 128);
    expect(appState.cartTotal, 0);
  });

  test('Stock limits, policy max limits, and out-of-stock blocks work properly on rapid clicks', () {
    // Out of stock product blocked
    expect(appState.isProductInStock(outOfStockProd.id), isFalse);
    expect(appState.addToCart(outOfStockProd), isFalse);
    expect(appState.cartCount, 0);

    // Out of stock variant blocked (chili 250g has stock=0)
    expect(appState.isProductInStock(chiliGram.id, selectedUnit: '250 g'), isFalse);
    expect(appState.addToCart(chiliGram, selectedUnit: '250 g'), isFalse);
    expect(appState.cartCount, 0);

    // Onion 5kg has stock=2; rapid clicks must cap at 2 and return false once maxed
    expect(appState.addToCart(onionKg, selectedUnit: '5 kg'), isTrue);
    expect(appState.addToCart(onionKg, selectedUnit: '5 kg'), isTrue);
    expect(appState.addToCart(onionKg, selectedUnit: '5 kg'), isFalse);
    expect(appState.getProductQuantity(onionKg.id, selectedUnit: '5 kg'), 2);

    // Rapid decrements down to 0 never go negative
    appState.removeFromCart(onionKg, selectedUnit: '5 kg');
    appState.removeFromCart(onionKg, selectedUnit: '5 kg');
    appState.removeFromCart(onionKg, selectedUnit: '5 kg');
    expect(appState.cartCount, 0);
    expect(appState.cartItems, isEmpty);
    expect(appState.cartTotal, 0);
  });

  test('placeOrder snapshots exact items/total, prevents empty or duplicate orders, and clears cart', () {
    // Empty cart cannot place order
    appState.placeOrder('cod');
    expect(appState.orders, isEmpty);

    appState.addToCart(waterBottle); // 10
    appState.addToCart(papayaPiece); // 55
    // Subtotal = 65 (<139 -> 30 delivery + 2 handling = 97)
    expect(appState.cartTotal, 97);

    appState.placeOrder('cod', customOrderId: 'SW_TEST_001');
    expect(appState.orders.length, 1);
    expect(appState.orders.first.id, 'SW_TEST_001');
    expect(appState.orders.first.totalAmount, 97);
    expect(appState.orders.first.items.length, 2);
    expect(appState.cartItems, isEmpty);
    expect(appState.cartTotal, 0);

    // Duplicate order ID blocked even if cart has items again
    appState.addToCart(waterBottle);
    appState.placeOrder('cod', customOrderId: 'SW_TEST_001');
    expect(appState.orders.length, 1);
  });

  testWidgets('CartScreen + and - buttons and CheckoutScreen totals stay synchronized', (WidgetTester tester) async {
    appState.addToCart(onionKg); // ₹39
    appState.addToCart(papayaPiece); // ₹55 -> subtotal 94 (<139 -> 30 delivery + 2 handling = 126)

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: appState,
        child: const MaterialApp(
          home: CartScreen(showBackButton: false),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Onion (Pyaz)'), findsOneWidget);
    expect(find.text('Papaya (Papita)'), findsOneWidget);
    expect(find.text('Click to Pay ₹126'), findsOneWidget);

    // Tap '+' on first cart item (Onion -> qty 2, subtotal = 78 + 55 = 133, total = 165)
    await tester.tap(find.text('+').first);
    await tester.pump();
    expect(appState.getProductQuantity(onionKg.id), 2);
    expect(find.text('Click to Pay ₹165'), findsOneWidget);

    // Tap '+' again (Onion -> qty 3, subtotal = 117 + 55 = 172 >= 139 FREE delivery, total = 174)
    await tester.tap(find.text('+').first);
    await tester.pump();
    expect(appState.getProductQuantity(onionKg.id), 3);
    expect(find.text('Click to Pay ₹174'), findsOneWidget);

    // Tap '-' (Onion -> qty 2, subtotal = 133, total = 165)
    await tester.tap(find.text('-').first);
    await tester.pump();
    expect(appState.getProductQuantity(onionKg.id), 2);
    expect(find.text('Click to Pay ₹165'), findsOneWidget);

    // Navigate / pump CheckoutScreen and verify totals match CartScreen identically
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: appState,
        child: const MaterialApp(
          home: CheckoutScreen(),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('₹133'), findsWidgets); // Item Total
    expect(find.text('₹165'), findsWidgets); // To Pay & Place Order button

    // Reference other modified screens so Dart compiles all of them in this suite
    expect(CategoryScreen, isNotNull);
    expect(HomeScreen, isNotNull);
    expect(ProductListScreen, isNotNull);
    expect(SearchScreen, isNotNull);
    expect(FavoritesScreen, isNotNull);
    expect(ProductDetailScreen, isNotNull);
    expect(InvoiceSheet, isNotNull);
  });

  testWidgets('Redesigned ProductDetailScreen switches packs, updates price, and syncs cart buttons', (WidgetTester tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: appState,
        child: MaterialApp(
          home: ProductDetailScreen(product: onionKg),
        ),
      ),
    );
    await tester.pump();

    // Verify product name, pack options, and initial Add to Cart button
    expect(find.text('Onion (Pyaz)'), findsOneWidget);
    expect(find.text('1 kg'), findsWidgets);
    expect(find.text('2 kg'), findsOneWidget);
    expect(find.text('Add to Cart • ₹39'), findsOneWidget);

    // Switch pack size to '2 kg' (₹75)
    await tester.tap(find.text('2 kg'));
    await tester.pumpAndSettle();
    expect(find.text('Add to Cart • ₹75'), findsOneWidget);

    // Tap Add to Cart -> switches to Go to Cart • ₹75 and shows quantity pill
    await tester.tap(find.text('Add to Cart • ₹75'));
    await tester.pumpAndSettle();
    expect(appState.getProductQuantity(onionKg.id, selectedUnit: '2 kg'), 1);
    expect(find.text('Go to Cart • ₹75'), findsOneWidget);

    // Tap '+' icon to increment -> qty 2, Go to Cart • ₹150
    await tester.tap(find.byIcon(Icons.add_rounded));
    await tester.pumpAndSettle();
    expect(appState.getProductQuantity(onionKg.id, selectedUnit: '2 kg'), 2);
    expect(find.text('Go to Cart • ₹150'), findsOneWidget);

    // Tap '-' icon to decrement -> qty 1, Go to Cart • ₹75
    await tester.tap(find.byIcon(Icons.remove_rounded));
    await tester.pumpAndSettle();
    expect(appState.getProductQuantity(onionKg.id, selectedUnit: '2 kg'), 1);
    expect(find.text('Go to Cart • ₹75'), findsOneWidget);
  });
}
