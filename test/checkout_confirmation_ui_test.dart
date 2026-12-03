import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:SabzeeWala/models/models.dart';
import 'package:SabzeeWala/providers/app_state.dart';
import 'package:SabzeeWala/screens/checkout_screen.dart';
import 'package:SabzeeWala/screens/order_confirmation_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      return Directory.systemTemp.path;
    });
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
  late Product tomato;
  late Product potato;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    appState = AppState();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    appState.products.clear();
    appState.coupons.clear();

    tomato = Product(
      id: 'veg_tomato_1kg',
      productId: 'veg_tomato',
      name: 'Fresh Tomato',
      unit: '1 kg',
      price: 40,
      originalPrice: 50,
      imageUrl: '',
      rating: 4.6,
      ratingCount: 30,
      category: 'Vegetables',
      description: 'Farm fresh tomatoes',
      stock: 25,
    );

    potato = Product(
      id: 'veg_potato_2kg',
      productId: 'veg_potato',
      name: 'Farm Potato',
      unit: '2 kg',
      price: 60,
      originalPrice: 70,
      imageUrl: '',
      rating: 4.5,
      ratingCount: 40,
      category: 'Vegetables',
      description: 'Crisp potatoes',
      stock: 25,
    );

    appState.addAddress(
      Address(
        id: 'addr_1',
        title: 'Home',
        fullName: 'Aarav Sharma',
        mobile: '9876543210',
        addressLine: 'Flat 402, Green Valley Residency',
        landmark: 'Near Metro Gate 2',
        city: 'New Delhi',
        pinCode: '110001',
        isSelected: true,
      ),
    );
    appState.addToCart(tomato);
    appState.addToCart(potato);
  });

  testWidgets(
      'Redesigned CheckoutScreen renders all cards, switches payment methods, and preserves totals on mobile & desktop',
      (WidgetTester tester) async {
    for (final size in const [Size(360, 800), Size(1280, 900)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(home: CheckoutScreen()),
        ),
      );
      await tester.pump();

      // Core section headers
      expect(find.text('Checkout'), findsOneWidget);
      expect(find.text('Delivery Address'), findsOneWidget);
      expect(find.text('Order Summary'), findsOneWidget);
      expect(find.text('Bill Details'), findsOneWidget);
      expect(find.text('Payment Method'), findsOneWidget);
      expect(find.text('Place Order'), findsOneWidget);

      // Selected address content & Change button
      expect(find.text('HOME'), findsOneWidget);
      expect(find.text('Aarav Sharma'), findsOneWidget);
      expect(find.text('Change'), findsOneWidget);

      // Cart items & totals (40 + 60 = 100 < 139 -> 30 delivery + 2 handling = 132)
      expect(find.text('Fresh Tomato'), findsOneWidget);
      expect(find.text('Farm Potato'), findsOneWidget);
      expect(find.text('₹100'), findsWidgets);
      expect(find.text('₹132'), findsWidgets);

      // Payment method selection switches cleanly
      await tester.ensureVisible(find.text('UPI (GPay, PhonePe, Paytm)'));
      await tester.tap(find.text('UPI (GPay, PhonePe, Paytm)'));
      await tester.pumpAndSettle();
      expect(find.text('UPI Payment'), findsOneWidget);

      await tester.ensureVisible(find.text('Credit / Debit Card'));
      await tester.tap(find.text('Credit / Debit Card'));
      await tester.pumpAndSettle();
      expect(find.text('Card / NetBanking'), findsOneWidget);

      await tester.ensureVisible(find.text('Cash on Delivery'));
      await tester.tap(find.text('Cash on Delivery'));
      await tester.pumpAndSettle();
      expect(find.text('Cash on Delivery'), findsWidgets);
    }

    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets(
      'Redesigned OrderConfirmationScreen shows order ID, status, amount, items, address, and actions on mobile & desktop',
      (WidgetTester tester) async {
    appState.placeOrder(
      'upi',
      customOrderId: 'SW9988776655',
      customAmount: 132,
    );

    for (final size in const [Size(360, 800), Size(1280, 900)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(home: OrderConfirmationScreen()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));

      expect(find.text('Order Placed Successfully!'), findsOneWidget);
      expect(find.text('#SW9988776655'), findsOneWidget);
      expect(find.text('PAID (Online - Cashfree)'), findsOneWidget);
      expect(find.text('₹132'), findsOneWidget);
      expect(find.text('Fresh Tomato'), findsOneWidget);
      expect(find.text('Farm Potato'), findsOneWidget);
      expect(find.textContaining('Green Valley Residency'), findsOneWidget);

      expect(find.text('Track Order'), findsOneWidget);
      expect(find.text('View Order Details'), findsOneWidget);
      expect(find.text('Continue Shopping'), findsOneWidget);
    }

    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
