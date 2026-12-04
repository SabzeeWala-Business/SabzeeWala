import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:SabzeeWala/models/models.dart';
import 'package:SabzeeWala/providers/app_state.dart';
import 'package:SabzeeWala/screens/order_tracking_screen.dart';
import 'package:SabzeeWala/services/cashfree_service.dart';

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

  tearDown(() {
    CashfreeService().testHttpClient = null;
  });

  group('Order 10-minute cancellation window calculations', () {
    test('calculates remaining window accurately at 2m, 9m, and expired >10m without resetting', () {
      final createdAt = DateTime.utc(2026, 12, 4, 10, 0, 0);

      final at2Min = Order.remainingCancellationWindow(
        createdAt,
        now: DateTime.utc(2026, 12, 4, 10, 2, 0),
      );
      expect(at2Min.inMinutes, 8);

      final at9Min = Order.remainingCancellationWindow(
        createdAt,
        now: DateTime.utc(2026, 12, 4, 10, 9, 30),
      );
      expect(at9Min.inSeconds, 30);

      final at10Min5Sec = Order.remainingCancellationWindow(
        createdAt,
        now: DateTime.utc(2026, 12, 4, 10, 10, 5),
      );
      expect(at10Min5Sec, Duration.zero);

      final freshOrder = Order(
        id: 'SW_UTC',
        date: createdAt,
        status: 'placed',
        items: const [],
        totalAmount: 199,
        deliveryTime: '14 mins',
      );
      expect(freshOrder.isWithinCancellationWindow(now: DateTime.utc(2026, 12, 4, 10, 5, 0)), isTrue);
      expect(freshOrder.isWithinCancellationWindow(now: DateTime.utc(2026, 12, 4, 10, 10, 1)), isFalse);
    });
  });

  group('OrderTrackingScreen & AppState cancellation + refund sync', () {
    Future<AppState> createStateWithOrder(WidgetTester tester, Order order) async {
      SharedPreferences.setMockInitialValues({});
      late AppState appState;
      await tester.runAsync(() async {
        appState = AppState();
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      appState.orders.clear();
      appState.orders.add(order);
      return appState;
    }

    testWidgets('shows live 10-min countdown within window, cancels paid UPI order, and tracks REFUND_PROCESSING -> REFUND_SUCCESS', (tester) async {
      final order = Order(
        id: 'SW_CANCEL_LIVE_1',
        date: DateTime.now().subtract(const Duration(minutes: 2)),
        status: 'placed',
        items: [
          CartItem(
            product: Product(
              id: 'p1',
              productId: 'p1',
              name: 'Fresh Spinach',
              unit: '500 g',
              price: 80,
              originalPrice: 100,
              imageUrl: '',
              rating: 4.5,
              ratingCount: 10,
              category: 'Vegetables',
              description: '',
            ),
            quantity: 2,
          ),
        ],
        totalAmount: 160,
        deliveryTime: '14 mins',
        paymentMethod: 'UPI',
        paymentStatus: 'paid',
      );
      final appState = await createStateWithOrder(tester, order);

      bool settledToSuccess = false;
      CashfreeService().testHttpClient = MockClient((request) async {
        if (request.method == 'POST' && request.url.path == '/api/orders/SW_CANCEL_LIVE_1/cancel') {
          return http.Response(
            jsonEncode({
              'success': true,
              'alreadyCancelled': false,
              'refundStatus': 'REFUND_PROCESSING',
              'order': {'id': 'SW_CANCEL_LIVE_1', 'order_status': 'cancelled', 'payment_status': 'paid'},
              'refund': {'id': 'REF_1', 'refund_amount': 160, 'transaction_reference': 'CF_REF_1', 'tracking_status': 'REFUND_PROCESSING'},
            }),
            200,
          );
        }
        if (request.method == 'GET' && request.url.path == '/api/orders/SW_CANCEL_LIVE_1/refund-status') {
          return http.Response(
            jsonEncode({
              'success': true,
              'refundStatus': settledToSuccess ? 'REFUND_SUCCESS' : 'REFUND_PROCESSING',
              'refundReference': settledToSuccess ? 'ARN_LIVE_909' : 'CF_REF_1',
              'order': {'id': 'SW_CANCEL_LIVE_1', 'order_status': 'cancelled', 'payment_status': settledToSuccess ? 'refunded' : 'paid'},
              'refund': {
                'id': 'REF_1',
                'refund_amount': 160,
                'transaction_reference': settledToSuccess ? 'ARN_LIVE_909' : 'CF_REF_1',
                'tracking_status': settledToSuccess ? 'REFUND_SUCCESS' : 'REFUND_PROCESSING',
              },
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: MaterialApp(home: OrderTrackingScreen(order: order)),
        ),
      );
      await tester.pump();

      expect(find.textContaining('Cancel within'), findsOneWidget);
      expect(find.text('Cancel Order'), findsOneWidget);

      await tester.tap(find.text('Cancel Order'));
      await tester.pump();
      expect(find.text('Confirm Cancellation'), findsOneWidget);

      await tester.tap(find.text('Confirm Cancellation'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('This order was Cancelled'), findsOneWidget);
      expect(find.textContaining('REFUND_PROCESSING'), findsOneWidget);
      expect(find.textContaining('CF_REF_1'), findsOneWidget);

      // Now gateway confirms REFUND_SUCCESS -> user taps Refresh Refund Status
      settledToSuccess = true;
      await tester.tap(find.text('Refresh Refund Status'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.textContaining('REFUND_SUCCESS'), findsOneWidget);
      expect(find.textContaining('ARN_LIVE_909'), findsOneWidget);
    });

    testWidgets('disables customer cancellation once 10 minutes have elapsed', (tester) async {
      final oldOrder = Order(
        id: 'SW_EXPIRED_11M',
        date: DateTime.now().subtract(const Duration(minutes: 11)),
        status: 'placed',
        items: const [],
        totalAmount: 100,
        deliveryTime: '14 mins',
        paymentMethod: 'UPI',
        paymentStatus: 'paid',
      );
      final appState = await createStateWithOrder(tester, oldOrder);

      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: MaterialApp(home: OrderTrackingScreen(order: oldOrder)),
        ),
      );
      await tester.pump();

      expect(find.text('Cancel Order'), findsNothing);
      expect(find.text('10-minute customer cancellation window has expired.'), findsOneWidget);
    });
  });
}
